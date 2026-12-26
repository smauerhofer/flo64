// keyboard_tb.v: keyboard.v against a module on both wires. The module sends random frames, good ones, repeated ones, cut ones,
// unknown ones and rubbish, while a program reads and writes at random. Beside them runs a model of the registers: it
// takes the contents from what was sent, not from the device, and every read must give exactly what it says.
//   +seed=n   +n=frames
`timescale 1ns/1ps
module keyboard_tb;
    parameter BAUD = 5_000_000, TIMEOUT = 1500, KEEP = 20_000, SLOW = 1000;          // SLOW: the module's bit, in 1/1000 of ours
    reg clk = 0, reset = 1;
    always #10 clk = !clk;
    reg         io_sel = 0, io_we = 0;
    reg  [1:0]  io_size = 0;
    reg  [11:0] io_addr = 0;
    reg  [31:0] io_wdata = 0;
    wire [63:0] io_rdata;
    wire        io_ready, irq, kbd_tx;
    reg         line = 1;
    keyboard #(.BAUD(BAUD), .TIMEOUT(TIMEOUT), .KEEP(KEEP)) dut (.clk(clk), .reset(reset), .io_sel(io_sel), .io_we(io_we),
        .io_size(io_size), .io_addr(io_addr), .io_wdata(io_wdata), .io_rdata(io_rdata), .io_ready(io_ready), .irq(irq),
        .kbd_rx(line), .kbd_tx(kbd_tx));

    integer seed = 1, count = 1500, wrong = 0, reads = 0, i, j, k;
    task bad(input [8*32-1:0] what);
        begin wrong = wrong + 1; if (wrong < 20) $display("%0t %0s   WRONG", $time, what); end
    endtask
    function integer rnd(input integer n); rnd = $unsigned($random(seed)) % n; endfunction

    // ================================================================ the module sends
    real        bit_ns = 1.0e9 / BAUD * SLOW / 1000;
    task byte_(input [7:0] b, input stop);
        begin
            line = 0; #(bit_ns);
            for (j = 0; j < 8; j = j + 1) begin line = b[j]; #(bit_ns); end
            line = stop; #(bit_ns); line = 1;
            if (!stop) #(12 * bit_ns);           // still low half a bit too long, it may look like a start bit: let that byte end
        end
    endtask
    // what must arrive: kind, 8 bytes. A keyboard report comes first byte first
    reg [71:0]  want [0:65535];
    integer     w_in = 0, w_out = 0, junk_in = 0, junks = 0, ferrs_in = 0, ferrs = 0;
    reg [63:0]  body, state;
    reg [7:0]   kd;
    integer     len, what, cut, times;
    function [7:0] key(input integer n); key = (n == 0) ? 8'h00 : (n == 1) ? 8'h57 : (n == 2) ? 8'hAB : (n == 3) ? 8'h01 : n; endfunction
    task frame(input [7:0] kind, input integer bytes_, input integer upto, input integer nostop);
        begin                               // upto: only so many bytes after the kind; nostop: that one has no stop bit
            byte_(8'h57, 1); byte_(8'hAB, 1); byte_(kind, 1);
            for (i = 0; i < upto; i = i + 1) begin
                if (i == upto - 1 && upto == bytes_ && !nostop) begin want[w_in[15:0]] = {kind, body}; w_in = w_in + 1; end
                byte_(body[8 * (bytes_ - 1 - i) +: 8], !(nostop && i == upto - 1));
            end
        end
    endtask
    task one;                               // one random thing
        begin
            what = rnd(40); times = 1; body = {$random(seed), $random(seed)}; kd = 8'h01; len = 8;
            if (what < 14) begin                                // the keyboard: one key more or less, 1 to 4 times
                k = rnd(7);
                if (k == 6) state[63:56] = $random(seed); else state[8*k +: 8] = key(rnd(6));
                body = state; times = 1 + rnd(4); len = 8;
                if (rnd(5) == 0) body[55:48] = $random(seed);  // the byte that means nothing
            end else if (what < 26) begin kd = 8'h02; len = 4; times = 1 + rnd(3); if (rnd(6) == 0) body[31:0] = 32'h57AB_0157; if (rnd(6) == 0) body[23:0] = 24'h80_8080; end
            else if (what < 28) begin kd = 8'h80; len = 1; end
            else if (what < 30) begin kd = 8'h04; len = 7; end
            else if (what < 31) begin kd = 8'h10; len = 4; end
            else if (what < 32) begin kd = 8'h12; len = 8; end
            else if (what < 33) begin kd = 8'h82; len = 1; end
            if (what < 33) for (cut = 0; cut < times; cut = cut + 1) begin
                    frame(kd, len, len, 0); if (rnd(3) == 0) #(bit_ns * rnd(300) / 10.0); end
            else case (what)
                33, 34: begin want[w_in[15:0]] = {8'h86, 64'd0}; w_in = w_in + 1; frame(8'h86, 0, 0, 0); end
                35:     frame(rnd(2) ? 8'h87 : 8'h89, 0, 0, 0);
                36:     begin junk_in = junk_in + 1; k = rnd(4);
                              if (k == 0) byte_(8'h33, 1); else byte_(8'h57, 1);     // rubbish, or the beginning of a frame, and then a good one
                              if (k > 1) byte_(8'hAB, 1);
                              frame(8'h02, 4, 4, 0); end
                37:     begin junk_in = junk_in + 1; frame(rnd(2) ? 8'h03 : 8'h7F, 0, 0, 0); end
                38:     begin junk_in = junk_in + 1; k = rnd(4); if (k == 0) byte_(8'h57, 1); else frame(8'h01, 8, k * 2 + rnd(2), 0);       // cut short
                              #(TIMEOUT * 20 + 40 * bit_ns); end
                default: begin ferrs_in = ferrs_in + 1; frame(8'h02, 4, 1 + rnd(4), 1); end
            endcase
            if (rnd(4) == 0) #(bit_ns * rnd(400));
        end
    endtask

    // ================================================================ the registers, once more
    reg  [55:0] q [0:15];
    integer     n = 0, m;
    reg  [55:0] rep, last = 0;
    reg         fresh = 0, moved = 0, lost = 0, gone = 0, ferr = 0, sync = 0, kie = 0, mie = 0, txen = 0, taken;
    reg  [2:0]  leds = 0;
    reg  [7:0]  echo = 8'hFF, buttons = 0, pressed = 0;
    integer     sx = 0, sy = 0, sw = 0;
    reg  [71:0] got;
    reg  [63:0] answer, mask;
    wire        go = io_sel & !io_ready;
    integer     off = 0;                    // ticks since TXEN is 0
    integer     since = 0;                  // ticks since LEDS or CTRL was written
    always @(posedge clk) if (!reset) begin
        // what the wires were before this edge
        if (irq !== ((kie & n != 0) | (mie & moved))) bad("irq");
        since = since + 1; off = txen ? 0 : off + 1; taken = 0; answer = 0; mask = ~64'd0;
        if (go) begin
            if (io_size == 3 && io_addr == 0 && !io_we) begin if (n != 0) begin answer = {q[0][55:8], 8'h01, q[0][7:0]}; taken = 1; end end
            if (io_size == 3 && io_addr == 8 && !io_we) begin answer = {pressed, buttons, sw[15:0], sy[15:0], sx[15:0]};
                pressed = 0; sx = 0; sy = 0; sw = 0; moved = 0; end
            if (io_size == 2 && io_addr == 12'h10 && !io_we) begin mask = ~64'd4; m = n;
                answer = {44'd0, m[3:0], echo, 1'b0, sync, ferr, gone, lost, 1'b0, moved, n != 0}; end
            if (io_size == 2 && io_addr == 12'h14 && !io_we) answer = {txen, mie, kie};
            if (io_size == 2 && io_addr == 12'h18 && !io_we) answer = leds;
            if (io_size == 2 && io_addr == 12'h10 && io_we) begin lost = lost & !io_wdata[3]; gone = gone & !io_wdata[4]; ferr = ferr & !io_wdata[5]; sync = sync & !io_wdata[6]; end
            if (io_size == 2 && io_addr == 12'h14 && io_we) begin {txen, mie, kie} = io_wdata[2:0]; since = 0; end
            if (io_size == 2 && io_addr == 12'h18 && io_we) begin leds = io_wdata[2:0]; since = 0; end
        end
        if (taken) begin for (m = 0; m < 15; m = m + 1) q[m] = q[m + 1]; n = n - 1; end
        // a frame is complete: it must be the next one that was sent
        while (w_out != w_in && want[w_out[15:0]][71:64] != 8'h01 && want[w_out[15:0]][71:64] != 8'h02
            && want[w_out[15:0]][71:64] != 8'h80 && want[w_out[15:0]][71:64] != 8'h86) w_out = w_out + 1;
        got = want[w_out[15:0]];
        if (dut.kbd_frame + dut.mouse_frame + dut.status_frame + dut.plug_frame != 0) begin
            if (w_out == w_in) bad("a frame that was not sent");
            if (got[71:64] != (dut.kbd_frame ? 8'h01 : dut.mouse_frame ? 8'h02 : dut.status_frame ? 8'h80 : 8'h86)) bad("another frame");
            w_out = w_out + 1;
            case (got[71:64])
                8'h01: begin
                    rep = {got[7:0], got[15:8], got[23:16], got[31:24], got[39:32], got[47:40], got[63:56]};
                    if (fresh || rep != last) begin if (n == 8) begin q[7] = rep; lost = 1; end else begin q[n] = rep; n = n + 1; end end
                    last = rep; fresh = 0;
                end
                8'h02: begin sx = sx + $signed(got[23:16]); sy = sy + $signed(got[15:8]); sw = sw + $signed(got[7:0]);
                    pressed = pressed | (got[31:24] & ~buttons); buttons = got[31:24]; moved = 1; end
                8'h80: echo = got[7:0];
                default: begin gone = 1; fresh = 1; end
            endcase
        end
        if (dut.junk) begin junks = junks + 1; sync = 1; end
        if (dut.rx_ferr) begin ferrs = ferrs + 1; ferr = 1; end
    end
    // the answer, a tick later
    reg [63:0]  answer_q, mask_q;
    always @(posedge clk) begin #1 answer_q = answer; mask_q = mask; end
    reg         was_go = 0, low = 0;
    always @(negedge clk) begin
        if (io_ready !== was_go) bad("io_ready");
        if (io_ready) begin
            reads = reads + 1;
            if ((io_rdata & mask_q) !== (answer_q & mask_q)) begin bad("what was read"); if (wrong < 20) $display("   %h at %h, expected %h", io_rdata, io_addr, answer_q); end
            if (mask_q[2] == 0 && low && !io_rdata[2]) bad("TXBUSY");
        end
        was_go = go; low = (kbd_tx === 0);
    end

    // ================================================================ the module receives
    integer     nb = 0, frames = 0, idle = 0, z;
    reg [7:0]   b;
    reg [2:0]   lit = 0;
    reg [87:0]  buf_;
    real        at = 0;
    always begin
        @(negedge kbd_tx);
        if (nb == 0) begin
            if (off > 3) bad("sends without TXEN");
            if (at != 0 && $realtime - at > (KEEP + 100) * 20 + 120 * 1.0e9 / BAUD && since > KEEP + 3000) bad("the pause is too long");
            at = $realtime;
        end
        #(0.5e9 / BAUD);
        for (z = 0; z < 8; z = z + 1) begin #(1.0e9 / BAUD); b[z] = kbd_tx; end
        #(1.0e9 / BAUD); if (kbd_tx !== 1) bad("no stop bit");
        buf_ = {buf_[79:0], b}; nb = nb + 1;
        if (nb == 11) begin
            nb = 0; frames = frames + 1; lit = buf_[26:24];
            if ({buf_[87:27], buf_[23:0]} !== {56'h57AB12_00000000, 5'd0, 24'h07AC20}) bad("the frame to the module");
        end
    end
    always @(posedge clk) begin                 // written long ago: the module must know
        if (!reset && txen && since == 300 * (50_000_000 / BAUD) + 100 && lit !== leds) bad("the LEDs");
        idle = (nb == 0) ? idle + 1 : 0;
    end

    // ================================================================ the program
    reg         over = 0;
    integer     r, pause = 0, hurry = 4;
    task access(input we, input [1:0] size, input [11:0] addr, input [31:0] data);
        begin
            io_sel = 1; io_we = we; io_size = size; io_addr = addr; io_wdata = data;
            @(posedge clk); #2; while (!io_ready) begin @(posedge clk); #2; end
            @(posedge clk); #2 io_sel = 0;
        end
    endtask
    initial begin
        if ($value$plusargs("seed=%d", seed)) ; if ($value$plusargs("n=%d", count)) ;
        state = 0;
        repeat (5) @(posedge clk); #2 reset = 0;
        access(0, 2, 12'h10, 0); access(0, 2, 12'h14, 0); access(0, 2, 12'h18, 0); access(0, 3, 0, 0); access(0, 3, 8, 0);
        fork
            begin : modul
                #1; for (r = 0; r < count; r = r + 1) one;
                #(TIMEOUT * 20 + 60 * bit_ns); over = 1;
            end
            begin : program_
                integer p, s2, s3;
                s2 = 77 + seed;
                while (!over) begin
                    p = $unsigned($random(s2)) % 64;
                    if (p > 60 && hurry > 1) begin              // the queue full, then an access in the very tick of a new report
                        for (s3 = 0; s3 < 80000 && !(dut.used[3] & dut.news) && !over; s3 = s3 + 1) begin @(posedge clk); #2; end
                        if (p[0]) access(0, 3, 0, 0); else access(1, 2, 12'h10, 32'h08);
                        access(0, 2, 12'h10, 0);
                    end else
                    if (hurry == 3 && p < 40) begin             // an access in the very tick of a frame
                        for (s3 = 0; s3 < 4000 && !(dut.kbd_frame | dut.mouse_frame | dut.plug_frame | dut.junk); s3 = s3 + 1) begin @(posedge clk); #2; end
                        if (dut.kbd_frame && p < 20) access(0, 3, 0, 0);
                        else if (dut.mouse_frame && p < 30) access(0, 3, 8, 0);
                        else access(1, 2, 12'h10, 32'h78);
                    end
                    else if (p < 14) access(0, 3, 0, 0);
                    else if (p < 24) access(0, 3, 8, 0);
                    else if (p < 40) access(0, 2, 12'h10, 0);
                    else if (p < 46) access(1, 2, 12'h10, $random(s2) & $random(s2));
                    else if (p < 48) access(1, 2, 12'h14, ($random(s2) & 3) | (($unsigned($random(s2)) % 8 != 0) ? 4 : 0));
                    else if (p < 50) access(1, 2, 12'h18, $random(s2));
                    else if (p < 52) access(0, 2, 12'h14 + 4 * (p & 1), 0);
                    else if (p < 55) access(1, 3, 8 * (p & 1), -1);
                    else access($random(s2), $random(s2), ($random(s2) & 12'h03F) | (($unsigned($random(s2)) % 8 == 0) ? 12'h400 : 0), $random(s2));    // often not a register
                    if ($unsigned($random(s2)) % 600 == 0) hurry = $unsigned($random(s2)) % 4;
                    case (hurry)
                        0: pause = 0;
                        1: pause = $unsigned($random(s2)) % 40;
                        2: pause = $unsigned($random(s2)) % 1500;
                        default: pause = ($unsigned($random(s2)) % 12 == 0) ? $unsigned($random(s2)) % 60000 : $unsigned($random(s2)) % 100;
                    endcase
                    repeat (pause) @(posedge clk); #2;
                end
            end
        join
        if (w_out != w_in) bad("a frame is missing");
        if (junks < junk_in || (junk_in == 0 && junks != 0)) bad("SYNC too seldom");
        if (ferrs != ferrs_in) bad("FERR");
        // the LEDs at rest: three pauses, then TXEN off
        access(1, 2, 12'h14, 4); access(1, 2, 12'h18, 5); k = frames;
        repeat (3 * KEEP + 9000) @(posedge clk);
        if (frames - k < 4 || frames - k > 6) bad("how many frames in three pauses");
        #2 access(1, 2, 12'h14, 0); repeat (400 * (50_000_000 / BAUD)) @(posedge clk); k = frames;
        repeat (2 * KEEP) @(posedge clk);
        if (frames != k || nb != 0) bad("sends with TXEN off");
        #2 access(0, 2, 12'h10, 0); if (dut.sending | dut.tx_busy) bad("TXBUSY at the end");
        $display("keyboard: %0d frames from the module, %0d to it, %0d accesses, %0d bad bytes; %0d wrong", w_in, frames, reads, junks + ferrs, wrong);
        $finish;
    end
endmodule
