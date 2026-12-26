// i2c_tb.v: i2c.v against two devices that sometimes hold SCL low. Random transfers, right ones and ones that nobody
// acknowledges; the program writes and reads at random. A monitor writes down what is on the wires, and it must be what
// the commands ask for; the bytes read must be those of the device. At the end: a bus that is held, CLEAR, TIMEOUT.
//   +seed=n   +n=transfers
`timescale 1ns/1ps
module i2c_tb;
    parameter DIV = 8, LIMIT = 6000;
    reg         clk = 0, reset = 1;
    always #10 clk = !clk;
    reg         io_sel = 0, io_we = 0;
    reg  [1:0]  io_size = 2;
    reg  [11:0] io_addr = 0;
    reg  [31:0] io_wdata = 0;
    wire [31:0] io_rdata;
    wire        io_ready, io_full, irq, scl_low, sda_low;
    tri1        scl, sda;
    reg         hold = 0, hold_sda = 0;
    assign scl = scl_low ? 1'b0 : 1'bz;
    assign sda = sda_low ? 1'b0 : 1'bz;
    assign scl = hold ? 1'b0 : 1'bz;
    assign sda = hold_sda ? 1'b0 : 1'bz;
    i2c #(.TIMEOUT(LIMIT)) dut (.clk(clk), .reset(reset), .io_sel(io_sel), .io_we(io_we), .io_size(io_size), .io_addr(io_addr),
        .io_wdata(io_wdata), .io_rdata(io_rdata), .io_ready(io_ready), .io_full(io_full), .irq(irq), .scl_low(scl_low),
        .sda_low(sda_low), .scl_in(scl), .sda_in(sda));
    i2c_model #(.ADDRESS(7'h68)) a (.scl(scl), .sda(sda));
    i2c_model #(.ADDRESS(7'h57)) b (.scl(scl), .sda(sda));

    integer seed = 1, count = 300, wrong = 0, t, i, j, k;
    function integer rnd(input integer n); rnd = $unsigned($random(seed)) % n; endfunction
    task bad(input [8*40-1:0] what);
        begin wrong = wrong + 1; if (wrong < 20) $display("%0t %0s   WRONG", $time, what); end
    endtask
    // a device holds SCL low now and then, once in a while too long
    integer     lazy = 0, s2 = 5, longer = 0;
    always @(negedge scl) if (scl_low && lazy != 0 && $unsigned($random(s2)) % lazy == 0) begin
        #30 hold = 1; #($unsigned($random(s2)) % 6000 + 20); hold = 0;
    end

    // ================================================================ the wires: S, P, a byte with its acknowledge
    reg  [10:0] seen [0:4095], want [0:4095];
    integer     ns = 0, nw = 0, bits = 0;
    reg  [8:0]  w;
    realtime    t_scl = 0, t_sda = 0, t_fall = 0, now;
    localparam  Q = DIV * 20;
    reg         watch = 0;                  // the times count: not while a line is held or a byte is cut
    realtime    t_stop = 0;
    integer     clocks = 0;
    always @(posedge scl) clocks = clocks + 1;
    always @(posedge sda) if (scl === 1) t_stop = $realtime;
    always @(negedge sda) if (scl === 1 && watch && $realtime - t_stop < 4 * Q) bad("START too soon after STOP");
    always @(negedge sda) if (scl === 1) begin seen[ns] = 11'h400; ns = ns + 1; bits = 0;
        if (watch && $realtime - t_scl < Q) bad("START too early"); end
    always @(posedge sda) if (scl === 1) begin seen[ns] = 11'h200; ns = ns + 1; if (watch && bits > 1) bad("STOP inside a byte"); bits = 0;
        if (watch && $realtime - t_scl < Q) bad("STOP too early"); end
    always @(sda) t_sda = $realtime;
    always @(posedge scl) begin
        if (watch && $realtime - t_fall < 2 * Q) bad("SCL low too short");
        if (watch && $realtime - t_sda < Q - 60) bad("SDA too late");
        t_scl = $realtime; w = {w[7:0], sda}; bits = bits + 1;
        if (bits == 9) begin bits = 0; seen[ns] = {2'd0, w[0], w[8:1]}; ns = ns + 1; end
    end
    always @(negedge scl) begin
        if (watch && $realtime - t_scl < 2 * Q - 60) bad("SCL high too short");
        t_fall = $realtime;
    end

    // ================================================================ the program
    reg  [12:0] todo [0:1023];
    reg  [7:0]  bytes [0:1023], m68 [0:255], m57 [0:255], p68 = 0, p57 = 0, v, reg__;
    reg  [31:0] got;
    reg  [1:0]  ie = 0;
    reg         was_full, irq_then, naks;
    integer     nt, it, nr, ir, fulls = 0, reads = 0, sleeps = 0, dev, len, kind, pace;
    task access(input we, input [11:0] addr, input [31:0] data);
        begin
            io_sel = 1; io_we = we; io_addr = addr; io_wdata = data;
            @(posedge clk); irq_then = irq; #2; while (!io_ready) begin @(posedge clk); #2; end
            got = io_rdata; was_full = io_full;
            @(posedge clk); #2 io_sel = 0;
        end
    endtask
    task command(input [12:0] c); begin todo[nt] = c; nt = nt + 1; end endtask
    task wire_(input [10:0] x); begin want[nw] = x; nw = nw + 1; end endtask
    // one byte of a transfer and what it does: S, a byte to the devices
    task sends(input start, input [7:0] x);
        begin
            command({3'd0, 1'b1, start, x});
            if (!naks) begin
                if (start) begin
                    wire_(11'h400); dev = (x[7:1] == 7'h68) ? 1 : (x[7:1] == 7'h57) ? 2 : 0; k = 0;
                    if (dev == 0) naks = 1;
                end else begin
                    k = k + 1; reg__ = (dev == 1) ? p68 : p57;
                    if (k == 1) begin if (dev == 1) p68 = x; else p57 = x; end
                    else if (reg__ == 8'hEE) naks = 1;
                    else if (dev == 1) begin m68[p68] = x; p68 = p68 + 1; end
                    else begin m57[p57] = x; p57 = p57 + 1; end
                end
                wire_({2'd0, naks, x});
            end
        end
    endtask
    task gets(input last);
        begin
            command({1'b0, last, 11'h600} | $unsigned(rnd(256)));
            if (!naks) begin
                if (dev == 1) begin v = m68[p68]; p68 = p68 + 1; end else begin v = m57[p57]; p57 = p57 + 1; end
                wire_({2'd0, last, v}); bytes[nr] = v; nr = nr + 1;
            end
        end
    endtask
    // ends the command list with a STOP, in its last command or alone
    task stops; begin if (rnd(3) == 0) command(13'h1000); else todo[nt - 1] = todo[nt - 1] | 13'h1000; wire_(11'h200); end endtask
    task status;                            // what must always be true of it
        begin
            access(0, 8, 0);
            if (irq_then !== ((ie[0] & got[12:8] >= 8) | (ie[1] & got[5]))) bad("irq");
            if (got[0] !== (got[12:8] != 0)) bad("RXA");
            if (got[1] !== got[20]) bad("CMDF");
            if (got[12:8] > 16 || got[20:16] > 16) bad("a count");
        end
    endtask
    task runs(input integer timeouts);      // writes the commands, reads what comes, until DONE
        reg over;
        begin
            it = 0; ir = 0; over = 0; pace = rnd(4);
            while (!over) begin
                k = rnd(8);
                if (k < 4 && it < nt) begin
                    access(1, 0, todo[it]);
                    if (was_full) fulls = fulls + 1; else it = it + 1;
                end else if (k < 6 && (pace != 0 || it == nt || rnd(60) == 0)) begin
                    access(0, 4, 0);
                    if (got[8]) begin
                        if (ir == nr) bad("a byte too many"); else if (got[7:0] !== bytes[ir]) bad("a byte that was read");
                        if (got[31:9] != 0) bad("DATA's upper bits");
                        ir = ir + 1; reads = reads + 1;
                    end else if (got != 0) bad("DATA without VALID");
                end else if (k == 6) begin
                    status;
                    if (it < nt && it > 0 && !got[2]) bad("not BUSY in the middle");
                    if (got[5]) begin
                        if (it != nt) bad("DONE too early");
                        if (got[2] | got[20:16] != 0) bad("BUSY after DONE");
                        if (got[3] !== naks) bad("NAK");
                        if (got[4] !== (timeouts != 0)) bad("TIMEOUT");
                        while (got[12:8] != 0) begin
                            access(0, 4, 0); if (ir >= nr || got !== {24'd1, bytes[ir]}) bad("a byte at the end");
                            ir = ir + 1; reads = reads + 1; status;
                        end
                        if (ir != nr) bad("bytes are missing");
                        over = 1;
                    end
                end else if (k == 7 && rnd(10) == 0) begin
                    access(1, 16, 5); if (was_full !== (it != 0) && it != nt) bad("DIV while BUSY");
                    if (!was_full) access(1, 16, DIV);
                end
                if (pace == 1) repeat (rnd(100)) @(posedge clk);
                if (pace == 2 && rnd(20) == 0) repeat (rnd(8000)) @(posedge clk);
                #2;
            end
            v = rnd(8); access(1, 8, {v, 3'd0}); status; if (got[5:3] !== ({1'b1, timeouts != 0, naks} & ~v[2:0])) bad("the wrong flags cleared");
            access(1, 8, 32'h38); status; if (got[5:3] != 0 || got[7:6] != 3) bad("the flags after a clear");
            if (scl !== 1 || sda !== 1) bad("the bus is not free");
        end
    endtask
    task compare;
        begin
            if (ns != nw) begin bad("how much is on the wires"); $display("   %0d, expected %0d", ns, nw); end
            for (i = 0; i < nw && i < ns; i = i + 1) if (seen[i] !== want[i]) begin bad("the wires"); if (wrong < 20) $display("   %0d: %h, expected %h", i, seen[i], want[i]); end
            ns = 0; nw = 0;
        end
    endtask
    task begins; begin nt = 0; nr = 0; naks = 0; ns = 0; nw = 0; end endtask
    realtime t0;
    initial begin
        if ($value$plusargs("seed=%d", seed)) ; if ($value$plusargs("n=%d", count)) ;
        s2 = seed + 100;
        for (i = 0; i < 256; i = i + 1) begin m68[i] = $random(seed); m57[i] = $random(seed); a.mem[i] = m68[i]; b.mem[i] = m57[i]; end
        repeat (5) @(posedge clk); #2 reset = 0; repeat (3) @(posedge clk); #2;
        access(0, 16, 0); if (got != 125) bad("DIV after reset");
        access(0, 12, 0); if (got != 0) bad("CTRL after reset");
        status; if (got != 32'hC0) bad("STATUS after reset");
        io_size = 3; access(1, 0, 13'h1300); access(0, 8, 0); if (got != 0) bad("64 bits"); io_size = 2;
        status; if (got != 32'hC0) bad("a write with 64 bits");
        access(1, 16, DIV); access(0, 16, 0); if (got != DIV) bad("DIV");
        watch = 1;
        for (t = 0; t < count; t = t + 1) begin
            begins;
            if (rnd(4) == 0) begin ie = rnd(4); access(1, 12, ie); access(0, 12, 0); if (got != ie) bad("CTRL"); end
            lazy = (rnd(3) == 0) ? 10 + rnd(60) : 0;
            kind = rnd(8); v = rnd(8) == 0 ? rnd(128) : rnd(2) ? 7'h68 : 7'h57;
            reg__ = (rnd(4) == 0) ? 8'hE8 + rnd(6) : rnd(256);
            len = (rnd(4) == 0) ? 1 + rnd(40) : 1 + rnd(6);
            if (kind == 0) sends(1, {v[6:0], 1'b0});                                    // is it there?
            else begin
                j = v[6:0];
                sends(1, {j[6:0], 1'b0}); sends(0, reg__);
                if (kind < 4) for (i = 0; i < len; i = i + 1) sends(0, $random(seed));
                else if (kind < 7) begin sends(1, {j[6:0], 1'b1}); for (i = 0; i < len; i = i + 1) gets(i == len - 1); end
                if (kind == 7 && rnd(2)) begin sends(1, {7'h57, 1'b1}); gets(1); sends(1, {7'h68, 1'b1}); gets(0); gets(1); end
            end
            stops;
            runs(0); compare;
        end
        for (i = 0; i < 256; i = i + 1) if (a.mem[i] !== m68[i] || b.mem[i] !== m57[i]) bad("a device's memory");
        lazy = 0;
        // ---- the speed: 20 bytes, a bit is 4 quarters and SCL's way through the two registers
        begins; sends(1, 8'hD0); sends(0, 0); for (i = 0; i < 18; i = i + 1) sends(0, i); stops;
        t0 = $realtime;
        for (i = 0; i < nt; i = i + 1) begin access(1, 0, todo[i]); while (was_full) access(1, 0, todo[i]); end
        got = 0; while (!got[5]) status; access(1, 8, 32'h38); compare;
        if (t_scl - t0 < 180 * 4 * Q || t_scl - t0 > 181 * (4 * Q + 100) + 9000) bad("the speed");
        // ---- two transfers in the FIFO: DONE only after the second
        access(1, 0, 13'h3D0); access(1, 0, 13'h1200); access(1, 0, 13'h3D0); access(1, 0, 13'h1200); p68 = 0; got = 0;
        while (!got[5]) status; if (got[2] || got[20:16] != 0) bad("DONE between two transfers"); access(1, 8, 32'h38);
        // ---- a full receive FIFO holds the bus, not the program
        begins; sends(1, 8'hD0); sends(0, 8'h10); sends(1, 8'hD1); for (i = 0; i < 13; i = i + 1) gets(0);
        for (i = 0; i < nt; i = i + 1) begin access(1, 0, todo[i]); if (was_full) i = i - 1; end
        for (i = 0; i < 8; i = i + 1) begin access(1, 0, (i == 7) ? 13'h1E00 : 13'h600); while (was_full) access(1, 0, (i == 7) ? 13'h1E00 : 13'h600); end
        repeat (30000) @(posedge clk); #2 status;
        if (got[12:8] != 16 || got[20:16] != 5 || got[5:2] != 1 || got[6]) bad("a full receive FIFO");
        for (i = 0; i < 21; i = i + 1) begin got = 0; while (!got[8]) access(0, 4, 0); if (got[7:0] !== m68[8'h10 + i]) bad("what was read then"); end
        p68 = 8'h10 + 21; repeat (3000) @(posedge clk); #2 status; if (got[5:2] != 4'b1000) bad("DONE then"); access(1, 8, 32'h38);
        // ---- 17 commands: the FIFO is full while SCL is held
        watch = 0; begins; hold = 1; for (i = 0; i < 17; i = i + 1) begin access(1, 0, 13'h0300 | (i == 0 ? 8'hD0 : 0)); if (was_full) bad("full too early"); end
        access(1, 0, 13'h1000); if (!was_full) bad("not full"); status; if (got[20:16] != 16) bad("the count of commands");
        // ---- too long: TIMEOUT, then all goes away up to a STOP that comes later
        repeat (LIMIT + 200) @(posedge clk); #2 status; if (got[20:16] != 0 || got[5:2] != 4'b0101) bad("TIMEOUT");
        hold = 0; #400 access(1, 0, 13'h1000); repeat (200) @(posedge clk); #2 status; if (got[5:2] != 4'b1100) bad("the STOP after TIMEOUT"); access(1, 8, 32'h38);
        // ---- held also during the STOP: it gives up, the bus counts as free
        hold = 1; access(1, 0, 13'h13D0); repeat (LIMIT + 100) @(posedge clk); #2 status; if (got[5:2] != 4'b0101) bad("the first TIMEOUT");
        repeat (LIMIT + 200) @(posedge clk); #2 status; if (got[5:2] != 4'b1100) bad("the second TIMEOUT"); hold = 0; access(1, 8, 32'h38);
        // ---- the computer's reset while a device sends a 0: it holds SDA
        a.mem[8'h40] = 0; m68[8'h40] = 0; m68[8'h41] = 8'h5A; a.mem[8'h41] = 8'h5A;
        access(1, 0, 13'h3D0); access(1, 0, 13'h240); access(1, 0, 13'h3D1); access(1, 0, 13'hE00);
        repeat (36 * 3 * DIV + 8 * DIV + 200) @(posedge clk); #2 reset = 1; repeat (5) @(posedge clk); #2 reset = 0; ie = 0;
        access(1, 16, DIV); repeat (100) @(posedge clk); #2 status; if (got[7:6] != 1) bad("the device does not hold SDA");
        access(1, 0, 13'h1300 | 8'hD0); repeat (600) @(posedge clk); #2 status; if (got[5:2] != 4'b1010) bad("a START with SDA held");
        access(1, 8, 32'h38); access(1, 0, 13'h0200); access(1, 12, 32'h100); status; if (got[20:16] != 0 || !got[2]) bad("CLEAR");
        repeat (60 * DIV + 400) @(posedge clk); #2 status; if (got[7:2] != 6'b111000) bad("after CLEAR");
        access(1, 8, 32'h38);
        p68 = 8'h41; a.ptr = 8'h41;
        begins; sends(1, 8'hD0); sends(0, 8'h41); sends(1, 8'hD1); gets(1); stops; watch = 1; ns = 0; runs(0); compare; watch = 0;
        // ---- CLEAR in the middle of a byte that is written, with bytes in both FIFOs
        for (i = 0; i < 10; i = i + 1) access(1, 0, 13'h200 | (i == 0 ? 13'h1D0 : 0));
        repeat (50 * DIV) @(posedge clk); #2 access(1, 12, 32'h100); repeat (60 * DIV + 400) @(posedge clk); #2 status;
        if (got[7:2] != 6'b111000 || got[20:8] != 0) bad("CLEAR in a byte"); access(1, 8, 32'h38);
        // ---- SDA held for ever: also CLEAR ends
        hold_sda = 1; access(1, 0, 13'h13D0); repeat (60 * DIV + 400) @(posedge clk); #2 status; if (got[7:2] != 6'b011010) bad("a START with SDA held for ever");
        access(1, 8, 32'h38); clocks = 0; access(1, 12, 32'h100); repeat (60 * DIV + 400) @(posedge clk); #2 status; if (got[7:2] != 6'b011000) bad("CLEAR with SDA held"); if (clocks != 10) bad("CLEAR's nine clocks and the STOP"); hold_sda = 0;
        $display("i2c: %0d transfers, %0d bytes read, %0d commands refused; %0d wrong", count, reads, fulls, wrong);
        $finish;
    end
    initial begin #1_500_000_000 $display("i2c: HANGS, 1 or more wrong"); $finish; end
endmodule
