// regfile.v: the registers of the flo64 processor, in stage 2 (decode).
//
//   r0 .. r31   32 general registers of 64 bits; r0 is a normal register
//   T, S, R, L  4 special registers of 64 bits, used by special opcodes only
//
// flo64: flo32's register file, 64 bits wide, with r0 .. r31 in block RAM instead of
// LUT memory (cpu.md, Size). The selectors, the ports and what a read returns are as in
// flo32; only the timing of the read address changes (below).
//
// ---------------------------------------------------------------- register selectors
// A register is selected with 6 bits:
//
//   bit 5      0 = the register file       1 = a special register
//   bits 4..0  the register, 0 .. 31       the special register, all 5 bits:
//                                            00000 T, 00001 S, 00010 R, 00011 L
//                                            (here, in the register file);
//                                            the others are in stage 3 and fetch
//
// A special selector with bits 4..2 not 000 is not a register of this file: it is never
// written here and reads as 0.
//
// ---------------------------------------------------------------- the ports
// Two read ports, A and B, for decode, and two write ports for writeback, written at
// the rising edge:
//
//   W    any register (6-bit selector), when w_en is 1
//   W2   a special register only (w2_sel: 00 = T, 01 = S, 10 = R, 11 = L), when w2_en
//
// When W and W2 write the same register in the same tick, W wins.
//
// ---------------------------------------------------------------- block RAM
// A block RAM reads at the clock edge: the address goes in at the edge, the word comes
// out after it. flo32 already works the read selectors out a tick early (decode's
// pre-decode) and keeps them in registers, d_a_sel and d_b_sel. So decode gives this
// file both: a_sel / b_sel, the selector of the instruction in decode now (d_a_sel),
// and a_nsel / b_nsel, the one d_a_sel will take at the next edge. The block RAM reads
// a_nsel at the edge, and in the tick after it a_sel is that selector and the word is
// there. A block RAM is read every tick, also while decode holds (then a_nsel = a_sel).
//
// What the block RAM gives is the register as it was at the edge. Two writes are not in
// it yet, and are passed through instead:
//
//   - a write in this tick (w_data): as in flo32, decode sees the value being written;
//   - a write at the edge of the read itself (the block RAM reads the old word then):
//     at that edge byp_a notes that w_sel was a_nsel, and w_q keeps w_data.
//
// Each read port has its own copy of r0 .. r31 (two block RAMs of 32 x 64 bits each,
// written together): 4 BSRAM blocks in all (each 512 x 32; only 32 words used). They
// start at 0 when the FPGA is loaded, and reset does not clear them. reset clears T,
// S, R and L. T, S, R, L stay in flip-flops: they are also always on the outputs t, s,
// r, l.

module regfile (
    input  wire        clk,
    input  wire        reset,          // synchronous, active high: T, S, R, L to 0

    // read port A: a_sel now, a_nsel at the next edge (the block RAM's address)
    input  wire [5:0]  a_sel,
    input  wire [5:0]  a_nsel,
    output wire [63:0] a_data,

    // read port B
    input  wire [5:0]  b_sel,
    input  wire [5:0]  b_nsel,
    output wire [63:0] b_data,

    // write port W
    input  wire        w_en,
    input  wire [5:0]  w_sel,
    input  wire [63:0] w_data,

    // write port W2: the special registers only
    input  wire        w2_en,
    input  wire [1:0]  w2_sel,         // 00 = T, 01 = S, 10 = R, 11 = L
    input  wire [63:0] w2_data,

    // the special registers, always readable
    output wire [63:0] t,
    output wire [63:0] s,
    output wire [63:0] r,
    output wire [63:0] l
);
    // a selector names a register of this file: r0 .. r31, or T, S, R, L
    function here(input [5:0] sel);
        here = !sel[5] | (sel[4:2] == 3'b000);
    endfunction

    wire w_here = w_en && here(w_sel);
    wire w_file = w_en && !w_sel[5];                   // a write to r0 .. r31

    // ================================================================ r0 .. r31
    // two copies, one for each read port: a read and a write port each
    (* ram_style = "block" *) reg [63:0] regs_a [0:31];
    (* ram_style = "block" *) reg [63:0] regs_b [0:31];

    integer i;
    initial for (i = 0; i < 32; i = i + 1) begin regs_a[i] = 64'h0; regs_b[i] = 64'h0; end

    reg [63:0] ram_a, ram_b;                           // the words read at the edge
    always @(posedge clk) begin
        if (w_file) regs_a[w_sel[4:0]] <= w_data;
        ram_a <= regs_a[a_nsel[4:0]];
    end
    always @(posedge clk) begin
        if (w_file) regs_b[w_sel[4:0]] <= w_data;
        ram_b <= regs_b[b_nsel[4:0]];
    end

    // the write at the edge of the read, which the block RAM does not show yet
    reg        byp_a, byp_b;
    reg [63:0] w_q;
    always @(posedge clk) begin
        byp_a <= w_file && (w_sel[4:0] == a_nsel[4:0]);
        byp_b <= w_file && (w_sel[4:0] == b_nsel[4:0]);
        w_q   <= w_data;
    end
    wire [63:0] file_a = byp_a ? w_q : ram_a;
    wire [63:0] file_b = byp_b ? w_q : ram_b;

    // ================================================================ T, S, R, L
    wire [63:0] special [0:3];         // 0 = T, 1 = S, 2 = R, 3 = L

    // W2 first, then W: W wins when both write the same one
    genvar k;
    generate
        for (k = 0; k < 4; k = k + 1) begin : sp
            reg [63:0] v;
            always @(posedge clk)
                if (reset)                                          v <= 64'h0;
                else if (w_here && w_sel[5] && w_sel[1:0] == k)     v <= w_data;
                else if (w2_en && w2_sel == k)                      v <= w2_data;
            assign special[k] = v;
        end
    endgenerate

    // ================================================================ reading
    // what is stored, then the value being written passed through (W before W2)
    wire [63:0] a_stored = !a_sel[5] ? file_a :
                           here(a_sel) ? special[a_sel[1:0]] : 64'h0;
    wire [63:0] b_stored = !b_sel[5] ? file_b :
                           here(b_sel) ? special[b_sel[1:0]] : 64'h0;

    wire [5:0] w2_full = {1'b1, 3'b000, w2_sel};   // W2's selector as 6 bits

    assign a_data = (w_here && a_sel == w_sel)          ? w_data  :
                    (w2_en  && a_sel == w2_full)        ? w2_data : a_stored;
    assign b_data = (w_here && b_sel == w_sel)          ? w_data  :
                    (w2_en  && b_sel == w2_full)        ? w2_data : b_stored;
    assign t      = (w_here && w_sel == 6'b100000)      ? w_data  :
                    (w2_en  && w2_sel == 2'b00)         ? w2_data : special[0];
    assign s      = (w_here && w_sel == 6'b100001)      ? w_data  :
                    (w2_en  && w2_sel == 2'b01)         ? w2_data : special[1];
    assign r      = (w_here && w_sel == 6'b100010)      ? w_data  :
                    (w2_en  && w2_sel == 2'b10)         ? w2_data : special[2];
    assign l      = (w_here && w_sel == 6'b100011)      ? w_data  :
                    (w2_en  && w2_sel == 2'b11)         ? w2_data : special[3];
endmodule
