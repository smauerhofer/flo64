// test_tb.v: ddr3test on ddr3.v and the model, with 256 lines (make test). It reads the serial port;
// then a reset in the middle of a read, a bad line and a read that is lost: they must be found.
`timescale 1ns/1ps
module test_tb;
    reg  clk = 0, reset = 1;
    wire tx, sel, we, take, rvalid, ready, error;
    wire [29:5] addr;
    wire [255:0] wdata, rdata;
    wire [31:0] bytes;
    always #10 clk = !clk;
    ddr3test #(.ADDRESS_BITS(8), .DIV(20'd64)) test (.clk(clk), .reset(reset), .uart_tx(tx), .sel(sel), .we(we), .addr(addr),
        .wdata(wdata), .bytes(bytes), .take(take), .rvalid(rvalid), .rdata(rdata), .ready(ready), .error(error));
    ddr3 mem (.b_sel(1'b0), .b_we(1'b0), .b_addr(25'd0), .b_wdata(256'd0), .b_bytes(32'd0),
        .clk(clk), .reset(reset), .sel(sel), .we(we), .addr(addr), .wdata(wdata), .bytes(bytes), .take(take),
        .rvalid(rvalid), .rdata(rdata), .ready(ready), .error(error), .v_sel(1'b0), .v_addr(25'd0));
    reg [7:0] g; integer k, wrong = 0, good = 0, failed = 0; reg [31:0] last = 0;
    always begin
        @(negedge tx); #40; for (k = 0; k < 8; k = k + 1) begin #80; g[k] = tx; end #80;
        $write("%c", g); last = {last[23:0], g};
        if (last == "good") good = good + 1;
        if (last == "FAIL") failed = failed + 1;
    end
    initial begin
        #100 reset = 0;
        wait (good == 3);
        wait (test.state == 2 & test.going); reset = 1; #60 reset = 0;
        wait (good == 5); if (failed != 0) wrong = wrong + 1;
        wait (test.state == 2 & test.n == 9); mem.mc.find(25'd77); mem.mc.store[mem.mc.pi][37] = !mem.mc.store[mem.mc.pi][37];
        wait (failed == 1);
        wait (test.state == 2 & test.n == 9); mem.mc.silent = 1; wait (test.n == 10); #200 wait (error); mem.mc.silent = 0;
        wait (failed == 2);
        wait (good == 6);
        #3000 wrong = wrong + mem.mc.wrong;
        $display("ddr3: %0d reads, %0d writes, %0d wrong", mem.mc.reads, mem.mc.writes, wrong); $finish;
    end
    initial begin #20_000_000 $display("ddr3: HANGS, 1 or more wrong"); $finish; end
endmodule
