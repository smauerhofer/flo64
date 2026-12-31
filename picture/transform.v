// transform.v: the 8 x 8 cosine transform backwards, for JPEG and later MPEG-1/2 (jpeg.md, "The transform"): the same as jpegmodel.c's, bit for bit.
//   In: put with at (8 * row + column) and value, in any order; what is not put is 0. end_ closes the block; it may come with the last put.
//   Only while ready. tag goes with the block. There are two places, so the next block can come while one is worked on.
//   Out: 64 samples, one a tick, from left to right and from the top down, with the tag; the first only when room is 1.
//   128 ticks a block: first the columns, then the rows, 8 products a tick.
module transform #(parameter TAG = 1) (
    input  wire              clk,
    input  wire              reset,             // everything is forgotten
    output wire              ready,
    output wire              idle,              // no block is here
    input  wire              put,
    input  wire [5:0]        at,
    input  wire signed [11:0] value,
    input  wire              end_,
    input  wire [TAG-1:0]    tag,
    input  wire              room,              // for all 64 samples of the next block
    output reg               s_valid,
    output reg  [5:0]        s_at,
    output reg  signed [8:0] s,
    output reg  [TAG-1:0]    s_tag
);
    // cos(k pi / 16) / 2, for k = 0 / sqrt 2, with 17 binary places: value i's part in sample k, and its sign
    function [16:0] factor(input [2:0] i, input [2:0] k);
        reg [4:0] a; reg [3:0] b; reg [15:0] c;
        begin
            a = {k, 1'b1} * i;                              // (2 k + 1) i modulo 32: the angle
            if (a[4]) a = -a;                               // 0 .. 16
            b = a[4] ? 4'd0 : a[3] ? 5'd16 - a : a[3:0];    // 0 .. 8
            case (b)
                4'd1: c = 16'd64277;  4'd2: c = 16'd60547;  4'd3: c = 16'd54491;  4'd4: c = 16'd46341;
                4'd5: c = 16'd36410;  4'd6: c = 16'd25080;  4'd7: c = 16'd12785;  default: c = 16'd0;
            endcase
            if (i == 0) factor = 17'd46341;
            else factor = (a[4] | a[3]) ? -{1'b0, c} : {1'b0, c};
        end
    endfunction

    // ================================================================ the blocks that come in
    reg  [1:0]     full;                                    // closed, and not yet through the columns
    reg            in, work;                                // the place that is filled, that is worked on
    reg  [63:0]    have [0:1];                              // the values that were put
    reg  [TAG-1:0] tags [0:1];
    assign         ready = !full[in];

    // ================================================================ the steps: the columns, then the rows
    reg            rows;
    reg  [2:0]     line, k;                                 // which column or row; which of its 8 results
    reg  [TAG-1:0] tag_r;                                   // the block's in the rows
    wire           step = rows ? (line != 0 || k != 0 || room) : full[work];
    wire           last = step & (line == 3'd7) & (k == 3'd7);
    always @(posedge clk) begin
        if (put) have[in][at] <= 1'b1;
        if (end_) begin full[in] <= 1'b1; tags[in] <= tag; in <= !in; end
        if (step) {line, k} <= {line, k} + 1'b1;
        if (last) begin
            rows <= !rows;
            if (!rows) begin tag_r <= tags[work]; have[work] <= 64'd0; full[work] <= 1'b0; work <= !work; end
        end
        if (reset) begin full <= 2'b00; in <= 1'b0; work <= 1'b0; have[0] <= 64'd0; have[1] <= 64'd0; rows <= 1'b0; line <= 3'd0; k <= 3'd0; end
    end

    // ================================================================ 8 values at once, their products, the sum
    reg            v1, v2, v3, v4, r1, r2, r3, r4;          // something is there; it belongs to the rows
    assign         idle = full == 0 & !rows & !(v1 | v2 | v3 | v4 | s_valid);
    reg  [5:0]     a1, a2, a3, a4;                          // the result's place: line, k
    reg  signed [37:0] sum;
    wire signed [37:0] whole = sum + (r4 ? 38'sd1048576 : 38'sd4096);
    wire signed [16:0] sample = whole[37:21];
    wire           t_we = v4 & !r4;
    wire signed [34:0] p [0:7];
    genvar g;
    generate for (g = 0; g < 8; g = g + 1) begin : lane
        reg  signed [11:0] values [0:15] /* synthesis syn_ramstyle = "distributed_ram" */;     // row g: place, column
        reg  signed [17:0] t [0:7]       /* synthesis syn_ramstyle = "distributed_ram" */;     // column g: row, 4 binary places
        wire signed [11:0] value_q = values[{work, line}];
        wire signed [17:0] t_q = t[line];
        wire               here = have[work][{g[2:0], line}];
        reg  signed [17:0] v;
        reg  signed [16:0] f;
        reg  signed [34:0] product;
        always @(posedge clk) begin
            if (put & at[5:3] == g) values[{in, at[2:0]}] <= value;
            if (t_we & a4[5:3] == g) t[a4[2:0]] <= whole[30:13];
            v <= rows ? t_q : here ? {{6{value_q[11]}}, value_q} : 18'sd0;
            f <= factor(g[2:0], k);
            product <= v * f;
        end
        assign p[g] = product;
    end endgenerate
    reg  signed [35:0] half0, half1;
    always @(posedge clk) begin
        {v1, r1, a1} <= {step, rows, line, k};
        {v2, r2, a2} <= {v1, r1, a1};
        {v3, r3, a3} <= {v2, r2, a2};
        {v4, r4, a4} <= {v3, r3, a3};
        half0 <= p[0] + p[1] + p[2] + p[3];
        half1 <= p[4] + p[5] + p[6] + p[7];
        sum   <= half0 + half1;
        s_valid <= v4 & r4;
        s_at <= a4;
        s    <= sample > 17'sd255 ? 9'sd255 : sample < -17'sd256 ? -9'sd256 : sample[8:0];
        s_tag <= tag_r;                                     // the next block's rows begin 64 ticks later
        if (reset) begin v1 <= 1'b0; v2 <= 1'b0; v3 <= 1'b0; v4 <= 1'b0; s_valid <= 1'b0; end
    end
endmodule
