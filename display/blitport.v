// blitport.v: the way between the blitter (clk) and the DDR3 controller's clock (d_clk), blitter.md "How it is built": 16 orders there,
// 16 lines back. The places are counted in Gray code, and go through two flip-flops of the other clock.
//   put with we, addr, data, bytes: an order; used says how many are not with the controller yet. The one who puts looks at used.
//   have: a line has come, line; get takes it. Nobody may ask for more lines than there is room: 16.
//   Neither knows a reset: the blitter waits for the lines it has asked for (blitter.v).
module blitport (
    input  wire         clk,
    input  wire         put,
    input  wire         we,
    input  wire [29:5]  addr,
    input  wire [255:0] data,
    input  wire [31:0]  bytes,
    output wire [4:0]   used,
    output wire         have,
    output wire [255:0] line,
    input  wire         get,
    // ---- the DDR3's port
    input  wire         d_clk,
    output reg          b_sel,
    output reg          b_we,
    output reg  [29:5]  b_addr,
    output reg  [255:0] b_wdata,
    output reg  [31:0]  b_bytes,
    input  wire         b_take,
    input  wire         b_valid,
    input  wire [255:0] b_data
);
    function [4:0] gray(input [4:0] a); gray = a ^ (a >> 1); endfunction
    function [4:0] count(input [4:0] g); count = {g[4], ^g[4:3], ^g[4:2], ^g[4:1], ^g[4:0]}; endfunction

    // ================================================================ the orders
    reg  [313:0] orders [0:15] /* synthesis syn_ramstyle = "distributed_ram" */;
    reg  [4:0]   w = 0, w_gray = 0, w_1 = 0, w_2 = 0;               // the next place to be written; for d_clk
    reg  [4:0]   r = 0, t = 0, t_gray = 0, t_1 = 0, t_2 = 0;        // the next to be read; how many the controller has taken; for clk
    wire [4:0]   w_next = w + put, t_next = t + b_take;
    wire         load = !b_sel | b_take;
    assign       used = w - count(t_2);
    initial      b_sel = 0;
    always @(posedge clk) begin
        if (put) orders[w[3:0]] <= {we, addr, data, bytes};
        w <= w_next; w_gray <= gray(w_next);
        t_1 <= t_gray; t_2 <= t_1;
    end
    always @(posedge d_clk) begin
        w_1 <= w_gray; w_2 <= w_1;
        t <= t_next; t_gray <= gray(t_next);
        if (load) begin
            b_sel <= (gray(r) != w_2);
            if (gray(r) != w_2) r <= r + 1'b1;
            {b_we, b_addr, b_wdata, b_bytes} <= orders[r[3:0]];
        end
    end

    // ================================================================ the lines
    reg  [255:0] lines [0:15] /* synthesis syn_ramstyle = "distributed_ram" */;
    reg  [4:0]   lw = 0, lw_gray = 0, lw_1 = 0, lw_2 = 0, lr = 0;
    wire [4:0]   lw_next = lw + b_valid;
    assign       have = (gray(lr) != lw_2);
    assign       line = lines[lr[3:0]];
    always @(posedge d_clk) begin
        if (b_valid) lines[lw[3:0]] <= b_data;
        lw <= lw_next; lw_gray <= gray(lw_next);
    end
    always @(posedge clk) begin
        lw_1 <= lw_gray; lw_2 <= lw_1;
        if (get) lr <= lr + 1'b1;
    end
endmodule
