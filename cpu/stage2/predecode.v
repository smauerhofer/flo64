// predecode.v: what fetch and decode must know of an instruction a tick before it is decoded. No clock.
//
//   Fetch asks it about the instruction that it hands on (f_next_instr) and keeps the answer beside it
//   (f_p). So in decode's tick the registers and the kind of each constant are there at once.
//   Its tick is full already with the line store, so it does as little as it can: it does not look whether an
//   instruction is a right one. A wrong one (../isa.md) does nothing, whatever its operands
//   are; that is decoder.v's work, a tick later.
//   The rest must be the same as decoder.v says in step 0: a simulation compares it in every tick
//   (decode.v), and predecode_tb.v does it for all opcodes.
//
// ---------------------------------------------------------------- p
//   6..0    a_use, a_sel    the register that is operand A in step 0
//   13..7   b_use, b_sel    B
//   20..14  sr_alt, sr_two, sr: what sread.v reads (decoder.v)
//   21      not defined: exception 1
//   23..22  its last step (sequencer.v)
//   24      a call or jump that decode takes
//   25      it may write R (also 1 for some that are wrong and do nothing: a RET then waits)
//   26      it may store, not on a stack (as 25; not for CONS: its stores are in earlier steps)
//   30..27  the constant for A, 34..31 for B, 38..35 for sread.v (constants.v)

module predecode (
    input  wire [31:0] instr,
    output wire [38:0] p
);
    `include "selectors.vh"
    localparam [5:0] R = 6'h22, PC = 6'h27;
    localparam [6:0] IMM = 7'b00_11_000;
    wire [7:0] op = instr[7:0], b1 = instr[15:8], b2 = instr[23:16], b3 = instr[31:24];
    wire [5:0] g1 = b1[5:0], g2 = b2[5:0], g3 = b3[5:0];
    // a register outside the register file, if it is one at all
    function other(input [5:0] g); other = !file(g) & (g != PC); endfunction
    function [6:0] rd(input [5:0] g); reg [7:0] o; begin o = outside(g); rd = {o[5], o[6], o[4:0]}; end endfunction

    // d = x op y
    // Which register: first only from where in the instruction (cT .. c3), as the registers' numbers come at the same time
    localparam [2:0] cT = 0, cS = 1, cR = 2, cL = 3, c1 = 4, c2 = 5, c3 = 6;
    function [5:0] pick(input [2:0] c, input [5:0] g1, g2, g3); pick = c[2] ? (c[1] ? g3 : c[0] ? g2 : g1) : {4'b1000, c[1:0]}; endfunction
    wire f1 = file(g1), f2 = file(g2), f3 = file(g3);
    function infile(input [2:0] c, input f1, f2, f3); infile = !c[2] | (c[1] ? f3 : c[0] ? f2 : f1); endfunction
    wire o1 = other(g1), o2 = other(g2), o3 = other(g3);
    function isout(input [2:0] c, input o1, o2, o3); isout = c[2] & (c[1] ? o3 : c[0] ? o2 : o1); endfunction
    reg [2:0] xc, yc;
    always @*
        case (op[7:6])
            2'd1:    begin xc = b1[6] ? cT : c1; yc = b1[6] ? c1 : cT; end      // 4C, 50 .. 57
            2'd2:    begin xc = op[4] | op[5] ? c1 : c2; yc = c2; end         // 9x, Ax, Bx; 8C
            default: begin xc = c2; yc = c3; end                              // Dx, Ex, Fx
        endcase
    wire x_out = isout(xc, o1, o2, o3), y_out = isout(yc, o1, o2, o3);
    wire [5:0] x = pick(xc, g1, g2, g3), y = pick(yc, g1, g2, g3);

    reg       a_all, a_reg, b_all, b_reg;                  // it is a register; it is one if it is in the file
    reg [2:0] ac, bc;
    reg [6:0] sr;
    reg [3:0] ka, kb, ki;
    always @* begin
        a_all = 0; a_reg = 0; b_all = 0; b_reg = 0; ac = cT; bc = cT; sr = IMM; ka = 0; kb = 0; ki = 0;
        case (op)
        // ---- the stacks, T and S
        8'h01, 8'h0B, 8'h0D, 8'h3A, 8'h36, 8'h39, 8'h30: begin a_all = 1; ac = cR; end
        8'h1F: begin a_all = 1; ac = cR; kb = 7; end                                 // EXEC
        8'h38: begin a_all = 1; ac = cR; sr = 7'b00_10_010; end                      // PUSHF: ST
        8'h46, 8'h86, 8'hC6: begin a_all = 1; ac = cR; sr = 7'b00_00_100; end        // ENTER: FP
        8'h0A: begin a_all = 1; ac = cR; b_all = 1; end
        8'h0C: begin a_all = 1; ac = cR; b_all = 1; bc = cS; end
        8'h03, 8'h06, 8'h0F: begin a_all = 1; ac = cS; end
        8'h02, 8'h04, 8'h05, 8'h10, 8'h11, 8'h12, 8'h13, 8'h16, 8'h17, 8'h18, 8'h19, 8'h1A, 8'h1E, 8'h32, 8'h33, 8'h35:
               begin a_all = 1; ac = cS; b_all = 1; end
        8'h14, 8'h15, 8'h1D: begin a_all = 1; b_all = 1; bc = cS; end
        8'h2E, 8'h2F: begin a_all = 1; b_all = 1; bc = cS; ki = op[0] ? 10 : 9; end  // RPLACA, RPLACD
        8'h08, 8'h0E, 8'h1B, 8'h1C, 8'h34: a_all = 1;
        8'h20, 8'h21, 8'h22, 8'h23, 8'h24, 8'h25, 8'h26, 8'h27: begin a_all = 1; kb = 1; end
        8'h28, 8'h29, 8'h2A, 8'h2B: begin a_all = 1; kb = op[1] ? 2 : 1; end
        8'h2C, 8'h2D: begin a_all = 1; kb = op[0] ? 3 : 4; end                         // CAR, CDR
        8'h58, 8'h59: begin a_all = 1; kb = 5; end
        8'h5A: begin a_all = 1; ac = b1[4] ? cS : cT; b_all = 1; end                  // FSQRT .. FMAX
        8'h5B: begin a_all = 1; ac = cS; b_all = 1; end                              // UDIV .. DIVMODD
        8'h87: begin a_all = 1; kb = 6; end                                            // TTAG
        8'hC7: begin a_all = 1; ki = 2; end                                            // LITX24
        8'h31: begin a_all = 1; ac = cL; sr = 7'b00_01_110; end                      // CONS: HLIM
        8'h4D: ki = 1;                                                                 // SCF
        8'h7F: ki = 8;                                                                 // CLRC .. SETE
        // ---- registers by their number
        8'h44: begin a_reg = 1; ac = c1; kb = b1[6] ? 2 : 1;                 // INCR .. DECWR
                     ka = o1 ? (b1[6] ? 2 : 1) : 10; if (o1) sr = rd(g1); end
        8'h8A: begin a_reg = 1; ac = c1; ka = 6; kb = 8; if (o1) sr = rd(g1); end
        8'h50, 8'h51, 8'h52, 8'h53, 8'h54, 8'h55, 8'h56, 8'h57,
        8'h90, 8'h91, 8'h92, 8'h93, 8'h94, 8'h95, 8'h96, 8'h97, 8'h98, 8'h99, 8'h9A, 8'h9B, 8'h9C, 8'h9D, 8'h9E, 8'h9F,
        8'hA0, 8'hA1, 8'hA2, 8'hA3, 8'hE0, 8'hE1, 8'hE2, 8'hE3,
        8'hD0, 8'hD1, 8'hD2, 8'hD3, 8'hD4, 8'hD5, 8'hD6, 8'hD7, 8'hD8, 8'hD9, 8'hDA, 8'hDB, 8'hDC, 8'hDD, 8'hDE, 8'hDF:
               begin
                   ac = x_out ? yc : xc; a_reg = 1; bc = yc; b_reg = !x_out;
                   ka = 10; kb = 7; if (y_out) sr = rd(y); else if (x_out) sr = rd(x);
               end
        8'hB0, 8'hB1, 8'hB2, 8'hB3, 8'hB4, 8'hB5, 8'hB7, 8'hF0, 8'hF1, 8'hF2, 8'hF3, 8'hF5, 8'hF6:
               begin a_all = 1; ac = xc; b_all = 1; bc = yc; end
        8'hF4: begin a_all = 1; ac = c1; end                                        // FMA3: dst first
        8'hB6, 8'h89: begin a_all = 1; ac = c2; end                                        // ABS, CLZ, PCNT
        8'h4C: begin a_reg = 1; ac = yc; ka = y_out ? 0 : 10; if (y_out) sr = rd(y); end
        8'h8C: begin a_reg = !b1[7]; ac = c2; ka = b1[7] ? 6 : o2 ? 0 : 10; if (o2 & !b1[7]) sr = rd(g2); end
        8'h4B: begin b_all = 1; ka = b1[0] ? 1 : 4; end                                // SET, SETB
        8'h8B: begin b_all = 1; bc = c1; ka = b2[0] ? 1 : 4; end
        8'h40: ka = 5;
        8'h80: ka = 8;
        8'hC0: ka = 9;
        // ---- loads and stores
        8'h84, 8'h85: begin a_reg = 1; ac = c2; ka = o2 ? 0 : 10; if (o2) sr = rd(g2);
                            b_all = op[0]; bc = c1; end
        8'hC4, 8'hC5: begin
                   ac = (!b2[6] & (o2 | (op[0] & !o3))) ? c3 : c2; a_reg = 1;     // (o2 & b2[6]: g2 is not in the file)
                   ka = (o2 & b2[6]) ? 7 : 10;
                   bc = op[0] ? c1 : c3; b_all = op[0] | (!o2 & !b2[6] & !o3);
                   if (o2) sr = rd(g2); else if (!b2[6] & o3) sr = rd(g3);
                   ki = b2[6] ? 3 : (op[0] & !o3) ? 4 : 0;
               end
        // ---- jumps, interrupts
        8'h42, 8'h82, 8'hC2, 8'hCA: begin b_all = 1; bc = cR; ka = 10; end
        8'h4E, 8'h4F: begin b_all = 1; ka = 11; end
        8'h81, 8'hC1: begin b_all = 1; ka = 12; end
        8'h48: begin b_all = 1; bc = cR; ka = 4; ki = 5; end                         // UNEXT
        8'h88, 8'hC8: begin b_all = 1; bc = c1; ka = 4; ki = 6; end
        8'h49: begin b_all = 1; bc = cR; ka = 13; ki = 7; end                        // INTR
        8'h4A: begin b_all = 1; bc = cR; ka = 13; ki = 12; end                       // EXC
        8'h37: ka = 10;                                                                // WAIT
        default: ;
        endcase
    end
    wire [2:0] ak /* synthesis syn_keep = 1 */ = ac, bk /* synthesis syn_keep = 1 */ = bc;
    wire       a_use = a_all | (a_reg & infile(ak, f1, f2, f3)), b_use = b_all | (b_reg & infile(bk, f1, f2, f3));
    wire [5:0] a_sel = pick(ak, g1, g2, g3), b_sel = pick(bk, g1, g2, g3);

    // ---------------------------------------------------------------- the rest
    reg def;
    always @*
        casez (op)
            8'b00??_????: def = (op[5:0] <= 6'h3C);
            8'b0100_????: def = (op[3:0] != 4'h1) & (op[3:0] != 4'h5) & (op[3:0] != 4'h7);
            8'b0101_????: def = (op[3:0] <= 4'hB);
            8'h7F:        def = 1'b1;
            8'b1000_????: def = (op[3:0] <= 4'hC);
            8'b1001_????: def = 1'b1;
            8'b1010_00??: def = 1'b1;
            8'b1011_0???: def = 1'b1;
            8'b1111_0???: def = (op[2:0] != 3'd7);
            8'b1100_????: def = (op[3:0] <= 4'hB) & (op[3:0] != 4'h9);
            8'b1101_????: def = 1'b1;
            8'b1110_00??: def = 1'b1;
            default:      def = 1'b0;
        endcase
    wire two = (op == 8'h0E) | (op == 8'h0F) | (op == 8'h34) | (op == 8'h35)
             | ((op == 8'h89) & (b1[7:6] == 2'b00))
             | (op[7:2] == 6'b101000) | (op[7:2] == 6'b111000)
             | ((op == 8'hD7) & b1[5] & (b1[4:2] != 3'd0)) | (op == 8'hF4);
    wire [1:0] last = two ? 2'd1 : (op == 8'h31) ? 2'd3 : 2'd0;
    wire       call = (op[7:6] != 2'b00) & (op[5:1] == 5'b00001) | (op[7:1] == 7'b1100_101);
    reg        wr_r;
    always @*
        casez (op)
            8'h01, 8'h0A, 8'h0B, 8'h0C, 8'h0D, 8'h3B, 8'h30, 8'h46, 8'h86, 8'hC6, 8'h42, 8'h82, 8'hC2, 8'hCA,
            8'h1F, 8'h48, 8'h49, 8'h4A, 8'h36, 8'h38, 8'h39: wr_r = 1'b1;
            8'h4C, 8'b0101_0???: wr_r = !b1[6] & (g1 == R);
            8'h44, 8'h84, 8'hC4, 8'h88, 8'hC8, 8'h89, 8'h8A, 8'h8B, 8'h8C, 8'h9?, 8'b1010_00??, 8'hD?, 8'b1110_00??, 8'hB?, 8'hF?:
                                 wr_r = (g1 == R);
            default:             wr_r = 1'b0;
        endcase
    wire       st = (op == 8'h85) | (op == 8'hC5) | (op[7:1] == 7'b0010_111);
    assign p = {ki, kb, ka, st, wr_r, call, last, !def, sr, b_use, b_sel, a_use, a_sel};
endmodule

// The same, kept by itself in synthesis: else Gowin shares parts of it with the decoder, which lies elsewhere on the
// chip, and the way from the PC goes there and back twice.
module predecode_alone (
    input  wire [31:0] instr,
    output wire [38:0] p
) /* synthesis syn_hier = "hard" */;
    predecode pre (.instr(instr), .p(p));
endmodule
