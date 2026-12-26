// uarts_tb.v: the eight serial ports together, uarts.v: each port's TX goes to its own RX. Bytes go out to random ports, and must
// come back from the same port and in order; also exception 7, other widths, and that only the right port asks. uart.v itself: uart_tb.v.
`timescale 1ns/1ps
module uarts_tb;
    reg         clk = 0, reset = 1;
    always #10 clk = !clk;
    reg         io_sel = 0, io_we = 0;
    reg  [1:0]  io_size = 2;
    reg  [15:0] io_addr = 0;
    reg  [31:0] io_wdata = 0;
    wire [31:0] io_rdata;
    wire        io_ready, io_full;
    wire [8:1]  irq, wires;
    uarts #(.BAUD(3_000_000)) dut (.clk(clk), .reset(reset), .io_sel(io_sel), .io_we(io_we), .io_size(io_size), .io_addr(io_addr),
        .io_wdata(io_wdata), .io_rdata(io_rdata), .io_ready(io_ready), .io_full(io_full), .irq(irq), .rx(wires), .tx(wires));
    integer     seed = 1, wrong = 0, i, k, n, fulls = 0, back = 0, ticks;
    reg  [7:0]  q [0:8191];
    integer     in [1:8], out [1:8];
    reg  [31:0] got;
    reg         was_full;
    task bad(input [8*30-1:0] what); begin wrong = wrong + 1; if (wrong < 20) $display("%0t %0s   WRONG", $time, what); end endtask
    task access(input we, input [1:0] size, input integer port, input [11:0] addr, input [31:0] data);
        begin
            io_sel = 1; io_we = we; io_size = size; io_addr = {port[3:0], addr}; io_wdata = data; ticks = 0;
            #1; while (!io_ready) begin @(posedge clk); #2; ticks = ticks + 1; if (ticks == 20) begin $display("no answer, 1 or more wrong"); $finish; end end
            got = io_rdata; was_full = io_full; if (ticks != 3) bad("not 4 ticks");
            @(posedge clk); #2 io_sel = 0;
            if ($random(seed) & 1) begin @(posedge clk); #2; if (io_ready) bad("io_ready twice"); end
        end
    endtask
    task takes(input integer p);
        begin
            access(0, 2, p, 0, 0);
            if (got[8]) begin
                if (out[p] == in[p]) bad("a byte that nobody sent"); else if (got !== {24'd1, q[p * 512 + out[p] % 512]}) bad("another byte");
                out[p] = out[p] + 1; back = back + 1;
            end else if (got !== 0) bad("DATA without VALID");
        end
    endtask
    initial begin
        if ($value$plusargs("seed=%d", seed)) ;
        for (i = 1; i <= 8; i = i + 1) begin in[i] = 0; out[i] = 0; end
        repeat (4) @(posedge clk); #2 reset = 0; @(posedge clk); #2;
        for (i = 1; i <= 8; i = i + 1) begin                    // TXIE of one alone; each keeps its own DIV
            access(1, 2, i, 12, 2); if (irq !== (8'd1 << (i - 1))) bad("the interrupt of another port");
            access(1, 2, i, 12, 0); if (irq !== 0) bad("the interrupt after TXIE = 0");
            access(1, 2, i, 8, 256 + 16 * i);
        end
        for (i = 1; i <= 8; i = i + 1) begin access(0, 2, i, 8, 0); if (got != 256 + 16 * i) bad("DIV"); end
        for (i = 0; i < 12000; i = i + 1) begin
            n = $unsigned($random(seed)) % 8 + 1;
            case ($unsigned($random(seed)) % 8)
                0, 1, 2: if (in[n] - out[n] < 60) begin
                    k = $random(seed); access(1, 2, n, 0, k);
                    if (was_full) fulls = fulls + 1; else begin q[n * 512 + in[n] % 512] = k[7:0]; in[n] = in[n] + 1; end
                end
                3: begin access($random(seed), 3, n, 0, $random(seed)); if (was_full | got !== 0) bad("64 bits"); end
                4: begin access(0, 2, n, 4, 0); if (got[4:3] != 0) bad("OVR or FERR"); if (got[15:8] > in[n] - out[n]) bad("the count"); end
                default: takes(n);
            endcase
            if (i % 1000 < 300) repeat ($unsigned($random(seed)) % 100) @(posedge clk);
            #2;
        end
        repeat (12000) @(posedge clk); #2;
        for (n = 1; n <= 8; n = n + 1) begin while (out[n] != in[n]) begin k = out[n]; takes(n); if (out[n] == k) begin bad("a byte is lost"); out[n] = in[n]; end end takes(n); end
        $display("uarts: %0d bytes there and back, %0d times no room; %0d wrong", back, fulls, wrong);
        $finish;
    end
endmodule
