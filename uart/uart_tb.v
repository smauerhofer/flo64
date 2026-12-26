// uart_tb.v: the serial port against an own sender and receiver, at several speeds.   make test
`timescale 1ns/1ps
module uart_tb;
    reg         clk = 0, reset = 1, sel = 0, we = 0, line = 1;
    always #10 clk = !clk;                               // 50 MHz
    reg  [1:0]  size = 2;
    reg  [11:0] addr = 0;
    reg  [31:0] wdata = 0, v;
    wire [31:0] rdata;
    wire        ready, full, irq, tx;
    uart dut (.clk(clk), .reset(reset), .io_sel(sel), .io_we(we), .io_size(size), .io_addr(addr), .io_wdata(wdata),
        .io_rdata(rdata), .io_ready(ready), .io_full(full), .irq(irq), .uart_rx(line), .uart_tx(tx));
    integer     wrong = 0, i, j, n, seed = 1;
    real        bit_ns = 1.0e9 / 115200, t0, dt;
    reg         was_full;
    task is(input [31:0] got, input [31:0] want, input [8*24-1:0] what);
        if (got !== want) begin wrong = wrong + 1; $display("%0s: %h, not %h   WRONG", what, got, want); end
    endtask
    task access(input w, input [11:0] a, input [31:0] d);
        begin
            @(negedge clk); sel = 1; we = w; addr = a; wdata = d;
            @(negedge clk); if (!ready) @(negedge clk);
            if (!ready) begin wrong = wrong + 1; $display("no answer   WRONG"); end
            v = rdata; was_full = full; @(posedge clk); #1 sel = 0;
        end
    endtask
    task put(input [7:0] b);                             // to the port, with this bench's own timing
        begin
            line = 0; #(bit_ns);
            for (j = 0; j < 8; j = j + 1) begin line = b[j]; #(bit_ns); end
            line = 1; #(bit_ns);
        end
    endtask
    // what the port sends, taken from the wire
    reg [7:0]   got [0:4095];
    integer     n_got = 0, k;
    reg [7:0]   g;
    always begin
        @(negedge tx); #(bit_ns / 2);
        if (tx) begin wrong = wrong + 1; $display("a short start bit   WRONG"); end
        for (k = 0; k < 8; k = k + 1) begin #(bit_ns); g[k] = tx; end
        #(bit_ns);
        if (!tx) begin wrong = wrong + 1; $display("no stop bit   WRONG"); end
        got[n_got] = g; n_got = n_got + 1;
    end
    reg [7:0]   sent [0:255];
    initial begin
        repeat (4) @(posedge clk); #1 reset = 0;
        access(0, 8, 0);  is(v, 6944, "DIV after reset");
        access(0, 4, 0);  is(v, 32'h4, "STATUS after reset");
        access(0, 12, 0); is(v, 0, "CTRL after reset");
        access(0, 0, 0);  is(v, 0, "DATA, nothing there");
        // ---- the other widths and addresses do nothing
        size = 3; access(1, 8, 1); size = 0; access(1, 8, 1); access(1, 0, 65); size = 1; access(0, 8, 0);
        is(v, 0, "a load of 16 bits"); size = 2; access(1, 16, 65); access(0, 8, 0); is(v, 6944, "DIV unchanged");
        access(0, 4, 0);  is(v, 32'h4, "nothing sent");
        // ---- both ways at four speeds, the far end up to 2 % off
        for (n = 0; n < 4; n = n + 1) begin
            i = (n == 0) ? 6944 : (n == 1) ? 868 : (n == 2) ? 267 : 800;
            bit_ns = (n == 0) ? 1.0e9 / 115200 : (n == 1) ? 1.0e9 / 921600 : (n == 2) ? 1.0e9 / 3.0e6 : 1000.0;
            access(1, 8, i); n_got = 0;
            for (i = 0; i < 16; i = i + 1) begin sent[i] = $random(seed); access(1, 0, sent[i]); end
            t0 = $realtime; v = 0;
            while (!v[2]) access(0, 4, 0);
            dt = ($realtime - t0) / (160 * bit_ns);
            if (dt < 0.98 | dt > 1.01) begin wrong = wrong + 1; $display("16 bytes take %f of their time   WRONG", dt); end
            is(n_got, 16, "bytes sent");
            for (i = 0; i < 16; i = i + 1) is(got[i], sent[i], "a sent byte");
            bit_ns = bit_ns * ((n == 1) ? 0.98 : (n == 2) ? 1.02 : 1.0);
            for (i = 0; i < 40; i = i + 1) begin sent[i] = $random(seed); put(sent[i]); end
            access(0, 4, 0); is(v[15:8], 40, "bytes waiting"); is(v[4:3], 0, "no error");
            for (i = 0; i < 40; i = i + 1) begin access(0, 0, 0); is(v, {24'd1, sent[i]}, "a received byte"); end
            access(0, 0, 0); is(v, 0, "all taken");
        end
        // ---- no room to send: 16 and the one on the wire, then io_full, and nothing is lost or doubled
        bit_ns = 1000; n_got = 0;
        for (i = 0; i < 17; i = i + 1) begin access(1, 0, i); is(was_full, 0, "room"); end
        access(0, 4, 0); is(v[23:16], 16, "bytes to send"); is(v[2:1], 2'b01, "TXF");
        access(1, 0, 99); is(was_full, 1, "no room");
        i = 1; while (was_full) begin access(1, 0, 17); i = i + 1; end
        v = 0; while (!v[2]) access(0, 4, 0);
        is(n_got, 18, "bytes sent, full");
        for (i = 0; i < 18; i = i + 1) is(got[i], i, "a byte, full");
        // ---- the interrupts
        access(1, 12, 2); is(irq, 1, "TXIE, empty");
        access(1, 0, 1); access(1, 0, 2); is(irq, 0, "TXIE, a byte waits"); access(1, 12, 1); is(irq, 0, "RXIE, nothing");
        #30000;
        put(1); #(38 * bit_ns); is(irq, 0, "quiet too early"); #(4 * bit_ns); is(irq, 1, "quiet");
        access(0, 4, 0); is(v[7:0], 8'h25, "STATUS, quiet");
        put(2); is(irq, 1, "quiet stays"); access(0, 0, 0); is(irq, 1, "quiet, one left"); access(0, 0, 0); #40 is(irq, 0, "quiet ends");
        for (i = 0; i < 31; i = i + 1) begin put(i); is(irq, 0, "31 bytes"); end
        put(31); is(irq, 1, "32 bytes"); access(0, 0, 0); is(irq, 0, "31 are left");
        // ---- too many: the first 64 stay
        for (i = 32; i < 67; i = i + 1) put(i);
        access(0, 4, 0); is(v[15:8], 64, "64 wait"); is(v[4:3], 2'b01, "OVR");
        access(1, 4, 8); access(0, 4, 0); is(v[4:3], 0, "OVR cleared");
        for (i = 1; i < 65; i = i + 1) begin access(0, 0, 0); is(v, 256 + i, "a byte of 64"); end
        // ---- a byte without its stop bit, and a glitch
        line = 0; #(9.8 * bit_ns); line = 1; #(3 * bit_ns);
        access(0, 4, 0); is(v[4:3], 2'b10, "FERR"); is(v[0], 0, "FERR, no byte"); access(1, 4, 16);
        access(0, 4, 0); is(v[4:3], 0, "FERR cleared");
        #13 line = 0; #(0.3 * bit_ns); line = 1; #(12 * bit_ns); access(0, 4, 0); is(v[4:0], 5'h04, "a glitch");
        put(8'hA5); access(0, 0, 0); is(v, 32'h1A5, "after the glitch");
        $display("uart: %0d wrong", wrong);
        $finish;
    end
    initial begin #30_000_000 $display("uart: HANGS"); $finish; end
endmodule
