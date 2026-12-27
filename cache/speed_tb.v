// speed_tb.v: how many ticks an access takes, in the caches on the DDR3's model (make speed)
`timescale 1ns/1ps
module speed_tb;
    reg  clk = 0, reset = 1;
    always #10 clk = !clk;
    reg          l_sel = 0, m_sel = 0, b_we = 0;
    reg  [29:5]  line = 0;
    reg  [29:3]  a = 0;
    wire         l_ready, m_ready, d_sel, d_we, d_take, d_rvalid;
    wire [255:0] d_wdata, d_rdata;
    wire [29:5]  d_addr;
    wire [31:0]  d_bytes;
    cache dut (.clk(clk), .reset(reset), .next_line(line), .l_sel(l_sel), .l_addr(line), .l_rdata(), .l_ready(l_ready),
        .snoop(1'b0), .snoop_line(25'd0), .m_sel(m_sel), .b_we(b_we), .b_line(1'b0), .b_addr(a), .b_be(8'hFF), .b_wdata(256'd0),
        .m_rdata(), .m_ready(m_ready), .q_index(9'd0), .x_addr(27'd0), .q_hit(), .q_cell(), .wt_base(18'h3C000),
        .wt_mask(18'h3C000), .wt_on(1'b1), .flush(1'b0), .d_sel(d_sel), .d_we(d_we), .d_addr(d_addr), .d_wdata(d_wdata),
        .d_bytes(d_bytes), .d_take(d_take), .d_rvalid(d_rvalid), .d_rdata(d_rdata));
    ddr3 mem (.v_sel(1'b0), .v_addr(25'd0), .b_sel(1'b0), .b_we(1'b0), .b_addr(25'd0), .b_wdata(256'd0), .b_bytes(32'd0),
        .clk(clk), .reset(reset), .sel(d_sel), .we(d_we), .addr(d_addr), .wdata(d_wdata), .bytes(d_bytes),
        .take(d_take), .rvalid(d_rvalid), .rdata(d_rdata));
    integer n, i, sum;
    task data(input w, input [29:3] at);
        begin
            #1 b_we = w; a = at; m_sel = 1; n = 0;
            begin : loop forever begin @(posedge clk); n = n + 1; if (m_ready) disable loop; end end
            #1 m_sel = 0; @(posedge clk);
        end
    endtask
    task code(input [29:5] at);
        begin
            #1 line = at; @(posedge clk); #1 l_sel = 1; n = 0;
            begin : loop forever begin @(posedge clk); n = n + 1; if (l_ready) disable loop; end end
            #1 l_sel = 0; @(posedge clk); @(posedge clk);
        end
    endtask
    initial begin
        #100 reset = 0; wait (mem.ready); repeat (600) @(posedge clk);
        sum = 0; for (i = 0; i < 100; i = i + 1) begin data(0, 27'h8000 + 4 * i); sum = sum + n; repeat (20) @(posedge clk); end
        $display("speed: the data port, a line from the DDR3: %0d ticks on average", sum / 100);
        data(0, 27'h8000); $display("speed: the data port, a hit: %0d ticks", n);
        data(1, 27'h8000); $display("speed: the data port, a store that hits: %0d ticks", n);
        sum = 0; for (i = 0; i < 100; i = i + 1) begin code(25'h4000 + i); sum = sum + n; repeat (20) @(posedge clk); end
        $display("speed: a line of code from the DDR3: %0d ticks on average", sum / 100);
        code(25'h2000); $display("speed: a line of code from the D-cache: %0d ticks", n);
        code(25'h2000); $display("speed: a line of code, a hit: %0d ticks", n);
        $finish;
    end
endmodule
