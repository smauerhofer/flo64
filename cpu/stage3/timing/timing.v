// timing.v: stage 3's parts between registers, only to see their size and speed on the
// chip (make timing). Not for the board: the pins are any pins.
//
//   One bit a tick goes into a long shift register: the operands. The results go into
//   registers, and from there, XORed down to one bit in two steps, to a pin, so that
//   nothing is optimized away and only the path through the part is long.
//   WHAT = 0: alu.v with the flags register and a condition; 1: mul.v; 2: the shifter;
//          3: count.v; 4: path.v, execute's parts connected

module timing #(parameter WHAT = 0) (
    input  wire clk,
    input  wire si,
    output reg  so
);
    localparam W = (WHAT == 4) ? 480 : 204;
    reg  [W-1:0] sr;
    always @(posedge clk) sr <= {sr[W-2:0], si};
    // the operands' registers of their own, as in the processor
    reg  [W-1:0] x;
    always @(posedge clk) x <= sr;

    wire [135:0] out;
    generate
        if (WHAT == 0) begin : g
            wire [63:0] y, ty;
            wire [3:0]  fl, f;
            wire        take;
            wire [18:0] c0;
            reg  [18:0] ctl;           // made in decode, a tick early
            aluctl d (.op(sr[5:0]), .ctl(c0));
            always @(posedge clk) ctl <= c0;
            alu u (.ctl(ctl), .a(x[69:6]), .b(x[133:70]), .b_cp(x[133:70]), .cin(f[0]), .tmpl(x[197:134]),
                   .y(y), .ys(), .tmpl_y(ty), .flags(fl));
            flags r (.clk(clk), .reset(1'b0), .en(x[198]), .mask(x[202:199]), .alu_flags(fl),
                     .load(x[203]), .old(x[202:199]), .f(f));
            cond c (.cond(x[202:199]), .f(f), .tz(x[198]), .take(take));
            assign out = {7'h0, take, y, ty};
        end else if (WHAT == 1) begin : g
            wire [127:0] p;
            wire         z, n;
            mul u (.clk(clk), .a(x[63:0]), .b(x[127:64]), .sgn(x[128]), .p(p), .z(z), .n(n));
            assign out = {6'h0, z, n, p};
        end else if (WHAT == 2) begin : g
            wire [63:0] y;
            wire        c, v;
            shifter u (.kind(x[2:0]), .v(x[66:3]), .n(x[72:67]), .cin(x[73]), .y(y), .c(c), .ovf(v));
            assign out = {70'h0, c, v, y};
        end else if (WHAT == 4) begin : g
            path u (.clk(clk), .d(sr), .out(out));     // it has its own registers
        end else begin : g
            wire [6:0] l, p;
            count u (.a(x[63:0]), .clz(l), .pcnt(p));
            assign out = {122'h0, l, p};
        end
    endgenerate

    reg [135:0] o;
    reg [16:0]  o2;
    integer i;
    always @(posedge clk) begin
        o <= out;
        for (i = 0; i < 17; i = i + 1) o2[i] <= ^o[8*i +: 8];
        so <= ^o2;
    end
endmodule
