// sread.v: the read of execute's registers in the flo64 processor, a tick early.
//
//   An instruction that reads one (MOVR T, PSP; ADDI2 r1, FP, 8; ...) gets it as the ALU's b.
//   A multiplexer over all of them in front of the ALU would be the processor's longest
//   path. So the value is chosen as the instruction comes from decode (take), into a
//   register: value.
//   The instruction that is in execute in that tick may be writing just that register:
//     - a pointer stepped by 8 or by ENTER, LEAVE: stackregs.v already gives the new one
//     - anything written with d, the ALU's late result (late): d itself
//   live = there is a valid instruction in execute. Whether it really goes on needs no
//   look: if it fails or its fault undoes it, the one behind it is thrown away too, and
//   if it waits, take is 0.
//   TMPL and ST are written from the very end of the ALU (DIVS, MULS, the flags), too late
//   for that. An instruction that reads one of them waits a tick in execute (settle, a
//   hold for forward.v): then the one before is through, and value takes the register.
//   (take in that tick: it was thrown away, and the next one wins.)
//   So MOVR T, ST; MOVR T, TMPL; PUSHF take a tick more.
//   FST too, and it waits until the FPU is empty (f_busy).
//
//   sel  00_nnn  stackregs.v: 0 PSP, 1 RSP of the program, 2, 3 of the interrupts, 4 FP, 5 LSP
//        01_nnn  limits.v: 0 .. 3 PSPL PSPH RSPL RSPH, 4 LSPL, 5 LSPH, 6 HLIM, 7 VEC
//        10_000  TMPH, 10_001 TMPL, 10_010 ST, 10_011 EADDR (stage 4's; it changes only
//                with a fault, which throws the reader away)
//        10_100  FST
//        11_xxx  imm, a constant from decode

module sread (
    input  wire        clk,
    input  wire        take,
    input  wire        live,
    input  wire [4:0]  sel,
    input  wire [63:0] imm,
    input  wire [31:0] ptr,            // from stackregs.v
    input  wire        ptr_late,
    input  wire [31:0] lim,            // from limits.v
    input  wire        lim_late,
    input  wire [63:0] tmph,
    input  wire        we_tmph,
    input  wire [63:0] tmpl,
    input  wire [12:0] st,
    input  wire [63:0] eaddr,
    input  wire [12:0] fst,
    input  wire        f_busy,
    input  wire [63:0] d,
    output reg  [63:0] value,
    output reg         settle
);
    wire late = live & ((sel[4:3] == 2'd0) ? ptr_late :
                        (sel[4:3] == 2'd1) ? lim_late : (sel[4:0] == 5'b10_000) & we_tmph);
    wire cut  = (sel[4:3] == 2'd1) & (sel[2:0] == 3'd7);            // VEC: bits 10..0 are 0
    wire [63:0] early = (sel[4:3] == 2'd0) ? {32'h0, ptr} :
                        (sel[4:3] == 2'd1) ? {32'h0, lim} : (sel[4:3] == 2'd2) ? (sel[0] ? eaddr : tmph) : imm;
    wire [63:0] mask  = {{32{sel[4]}}, {21{1'b1}}, {11{!cut}}};
    reg        is_st, is_fst;
    initial settle = 1'b0;
    always @(posedge clk) begin
        settle <= take ? (sel[4:3] == 2'd2) & (sel[2] | (sel[1] ^ sel[0])) : settle & is_fst & f_busy;
        if (take) begin is_st <= sel[1]; is_fst <= sel[2]; end
        if (take)        value <= late ? (d & mask) : early;
        else if (settle) value <= is_fst ? {51'h0, fst} : is_st ? {51'h0, st} : tmpl;
    end
endmodule
