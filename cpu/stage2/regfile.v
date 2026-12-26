// regfile.v: the register file of the flo64 processor, in stage 2 (decode): r0 .. r31 and
// T, S, R, L, 64 bits each. After flo32's regfile.v.
//
// A register is selected with 6 bits (../isa.md): 0nnnnn = rn, 1000nn = T, S, R, L. The
// other selectors are registers outside this file: never written here, read as 0.
//
// ---------------------------------------------------------------- the ports
//   A, B   read, for decode
//   W      writes any register
//   W2     writes T, S, R or L (w2_sel 0 .. 3). If W writes the same one, W wins.
//   FP     writes any register: a result of the FPU or the divider. Never the same one as W or W2 in the same
//          tick: an instruction that writes a register waits as long as a result for it is on its way
//
// ---------------------------------------------------------------- LUT RAM
// r0 .. r31 are in LUT RAM, one copy for each read port, and read in the tick of a_sel. So a
// write is there from the next tick on, and only the one in this tick is passed on (w_data).
// (Block RAM needs its address a tick early: that was one of the longest ways of the
// processor, from the PC through a decoder, and from the stack caches through advance.)
// LUT RAM has one write port. So FP has copies of its own, and in_fp says for each register which of
// the two has been written last.
// T, S, R, L are flip-flops, and always on the outputs t, s, r, l.
// reset clears T, S, R, L; r0 .. r31 are 0 after loading the FPGA.

module regfile (
    input  wire        clk,
    input  wire        reset,

    input  wire [5:0]  a_sel,
    output wire [63:0] a_data,
    input  wire [5:0]  b_sel,
    output wire [63:0] b_data,

    input  wire        w_en,
    input  wire [5:0]  w_sel,
    input  wire [63:0] w_data,
    input  wire        w2_en,
    input  wire [1:0]  w2_sel,
    input  wire [63:0] w2_data,
    input  wire        fp_en,
    input  wire [5:0]  fp_sel,
    input  wire [63:0] fp_data,

    output wire [63:0] t,
    output wire [63:0] s,
    output wire [63:0] r,
    output wire [63:0] l
);
    wire w_file = w_en & !w_sel[5];
    wire w_top  = w_en & (w_sel[5:2] == 4'b1000);
    wire fp_file = fp_en & !fp_sel[5];
    wire fp_top  = fp_en & fp_sel[5];

    // ================================================================ r0 .. r31
    reg [63:0] regs_a [0:31] /* synthesis syn_ramstyle = "distributed_ram" */;
    reg [63:0] regs_b [0:31] /* synthesis syn_ramstyle = "distributed_ram" */;
    reg [63:0] fps_a [0:31] /* synthesis syn_ramstyle = "distributed_ram" */;
    reg [63:0] fps_b [0:31] /* synthesis syn_ramstyle = "distributed_ram" */;
    reg [31:0] in_fp;
    integer i;
    initial begin
        in_fp = 32'h0;
        for (i = 0; i < 32; i = i + 1) begin regs_a[i] = 64'h0; regs_b[i] = 64'h0; fps_a[i] = 64'h0; fps_b[i] = 64'h0; end
    end

    always @(posedge clk) if (w_file) begin
        regs_a[w_sel[4:0]] <= w_data;
        regs_b[w_sel[4:0]] <= w_data;
    end
    always @(posedge clk) if (fp_file) begin
        fps_a[fp_sel[4:0]] <= fp_data;
        fps_b[fp_sel[4:0]] <= fp_data;
    end
    always @(posedge clk)
        for (i = 0; i < 32; i = i + 1)
            if (fp_file & (fp_sel[4:0] == i))     in_fp[i] <= 1'b1;
            else if (w_file & (w_sel[4:0] == i))  in_fp[i] <= 1'b0;

    // ================================================================ T, S, R, L
    reg [63:0] top [0:3];
    always @(posedge clk)
        for (i = 0; i < 4; i = i + 1)
            if (reset)                              top[i] <= 64'h0;
            else if (w_top & (w_sel[1:0] == i))     top[i] <= w_data;
            else if (w2_en & (w2_sel == i))         top[i] <= w2_data;
            else if (fp_top & (fp_sel[1:0] == i))   top[i] <= fp_data;
    // with this tick's writes
    wire [63:0] now [0:3];
    genvar k;
    generate
        for (k = 0; k < 4; k = k + 1) begin : n
            assign now[k] = (w_top & (w_sel[1:0] == k)) ? w_data :
                            (w2_en & (w2_sel == k))     ? w2_data :
                            (fp_top & (fp_sel[1:0] == k)) ? fp_data : top[k];
        end
    endgenerate
    assign t = now[0];
    assign s = now[1];
    assign r = now[2];
    assign l = now[3];

    // ================================================================ reading
    wire [63:0] file_a = (w_file & (w_sel == a_sel)) ? w_data : (fp_file & (fp_sel == a_sel)) ? fp_data :
                         in_fp[a_sel[4:0]] ? fps_a[a_sel[4:0]] : regs_a[a_sel[4:0]];
    wire [63:0] file_b = (w_file & (w_sel == b_sel)) ? w_data : (fp_file & (fp_sel == b_sel)) ? fp_data :
                         in_fp[b_sel[4:0]] ? fps_b[b_sel[4:0]] : regs_b[b_sel[4:0]];
    assign a_data = !a_sel[5] ? file_a : (a_sel[4:2] == 3'd0) ? now[a_sel[1:0]] : 64'h0;
    assign b_data = !b_sel[5] ? file_b : (b_sel[4:2] == 3'd0) ? now[b_sel[1:0]] : 64'h0;
endmodule
