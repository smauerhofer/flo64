// spi_tb.v: the SPI master with random programs against a device that knows only the wires, in all four modes.
//   make -j4 test
// Checked: every byte that a store of DATA, DATA32, DATA64 or READ asks for goes out, in order, and nothing else; every byte
// that came in is read, in order; the lengths of SCLK's halves; DEV changes only while the enable is off, and all
// half a period apart; exception 7 comes exactly when it must; STATUS, READ, DONE and the interrupt.
`timescale 1ns/1ps
module spi_tb;
    reg         clk = 0, reset = 1, sel = 0, we = 0;
    always #10 clk = !clk;
    reg  [1:0]  size = 2;
    reg  [11:0] addr = 0;
    reg  [63:0] wdata = 0, v;
    wire [63:0] rdata;
    wire        ready, full, irq, sclk, mosi, cs_n;
    wire [2:0]  dev;
    reg         miso = 1;
    spi dut (.clk(clk), .reset(reset), .io_sel(sel), .io_we(we), .io_size(size), .io_addr(addr), .io_wdata(wdata),
        .io_rdata(rdata), .io_ready(ready), .io_full(full), .irq(irq), .sclk(sclk), .mosi(mosi), .miso(miso), .cs_n(cs_n), .dev(dev));
    integer     rounds = 120, seed = 1, number, wrong = 0, i, j, t, bytes = 0, refused = 0, blocks = 0, switches = 0, stops = 0, spin = 0, spin_;
    task bad(input [8*30-1:0] what); begin wrong = wrong + 1; if (wrong < 20) $display("%0t: %0s   WRONG", $time, what); end endtask

    // ================================================================ the device
    reg         cpol = 0, cpha = 0, keep = 1;                // the mode that the program has set
    reg  [15:0] div = 62;
    reg  [7:0]  sent [0:65535], back [0:65535];              // what must go out; what the program must read
    integer     n_sent = 0, n_out = 0, n_back = 0, n_read = 0, nbit = 0;
    reg  [7:0]  in, out;
    realtime    edge_ = 0, cs_t = 0, dev_t = 0, byte_t = 0;
    reg         busy_device = 0, busy0, no;
    reg         c_ = 0;
    reg  [2:0]  d_ = 0;
    // the device drives its next bit 12 ns after the edge that tells it to, and takes MOSI at the other one
    task drive; begin
        if (nbit == 0) out = $random(seed);
        miso <= #12 out[7 - nbit]; end
    endtask
    always @(negedge cs_n) if (!cpha) drive;
    always @(sclk) if (!reset & busy_device) begin
        begin
            if ($realtime - edge_ < 20.0 * (div + 1) - 1) bad("a half of SCLK too short");
            if (c_ & $realtime - cs_t < 20.0 * (div + 1) - 1) bad("SCLK too soon after the enable");
            if (nbit != 0 & $realtime - edge_ > 20.0 * (div + 1) + 1) bad("a half of SCLK too long");
        end
        if ((sclk != cpol) != cpha) begin                    // the edge that takes
            if (cs_n & c_) bad("SCLK without the enable");
            in = {in[6:0], mosi}; nbit = nbit + 1;
            if (nbit == 8) begin
                nbit = 0; bytes = bytes + 1;
                if (n_out >= n_sent) bad("a byte too many");
                else if (in !== sent[n_out]) begin bad("a wrong byte went out"); if (wrong < 20) $display("%h, not %h", in, sent[n_out]); end
                n_out = n_out + 1;
                if (keep) begin back[n_back] = out; n_back = n_back + 1; end
            end
        end else if (cpha | nbit != 0 | n_out != 0) drive;
        edge_ = $realtime;
    end
    // the 74HC138
    always @(cs_n) if (!reset) begin
        if ($realtime - dev_t < 20.0 * (div + 1) - 1) bad("the enable too near to DEV");
        if ($realtime - edge_ < 19 & busy_device) bad("the enable too near to SCLK");
        cs_t = $realtime;
    end
    always @(dev) if (!reset) begin
        if (!cs_n) bad("DEV changes, and the enable is on");
        if ($realtime - cs_t < 20.0 * (div + 1) - 1) bad("DEV too near to the enable");
        dev_t = $realtime; switches = switches + 1;
    end

    // ================================================================ the program
    task access(input w, input [1:0] s, input [11:0] a, input [63:0] d);
        begin
            @(negedge clk); sel = 1; we = w; size = s; addr = a; wdata = d; spin_ = 0;
            @(posedge clk); busy0 = dut.busy;
            @(negedge clk);
            while (!ready) begin spin_ = spin_ + 1; if (spin_ > 20) begin bad("no answer"); $finish; end @(negedge clk); end
            v = rdata; no = full; if (full & !w) bad("a load with exception 7");
            @(posedge clk); #1 sel = 0;
        end
    endtask
    task status; begin access(0, 2, 12'h10, 0); if (v[63:21] != 0 | v[7:5] != 0 | v[15:13] != 0) bad("STATUS"); if (v[4] != (v[12:8] >= 8)) bad("RX8");
        if (v[0] != (v[12:8] != 0)) bad("RXA"); if (v[1] != (v[20:16] == 16)) bad("TXF"); if (v[20:16] != 0 & !v[2]) bad("BUSY");
        if (!v[2] & busy_device & v[12:8] != n_back - n_read) bad("BUSY = 0, but a byte is missing"); end endtask
    // send n bytes at once; refused: it must be for want of room
    reg  [63:0] st;
    reg  [63:0] d;
    task send(input integer n);
        begin
            d = {$random(seed), $random(seed)};
            status; st = v;
            for (j = 0; j < n; j = j + 1) sent[n_sent + j] = d[8 * j +: 8];
            n_sent = n_sent + n;                             // the first may go out before the access ends
            access(1, (n == 8) ? 2'd3 : 2'd2, (n == 8) ? 12'h8 : (n == 4) ? 12'h4 : 12'h0, d);
            if (no) begin
                n_sent = n_sent - n; refused = refused + 1;
                if (st[20:16] + n <= 16) bad("exception 7, but there was room");
            end
        end
    endtask
    task receive(input integer n);
        begin
            status; st = v;
            access(0, (n == 8) ? 2'd3 : 2'd2, (n == 8) ? 12'h8 : (n == 4) ? 12'h4 : 12'h0, 0);
            if (n == 1) begin
                if (v[8]) begin if (v[7:0] !== back[n_read] | n_read >= n_back) bad("a wrong byte read"); n_read = n_read + 1; end
                else if (st[0] | v != 0) bad("DATA is empty");
            end else if (st[12:8] >= n | v != 0) begin
                for (j = 0; j < n; j = j + 1) if (v[8 * j +: 8] !== back[n_read + j]) bad("a wrong byte in a cell");
                if (n_read + n > n_back) bad("too many read");
                if (n == 4 & v[63:32] != 0) bad("DATA32");
                n_read = n_read + n;
            end
        end
    endtask
    task finish;                                             // all out, all read
        begin
            status;
            while (v[2]) begin if (v[0] | n_read < n_back) receive(1 << ($random(seed) & 1) * 3); status; end
            while (n_read < n_back) receive(1);
            if (n_out != n_sent) bad("bytes are missing");
            status; if (v[12:8] != 0 | v[20:16] != 0 | v[2]) bad("not empty at the end");
        end
    endtask
    integer     r, n, left;
    initial begin
        if (!$value$plusargs("seed=%d", seed)) seed = 1;
        number = seed;
        repeat (4) @(posedge clk); #1 reset = 0;
        access(0, 2, 12'h18, 0); if (v != 62) bad("DIV after reset");
        access(0, 2, 12'h14, 0); if (v != 0 | !cs_n) bad("CTRL after reset");
        for (t = 0; t < rounds; t = t + 1) begin
            // ---- a new speed, a new mode, a new device
            n_sent = 0; n_out = 0; n_back = 0; n_read = 0; nbit = 0;
            r = $random(seed); n = (r[3:0] == 0) ? 62 : (r[3:0] < 4) ? 20 : r[4] ? 0 : r[7:5];
            access(1, 2, 12'h18, n); if (no) bad("DIV refused"); div = n;
            cs_t = $realtime - 100000; dev_t = cs_t; edge_ = cs_t;
            access(1, 2, 12'h14, {57'd0, 1'b0, r[9:8], 1'b0, dev}); if (no) bad("CTRL refused");       // off, in the new mode
            {cpol, cpha} = r[9:8]; keep = (r[12:10] != 0);
            status; while (v[2]) status;
            if (!cs_n | sclk !== cpol) bad("at rest");
            nbit = 0; miso = 1; busy_device = 1; edge_ = $realtime - 100000;
            d_ = r[15:13]; c_ = (r[18:16] != 0);
            access(1, 2, 12'h14, {57'd0, !keep, r[9:8], c_, d_}); if (no) bad("CTRL refused");
            if (!c_ & !cpha) drive;
            if (c_ & div > 9) begin access(1, 2, 12'h18, div + 1); if (!no) bad("BUSY while the enable settles"); end
            if (r[21]) begin send(8); send(1); end
            access(0, 2, 12'h14, 0); if (v != {57'd0, !keep, r[9:8], c_, d_}) bad("CTRL");
            access(1, 2, 12'h20, 2); if (irq) bad("DONE too early");
            access(1, 2, 12'h20, r[19]);                     // RXIE
            // ---- traffic
            for (i = 0; i < 40; i = i + 1) begin
                r = $random(seed);
                case (r[2:0])
                    0, 1: send(8);
                    2: send(4);
                    3: send(1);
                    4: receive(8);
                    5: receive(4);
                    6: receive(1);
                    7: begin                                 // while bytes are under way these are refused; else READ
                        status; st = v;
                        if (st[2]) begin
                            if (r[3]) begin access(1, 2, 12'h14, {57'd0, keep, cpol, cpha, c_, d_}); if (!no) access(1, 2, 12'h14, {57'd0, !keep, cpol, cpha, c_, d_}); end
                            else if (r[4]) begin access(1, 2, 12'h18, div + 1); if (!no) access(1, 2, 12'h18, div); end
                            else begin
                                for (j = 0; j < 3; j = j + 1) sent[n_sent + j] = 8'hFF;
                                access(1, 2, 12'h1C, 3); if (!no) begin n_sent = n_sent + 3; left = 1; end
                            end
                        end else begin
                            n = 1 + r[8:4];
                            for (j = 0; j < n; j = j + 1) sent[n_sent + j] = 8'hFF;
                            n_sent = n_sent + n;
                            access(1, 2, 12'h1C, n); if (no) bad("READ refused");
                            access(0, 2, 12'h1C, 0); if (v > n) bad("READ");
                            blocks = blocks + 1; left = 1;
                        end
                    end
                endcase
                // a store behind a READ would go out before its rest: wait for its end
                if (left != 0) begin access(0, 2, 12'h1C, 0);
                    while (v != 0) begin if ($random(seed) & 1) receive(8); else receive(1); access(0, 2, 12'h1C, 0); end left = 0; end
                if (r[31:28] == 0) repeat (r[27:18]) @(posedge clk);
            end
            // the receive FIFO full: SCLK stops, and nothing is lost
            if (keep & r[20]) begin
                status; while (v[12:8] != 16 & !(v[2] == 0)) begin if (n_sent - n_out < 9) send(8); status; end
                if (v[12:8] == 16) begin n = n_out; repeat (40 * (div + 1)) @(posedge clk); if (n_out != n) bad("SCLK did not stop"); stops = stops + 1; end
            end
            if (keep & r[20] & n_back - n_read == 16) begin      // the rest waits for room: RXOFF must let it out
                finish;
                send(8); send(8); status; while (v[2]) status;
                access(1, 2, 12'h14, {57'd0, 1'b1, cpol, cpha, c_, d_}); if (no) bad("CTRL refused"); keep = 0;
                send(8); status; while (v[2]) begin status; spin = spin + 1; if (spin > 60000) begin bad("RXOFF, but it stops"); $finish; end end
                if (v[12:8] != 16) bad("RXOFF");
                access(1, 2, 12'h14, {57'd0, 1'b0, cpol, cpha, c_, d_}); keep = 1;
            end
            access(1, 2, 12'h20, 1);
            repeat (2) @(posedge clk); #1;
            finish;
            if (irq) bad("RXIE, but nothing there");
            if (n_sent != 0) begin access(1, 2, 12'h20, 2); if (!irq) bad("no DONE"); access(1, 2, 12'h10, 8); if (irq) bad("DONE stays"); access(1, 2, 12'h20, 0); end
            send(8); #1 finish; access(1, 2, 12'h20, 2); if (!irq) bad("no DONE"); access(1, 2, 12'h10, 8); if (irq) bad("DONE stays"); access(1, 2, 12'h20, 0);
            busy_device = 0;
            if (cs_n == c_) bad("the enable"); if (dev != d_) bad("DEV");
        end
        // other places read 0, other sizes do nothing
        access(1, 3, 12'h0, 5); access(1, 2, 12'h8, 5); access(1, 2, 12'h40, 5); access(1, 1, 12'h1C, 5); status; if (v[2]) bad("a wrong size sends");
        access(0, 2, 12'h24, 0); if (v != 0) bad("0x24"); access(0, 3, 12'h10, 0); if (v != 0) bad("STATUS with 64 bits");
        $display("spi: seed %0d, %0d bytes, %0d refused stores, %0d READ, %0d changes of DEV, %0d stops for want of room; %0d wrong",
            number, bytes, refused, blocks, switches, stops, wrong);
        $finish;
    end
    initial left = 0;
    initial begin if ($value$plusargs("rounds=%d", rounds)) ; #(rounds * 400_000 + 5_000_000) bad("HANGS"); $display("t %0d i %0d: status %h, used %0d %0d, out %0d of %0d, read %0d of %0d; 1 wrong or more", t, i, v, dut.tx_used, dut.rx_used, n_out, n_sent, n_read, n_back); $finish; end
endmodule
