// decoder.v: the decoder of the flo64 processor, in stage 2 (decode). No clock: from the
// instruction, its address and the sequencer's step, the two operands (a register of the
// register file, or a constant), the value from sread.v (a register of execute, or a third
// constant), and execute's control word (../control.vh). The instructions: ../isa.md.
//
// decode.v uses it three times; two of them only for the registers that are read.
//
// An opcode that is not defined: undef = 1, and nothing else happens (exception 1 comes
// from decode.v). A defined one with a wrong register or wrong bits does nothing.
//
// ---------------------------------------------------------------- the operands
// A register outside the register file can only be the ALU's b. So for "x op y":
//     y outside:  a = x, b = y           x outside:  a = y, b = x, and SUB turns into RSB
//     none:       a = x, b = y
// A write to such a register, and a jump by a write to PC, takes the ALU's sum. A plain
// move is a + 0; only a move of a into PC jumps to a itself, which is a tick faster.

`include "control.vh"

module decoder (
    input  wire [31:0] pc,
    input  wire [31:0] instr,
    input  wire [1:0]  step,
    input  wire        inject,         // an INTR or EXC that fetch has put in
    input  wire        pred,           // fetch has taken the jump of this UNEXT or RET
    input  wire        bank,           // I of ST: the interrupts' stacks are in use

    output reg         a_use,          // 1: the register a_sel, 0: a_const
    output reg  [5:0]  a_sel,
    output wire [63:0] a_const,
    output reg         b_use,
    output reg  [5:0]  b_sel,
    output wire [63:0] b_const,
    output reg  [4:0]  sr,             // sread.v's sel, without the bank
    output reg         sr_two,         // it has two banks (decode.v puts the right one in);
    output reg         sr_alt,         // it is an i-name: the other bank
    output wire [63:0] imm,

    output reg         call,           // a jump or call to target: decode does it
    output wire [31:0] target,
    output wire        undef,
    output wire [`CONTROL_BITS-1:0] control
) /* synthesis syn_romstyle = "logic" */;
    `CONTROL_DECLARE(reg)
    assign control = `CONTROL;

    // ================================================================ names
    localparam [5:0] ADD = 6'h00, ADC = 6'h01, SUB = 6'h02, SBC = 6'h03, TADD = 6'h04,
                     CSUB = 6'h05, TSUB = 6'h06, DIVS = 6'h07, AND = 6'h08, OR = 6'h09,
                     XOR = 6'h0A, INV = 6'h0B, RSB = 6'h0C, RSC = 6'h0D, MULS = 6'h0E,
                     TTAG = 6'h0F, SHIFT = 6'h10, CLZ = 6'h20, PCNT = 6'h21;
    localparam [2:0] LSL = 3'd0, LSR = 3'd1, ASL = 3'd2, ASR = 3'd3,
                     ROL = 3'd4, ROR = 3'd5, ROCL = 3'd6, ROCR = 3'd7;
    localparam [5:0] T = 6'h20, S = 6'h21, R = 6'h22, L = 6'h23, PC = 6'h27;
    localparam [1:0] T2 = 2'd0, S2 = 2'd1, L2 = 2'd3;
    localparam [2:0] PUSH = 3'd1, POP = 3'd2, SET = 3'd3, ENTER = 3'd4, LEAVE = 3'd5;
    localparam [1:0] PSP = 2'd0, RSP = 2'd1, FP = 2'd2, LSP = 2'd3;
    localparam [2:0] WRITE = 3'd1, POPF = 3'd2, CLRE = 3'd3, SETE = 3'd4, TAKE = 3'd5, RTI = 3'd6;
    localparam [3:0] RALU = 0, RA = 1, RB = 2, RSV = 3, RTMP = 4, RFLAGS = 5, RRET = 6,
                     RLITX = 7, RSET = 8, RSEL = 9, RABS = 10, RMUL = 11, RLOOP = 12;
    localparam [1:0] X_ALU = 2'd0, X_HI = 2'd1, X_A = 2'd2, X_B = 2'd3;
    localparam [4:0] IMM = 5'b11_000, SR_FP = 5'b00_100, SR_HLIM = 5'b01_110, SR_ST = 5'b10_010;

    // ================================================================ the bytes
    wire [7:0] op = instr[7:0], b1 = instr[15:8], b2 = instr[23:16], b3 = instr[31:24];
    wire       opx0 = (b1[7:6] == 2'b00);
    wire [5:0] g1 = b1[5:0], g2 = b2[5:0], g3 = b3[5:0];

    // ================================================================ the registers
    `include "selectors.vh"

    // "d = x op y" for the instructions with two operands
    reg [5:0] d, x, y;
    always @*
        case (op[7:4])
            4'h9, 4'hA, 4'hB: begin d = g1; x = g1; y = g2; end
            4'hD, 4'hE, 4'hF: begin d = g1; x = g2; y = g3; end
            4'h8:       begin d = g1; x = g2; y = g2; end                   // 8C MOV2
            default:    begin d = b1[6] ? T : g1;                            // 4C, 50 .. 57
                              x = b1[6] ? T : g1; y = b1[6] ? g1 : T; end
        endcase
    wire      x_out = out(x), y_out = out(y);
    wire      two_ok = dst_ok(d) & src_ok(x) & src_ok(y) & !(x_out & y_out);
    wire      files  = file(d) & file(x) & file(y);
    reg [5:0] aop;                                         // ADD .. CMP by opcode bits 2..0
    always @*
        case (op[2:0])
            3'd0: aop = ADD;  3'd1: aop = ADC;  3'd2, 3'd7: aop = x_out ? RSB : SUB;
            3'd3: aop = x_out ? RSC : SBC;
            3'd4: aop = AND;  3'd5: aop = OR;   default: aop = XOR;
        endcase
    // the shifts 0x98 .. 0x9F, 0xD8 .. 0xDF
    reg [2:0] shr;
    always @*
        case (op[2:0])
            3'd0: shr = LSL;  3'd1: shr = LSR;  3'd2: shr = ASR;  3'd3: shr = ROL;
            3'd4: shr = ROR;  3'd5: shr = ASL;  3'd6: shr = ROCL; default: shr = ROCR;
        endcase
    // 0x20 .. 0x27
    reg [2:0] sh1;
    always @*
        case (op[2:0])
            3'd0: sh1 = ASL;  3'd1: sh1 = ASR;  3'd2: sh1 = LSL;  3'd3: sh1 = LSR;
            default: sh1 = op[2:0];                                         // ROL ROR ROLC RORC
        endcase
    // MIN, MAX, MINU, MAXU: the second one is taken if it is really smaller (larger)
    reg [3:0] mcond;
    always @*
        case (op[1:0])
            2'd0: mcond = 4'hC;  2'd1: mcond = 4'hB;  2'd2: mcond = 4'h8;  default: mcond = 4'h3;
        endcase

    // loads and stores
    wire mem_ok  = file(g1) & !(b2[7] & (op[0] | (b1[7:6] == 2'b11)));
    wire adr_ok  = file(g2) | (g2 == PC) | (g2 == 6'h26) | (g2 == 6'h2D) | (g2 == 6'h30) | (g2 == 6'h32);
    wire base_o  = out(g2), off_o = !b2[6] & out(g3);
    wire mem3_ok = mem_ok & src_ok(g2) & (b2[6] | file(g3) | off_o) & !(base_o & off_o)
                 & !(op[0] & file(g2) & !b2[6] & file(g3));                 // three registers

    // ================================================================ addresses
    // the line rule: an instruction ends at the latest with its line
    wire [2:0]  len  = {1'b0, op[7:6]} + 3'd1;
    wire [5:0]  low  = {1'b0, pc[4:0]} + {3'b000, len};
    wire [31:0] line = {pc[31:5] + {26'h0, low[5]}, 5'd0};
    wire [31:0] next = {line[31:5], low[4:0] & {5{!low[5]}}};
    wire        in_lines = (op == 8'hCA) | (op == 8'hCB);
    reg  [31:0] offset;
    always @*
        case (op)
            8'h42, 8'h43: offset = {{24{b1[7]}}, b1};                       // JSRS, JMPS
            8'h82, 8'h83: offset = {{16{b2[7]}}, b2, b1};                   // JSR, JMP
            8'hC2, 8'hC3: offset = {{8{b3[7]}}, b3, b2, b1};                // JSRL, JMPL
            8'h81:        offset = {{20{b2[7]}}, b2, b1[3:0]};              // CBR
            8'hC1:        offset = {{12{b3[7]}}, b3, b2, b1[3:0]};          // CBRL
            8'h88:        offset = {{24{b2[7]}}, b2};                       // NEXT2
            8'hC8:        offset = {{16{b3[7]}}, b3, b2};                   // NEXT3
            default:      offset = {{3{b3[7]}}, b3, b2, b1, 5'd0};          // JSRM, JMPM
        endcase
    // next + offset (JSRM, JMPM: the line + offset) with one long addition: next is the line
    // plus 0 .. 31, or the next line, and then its low bits are 0 and carry nothing
    wire [5:0]  start = in_lines ? 6'd0 : low;
    wire [5:0]  tlow  = {1'b0, start[4:0] & {5{!start[5]}}} + {1'b0, offset[4:0]};
    assign target = {pc[31:5] + offset[31:5] + {26'h0, start[5] | tlow[5]}, tlow[4:0]};

    // ================================================================ defined?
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
    assign undef = !def;

    // ================================================================ the instructions
    // No << by a variable in here: Gowin's synthesis stops at it with "error bus name set".
    // (What the tasks need comes in as arguments: always @* does not see what only a task
    // reads, so a simulation would miss its changes.)
    // constants: 33 bits, the top one is the sign of the upper half
    reg [32:0] ka, kb, ki;
    assign a_const = {{32{ka[32]}}, ka[31:0]};
    assign b_const = {{32{kb[32]}}, kb[31:0]};
    assign imm     = {{32{ki[32]}}, ki[31:0]};
    localparam [32:0] K0 = 33'd0, K1 = 33'd1, KM1 = {33{1'b1}};
    wire [32:0] n8  = {{25{b1[7]}}, b1};
    wire [32:0] n8b = {{25{b2[7]}}, b2};
    wire [32:0] n8c = {{25{b3[7]}}, b3};
    reg  [32:0] n8s;                                        // n8c * the size
    always @*
        case (b1[7:6])
            2'd0: n8s = n8c;               2'd1: n8s = {n8c[31:0], 1'b0};
            2'd2: n8s = {n8c[30:0], 2'b0}; default: n8s = {n8c[29:0], 3'b0};
        endcase
    wire [32:0] knext = {1'b0, next};

    reg [5:0] aluop;
    reg [3:0] res;
    wire [18:0] ctl;
    aluctl ac (.op(aluop), .ctl(ctl));
    reg walt;                                               // the bank of c_bank: an i-name

    task ra(input [5:0] g); begin a_use = 1; a_sel = g; end endtask
    task rb(input [5:0] g); begin b_use = 1; b_sel = g; end endtask
    // the ALU's b = a register outside the file
    task rs(input [5:0] g);
        reg [7:0] o;
        begin
            o = outside(g); c_bsel = 1; sr = o[4:0];
            sr_two = o[6]; sr_alt = o[5];
        end
    endtask
    task ibus(input [32:0] k); begin ki = k; sr = IMM; end endtask
    task pop(input [1:0] st);
        begin c_spsel = st; c_spop = POP; c_load = 1; c_chk[0] = 1; end
    endtask
    task push(input [1:0] st, input src);                   // src: 0 A, 1 B
        begin c_spsel = st; c_spop = PUSH; c_store = 1; c_data = src; c_chk[0] = 1; end
    endtask
    task wr(input [5:0] g, input [3:0] what); begin c_wen = 1; c_rd = g; res = what; end endtask
    task wr2(input [1:0] g, input [1:0] what); begin c_wen2 = 1; c_rd2 = g; c_res2 = what; end endtask
    task jump(input [3:0] cond, input tgt); begin c_jump = 1; c_cond = cond; c_tgt = tgt; end endtask
    task alu(input [5:0] o); begin aluop = o; c_mask = 4'hF; end endtask
    // the ALU's result into any register, or PC
    task put(input [5:0] g);
        reg [7:0] o;
        begin
            o = outside(g);
            if (file(g))      wr(g, RALU);
            else if (g == PC) jump(4'hE, 1'b1);
            else begin
                walt = o[5];
                case (o[4:3])
                    2'b00:   begin c_spop = SET; c_spsel = o[2] ? {1'b1, o[0]} : {1'b0, o[0]}; end
                    2'b01:   c_lim[o[2:0]] = 1;
                    default: if (o[2]) c_fst = 1;
                             else case (o[1:0])
                                 2'd0: c_tmph = 1;
                                 2'd1: c_tmpl = 1;
                                 default: c_sop = WRITE;
                             endcase
                endcase
            end
        end
    endtask
    // the operands of x op y; n: PC as an operand
    task take_a(input [5:0] g, input [32:0] n); if (file(g)) ra(g); else ka = n; endtask
    task operands(input [5:0] p, input [5:0] q);  // ka = kb = PC already
        if (out(q))      begin if (file(p)) ra(p); rs(q); end
        else if (out(p)) begin if (file(q)) ra(q); rs(p); end
        else             begin if (file(p)) ra(p); if (file(q)) rb(q); end
    endtask
    // T = S op T, pop S
    task binary(input [5:0] o);
        begin ra(S); rb(T); alu(o); pop(PSP); wr(S, RALU); wr2(T2, X_ALU); end
    endtask

    // floating point and whole divisions
    localparam [5:0] FSQRT = 6'd0, FADD = 6'd16, FCMP = 6'd20, FMIN = 6'd21, FMA = 6'd24;
    // into the FPU; the result into g, or, if S is popped in the same instruction, into T
    task fpu(input [5:0] o, input [5:0] g); begin c_fgo = 1; c_fop = o; c_rd = g; end endtask
    task fast(input [5:0] o); begin c_fs = 1; c_fop = o; end endtask
    task compare; begin fast(FCMP); c_mask = 4'hF; c_fsel = 2'd1; end endtask
    wire [3:0] fnum = {b1[7:6], b2[7:6]};                   // of 0xB6, 0xB7, 0xF6

    always @* begin
        c_fgo = 0; c_fs = 0; c_fload = 0; c_fst = 0; c_fop = 0;
        a_use = 0; a_sel = 0; b_use = 0; b_sel = 0; ka = K0; kb = K0; ki = K0; sr = IMM; sr_two = 0; sr_alt = 0;
        call = 0; aluop = ADD; res = RALU; walt = 0;
        c_bsel = 0; c_mask = 0; c_fsel = 0; c_sop = 0; c_wen = 0; c_rd = 0; c_wen2 = 0; c_rd2 = 0;
        c_res2 = 0; c_load = 0; c_store = 0; c_size = 2'd3; c_signed = 0; c_data = 0; c_adr = 0;
        c_cons = 0; c_chk = 0; c_scf = 0; c_spop = 0; c_spsel = 0; c_lim = 0; c_tmpl = 0; c_tmph = 0;
        c_step = 0; c_tmp = 0; c_jump = 0; c_cond = 4'hE; c_tgt = 0; c_loop = 0; c_vec = 0; c_hw = 0;
        c_rti = 0; c_wait = 0; c_mul = 0; c_smul = 0;
        c_frame = (op == 8'h46) ? {16'h0, b1, 3'd0} : (op == 8'h86) ? {8'h0, b2, b1, 3'd0}
                                                                    : {b3, b2, b1, 3'd0};
        case (op)
        // ------------------------------------------------------------ stacks
        8'h01: begin ra(R); jump(4'hE, 1'b0); pop(RSP); wr(R, RALU); end                  // RET
        8'h02: begin ra(S); rb(T); push(PSP, 1'b0); wr(S, RB); end                        // DUP
        8'h03: begin ra(S); pop(PSP); wr(S, RALU); wr2(T2, X_A); end                   // DROP
        8'h04: begin ra(S); rb(T); wr(T, RA); wr2(S2, X_B); end                        // SWAP
        8'h05: begin ra(S); rb(T); push(PSP, 1'b0); wr(T, RA); wr2(S2, X_B); end          // OVER
        8'h06: begin ra(S); push(PSP, 1'b0); end                                          // DIP
        8'h07: begin pop(PSP); wr(S, RALU); end                                        // NIP
        8'h08: begin ra(T); push(PSP, 1'b0); end                                          // TUCK
        8'h09: begin pop(PSP); wr(T, RALU); end                                        // DRIP
        8'h0A: begin ra(R); rb(T); push(RSP, 1'b0); wr(R, RB); end                        // PUSH
        8'h0B: begin ra(R); pop(RSP); wr(R, RALU); wr2(T2, X_A); end                   // POP
        8'h0C: begin ra(R); rb(S); push(RSP, 1'b0); wr(R, RB); end                        // PUSHS
        8'h0D: begin ra(R); pop(RSP); wr(R, RALU); wr2(S2, X_A); end                   // POPS
        8'h0E: if (step == 0) begin ra(T); c_tmp = 1; pop(PSP); wr(T, RALU); end       // ROT
               else begin ra(S); push(PSP, 1'b0); wr(S, RTMP); c_chk = 0; end
        8'h0F: if (step == 0) begin ra(S); c_tmp = 1; pop(PSP); wr(S, RALU); end       // DROT
               else begin ra(T); push(PSP, 1'b0); wr(T, RTMP); c_chk = 0; end
        8'h3A: begin ra(R); push(RSP, 1'b0); end                                          // RDUP
        8'h3B: begin pop(RSP); wr(R, RALU); end                                        // RDROP
        8'h30: begin ra(R); c_spsel = RSP; c_spop = LEAVE; c_load = 1; c_chk[0] = 1;   // LEAVE
                     wr(R, RALU); end                                                  // (FP = A + 0)
        8'h46, 8'h86, 8'hC6:                                                           // ENTER ..
               begin ra(R); c_spsel = RSP; c_spop = ENTER; c_store = 1; c_chk[0] = 1;
                     sr = SR_FP; wr(R, RSV); end
        8'h4D: if (b1[7:5] == 0) begin ibus({28'h0, b1[4:0]}); c_scf = 1; end          // SCF
        // ------------------------------------------------------------ arithmetic
        8'h10: binary(ADD);   8'h11: binary(ADC);   8'h12: binary(SUB);   8'h13: binary(SBC);
        8'h18: binary(AND);   8'h19: binary(OR);    8'h1A: binary(XOR);
        8'h32: binary(TADD);  8'h33: binary(TSUB);
        8'h14: begin ra(T); rb(S); alu(CSUB); wr(T, RALU); end                         // CSUB
        8'h15: begin ra(T); rb(S); alu(DIVS); c_mask = 4'b0001; c_step = 1; wr(T, RALU); end
        8'h1D: begin ra(T); rb(S); aluop = MULS; c_step = 1; wr(T, RALU); end          // MULS
        8'h16, 8'h17: begin ra(S); rb(T); c_mul = 1; c_smul = op[0];                   // MUL, SMUL
                     c_mask = 4'b0110; c_fsel = 2'd1; wr(T, RMUL); wr2(S2, X_HI); end
        8'h1B: begin ra(T); alu(INV); wr(T, RALU); end                                 // INV
        8'h1C: begin ra(T); alu(RSB); wr(T, RALU); end                                 // NEG: 0 - T
        8'h1E: begin ra(S); rb(T); alu(SUB); end                                       // CMP
        8'h20, 8'h21, 8'h22, 8'h23, 8'h24, 8'h25, 8'h26, 8'h27:                        // ASL .. RORC
               begin ra(T); kb = K1; alu({3'b010, sh1}); wr(T, RALU); end
        8'h58, 8'h59: begin ra(T); kb = {27'h0, b1[5:0]};                              // LSLI .. ROCRI
                     alu({3'b010, op[0], b1[7:6]}); wr(T, RALU); end
        8'h28, 8'h29, 8'h2A, 8'h2B:                                                    // INC .. DECW
               begin ra(T); kb = op[1] ? 33'd8 : K1; alu(op[0] ? SUB : ADD); wr(T, RALU); end
        8'h44: if (dst_ok(g1)) begin                                                   // INCR .. DECWR
                   if (out(g1)) begin rs(g1); ka = b1[6] ? 33'd8 : K1; alu(b1[7] ? RSB : ADD); end
                   else begin take_a(g1, knext); kb = b1[6] ? 33'd8 : K1; alu(b1[7] ? SUB : ADD); end
                   put(g1);
               end
        8'h8A: if (!b1[7] & dst_ok(g1) & (g1 != PC)) begin                             // ADDI2, CMPI2
                   if (out(g1)) begin rs(g1); ka = n8b; alu(b1[6] ? RSB : ADD); end
                   else begin ra(g1); kb = n8b; alu(b1[6] ? SUB : ADD); end
                   if (!b1[6]) put(g1);
               end
        8'h50, 8'h51, 8'h52, 8'h53, 8'h54, 8'h55, 8'h56, 8'h57:                        // ADDR .. CMPR
               if (!b1[7] & two_ok) begin ka = knext; kb = knext; operands(x, y); alu(aop); if (op[2:0] != 3'd7) put(d); end
        8'h90, 8'h91, 8'h92, 8'h93, 8'h94, 8'h95, 8'h96, 8'h97:                        // ADD2 .. CMP2
               if (opx0 & two_ok) begin ka = knext; kb = knext; operands(x, y); alu(aop); if (op[2:0] != 3'd7) put(d); end
        8'hD0, 8'hD1, 8'hD2, 8'hD3, 8'hD4, 8'hD5, 8'hD6:                               // ADD3 .. XOR3
               if (opx0 & two_ok) begin ka = knext; kb = knext; operands(x, y); alu(aop); put(d); end
        8'hD7: if (opx0 & two_ok & (d != PC)) begin                                    // CMP3
                   if (step == 0) begin
                       ka = knext; kb = knext; operands(x, y); alu(aop); if (file(d)) wr(d, RFLAGS);
                   end else begin                                                      // d = ST & 15
                       ka = 33'd15; c_bsel = 1; sr = SR_ST; aluop = AND; put(d);
                   end
               end
        8'h98, 8'h99, 8'h9A, 8'h9B, 8'h9C, 8'h9D, 8'h9E, 8'h9F,                        // LSL2 .. ROCR3
        8'hD8, 8'hD9, 8'hDA, 8'hDB, 8'hDC, 8'hDD, 8'hDE, 8'hDF:
               if (opx0 & files) begin ra(x); rb(y); alu({3'b010, shr}); wr(d, RALU); end
        8'hA0, 8'hA1, 8'hA2, 8'hA3, 8'hE0, 8'hE1, 8'hE2, 8'hE3:                        // MIN2 .. MAXU3
               if (opx0 & files) begin
                   if (step == 0) begin ra(x); rb(y); alu(SUB); end
                   else begin ra(y); rb(x); c_cond = mcond; wr(d, RSEL); end
               end
        8'h89: if ((b1[7:6] != 2'b11) & file(g1) & file(g2)) begin                     // ABS, CLZ, PCNT
                   ra(g2);
                   if (b1[7:6] != 2'b00) begin
                       aluop = b1[7] ? PCNT : CLZ; c_mask = 4'b0110; wr(g1, RALU);
                   end else if (step == 0) alu(SUB);                                   // src - 0
                   else begin aluop = RSB; c_cond = 4'h4; wr(g1, RABS); end            // MI ? 0 - src : src
               end
        8'h87: begin ra(T); kb = {17'h0, b2, b1}; alu(TTAG); c_mask = 4'b0010; end     // TTAG
        // ------------------------------------------------------------ constants, moves
        8'h40: begin ka = n8;                         wr(T, RA); end                   // LIT8
        8'h80: begin ka = {{17{b2[7]}}, b2, b1};      wr(T, RA); end                   // LIT16
        8'hC0: begin ka = {{9{b3[7]}}, b3, b2, b1};   wr(T, RA); end                   // LIT24
        8'hC7: begin ra(T); ibus({9'h0, b3, b2, b1}); wr(T, RLITX); end                // LITX24
        8'h4C: if (!b1[7] & dst_ok(d) & src_ok(y)) begin                               // MOVR
                   if (y_out) rs(y); else take_a(y, knext);
                   if ((d == PC) & !y_out) jump(4'hE, 1'b0); else put(d);              // PC = A at once
               end
        8'h8C: if (!b1[6] & dst_ok(g1) & (b1[7] | src_ok(g2))) begin                   // MOV2, MOVI2
                   if (b1[7]) ka = n8b; else if (y_out) rs(g2); else take_a(g2, knext);
                   if ((g1 == PC) & (b1[7] | !y_out)) jump(4'hE, 1'b0); else put(g1);
               end
        8'h4B: if (b1[3:1] == 0) begin                                                 // SET, SETB
                   ka = b1[0] ? K1 : KM1; rb(T); c_cond = b1[7:4]; wr(T, RSET);
               end
        8'h8B: if (opx0 & file(g1) & (b2[3:1] == 0)) begin                             // SET2, SETB2
                   ka = b2[0] ? K1 : KM1; rb(g1); c_cond = b2[7:4]; wr(g1, RSET);
               end
        // ------------------------------------------------------------ loads and stores
        8'h84, 8'h85: if (mem_ok & adr_ok & !b2[6]) begin                              // LDRB .. STR
                   c_adr = 2'd1; c_size = b1[7:6]; c_signed = b2[7]; c_bsel = 1;
                   if (base_o) rs(g2); else take_a(g2, knext);                                // + 0
                   if (op[0]) begin c_store = 1; rb(g1); c_data = 1; end
                   else       begin c_load = 1; wr(g1, RALU); end
               end
        8'hC4, 8'hC5: if (mem3_ok) begin                                               // LDRB3 .. STR3
                   c_adr = 2'd1; c_size = b1[7:6]; c_signed = b2[7];
                   if (base_o)     begin rs(g2); if (b2[6]) ka = n8s; else ra(g3); end
                   else if (off_o) begin rs(g3); take_a(g2, knext); end
                   else if (b2[6]) begin take_a(g2, knext); c_bsel = 1; ibus(n8s); end
                   else if (op[0]) begin ra(g3); c_bsel = 1; ibus(knext); end          // STR3 PC + register
                   else            begin take_a(g2, knext); rb(g3); end
                   if (op[0]) begin c_store = 1; rb(g1); c_data = 1; end
                   else       begin c_load = 1; wr(g1, RALU); end
               end
        // ------------------------------------------------------------ jumps
        8'h42, 8'h82, 8'hC2, 8'hCA:                                                    // JSRS JSR JSRL JSRM
               begin call = 1; ka = knext; rb(R); push(RSP, 1'b1); wr(R, RA); end
        8'h43, 8'h83, 8'hC3, 8'hCB: call = 1;                                          // JMPS JMP JMPL JMPM
        8'h4E, 8'h4F: begin ka = {1'b0, pc[31:5], op[0], b1[3:0]}; rb(T); jump(b1[7:4], 1'b0); end
        8'h81, 8'hC1: begin ka = {1'b0, target}; rb(T); jump(b1[7:4], 1'b0); end          // CBR, CBRL
        8'h1F: begin ra(R); kb = knext; jump(4'hE, 1'b0); wr(R, RB); end                  // EXEC
        8'h48: if (b1[7:5] == 0) begin                                                 // UNEXT
                   ka = KM1; rb(R); c_loop = 1; wr(R, RLOOP); pop(RSP);
                   ibus(pred ? knext : {1'b0, pc[31:5], b1[4:0]});
               end
        8'h88, 8'hC8: if (opx0 & file(g1)) begin                                       // NEXT2, NEXT3
                   ka = KM1; rb(g1); c_loop = 1; wr(g1, RLOOP); ibus({1'b0, target});
                   if (g1 == R) pop(RSP);
               end
        // ------------------------------------------------------------ interrupts, ST
        // R = the next instruction for a program's INTR; the instruction itself for EXC, and
        // for an INTR that fetch has put in front of it
        8'h49, 8'h4A: begin
                   ka = {22'h0, b1, 3'd0}; rb(R); push(RSP, 1'b1); c_chk = 0; c_vec = 1;
                   ibus((op[1] | inject) ? {1'b0, pc} : knext); wr(R, RRET);
                   c_hw = inject & !op[1]; if (inject & !op[1]) c_sop = TAKE;
               end
        8'h36: begin ra(R); jump(4'hE, 1'b0); pop(RSP); wr(R, RALU); c_rti = 1; c_sop = RTI; end
        8'h37: begin ka = knext; jump(4'hE, 1'b0); c_wait = 1; end                        // WAIT
        8'h38: begin ra(R); push(RSP, 1'b0); sr = SR_ST; wr(R, RSV); end                  // PUSHF
        8'h39: begin ra(R); pop(RSP); wr(R, RALU); c_sop = POPF; end                   // POPF (A + 0)
        8'h7F: if (b1[7:4] == 0) begin                                                 // CLRC .. SETE
                   ibus({32'h0, b1[0]});
                   if (!b1[3])            begin c_mask[b1[2:1]] = 1; c_fsel = 2'd2; end
                   else if (b1[2:1] == 0) c_sop = b1[0] ? SETE : CLRE;
               end
        // ------------------------------------------------------------ floating point, divisions
        8'h5A: begin
                   if (b1[4]) ra(S); else ra(T);
                   rb(T);
                   if (b1 < 8'd10) begin
                       if ((b1 == 8'd1) | (b1 == 8'd2)) begin fast(b1[5:0]); wr(T, RMUL); end   // FNEG, FABS
                       else fpu(b1[5:0], T);                                                    // FSQRT .. FNARROW
                   end
                   else if ((b1 >= 8'd16) & (b1 < 8'd20)) begin                                 // FADD .. FDIV
                       fpu(b1[5:0], T); pop(PSP); wr(S, RALU);
                   end
                   else if (b1 == 8'd20) compare;
                   else if ((b1 == 8'd21) | (b1 == 8'd22)) begin                                // FMIN, FMAX
                       fast(b1[5:0]); pop(PSP); wr(S, RALU); wr2(T2, X_HI);
                   end
               end
        8'h5B: begin                                                                   // UDIV .. DIVMODD
                   ra(S); rb(T);
                   if (b1 < 8'd6) begin fpu({2'b10, b1[3:0]}, T); pop(PSP); wr(S, RALU); end
                   else if ((b1 == 8'd8) | (b1 == 8'd10) | (b1 == 8'd12)) fpu({2'b10, b1[3:0]}, T);
               end
        8'hB0, 8'hB1, 8'hB2, 8'hB3, 8'hF0, 8'hF1, 8'hF2, 8'hF3:                        // FADD2 .. FDIV3
               if (opx0 & files) begin ra(x); rb(y); fpu({4'b0100, op[1:0]}, d); end
        8'hB4: if (opx0 & files) begin ra(x); rb(y); compare; end                      // FCMP2
        8'hB5, 8'hF5: if (!b1[7] & files) begin                                        // FMIN2 .. FMAX3
                   ra(x); rb(y); fast(b1[6] ? 6'd22 : FMIN); wr(d, RMUL);
               end
        8'hB6: if (files & (fnum < 4'd10)) begin                                       // FSQRT2 .. FNARROW2
                   ra(y);
                   if ((fnum == 4'd1) | (fnum == 4'd2)) begin fast({2'b00, fnum}); wr(d, RMUL); end
                   else fpu({2'b00, fnum}, d);
               end
        8'hB7, 8'hF6: if (files & (fnum < 4'd6)) begin ra(x); rb(y); fpu({2'b10, fnum}, d); end   // UDIV2 .. MODD3
        8'hF4: if (files & (b1[7:6] != 2'b11)) begin                                   // FMA3, FMS3, FNMA3
                   if (step == 0) begin ra(d); c_fload = 1; end
                   else begin ra(x); rb(y); fpu({4'b0110, b1[7:6]}, d); end
               end
        // ------------------------------------------------------------ Lisp
        8'h2C, 8'h2D: begin ra(T); kb = op[0] ? 33'd7 : KM1; c_adr = 2'd1; c_load = 1; // CAR, CDR
                     wr(T, RALU); end
        8'h2E, 8'h2F: begin ra(T); c_bsel = 1; ibus(op[0] ? 33'd7 : KM1); c_adr = 2'd1; // RPLACA, RPLACD
                     c_store = 1; rb(S); c_data = 1; end
        8'h31: begin                                                                   // CONS
                   ra(L);
                   case (step)
                   2'd0: begin sr = SR_HLIM; c_bsel = 1; aluop = RSB; c_adr = 2'd2;    // HLIM - L
                               c_cons = 1; c_chk = 3'b010; end
                   2'd1: begin c_bsel = 1; ibus(KM1); c_adr = 2'd1; c_store = 1; rb(S); c_data = 1; end
                   2'd2: begin c_bsel = 1; ibus(33'd7); c_adr = 2'd1; c_store = 1; rb(T); c_data = 1;
                               wr(T, RA); end
                   default: begin c_bsel = 1; ibus(33'd16); pop(PSP); c_chk = 0; wr(S, RALU);
                               wr2(L2, X_ALU); end
                   endcase
               end
        8'h34: if (step == 0) begin ra(T); push(LSP, 1'b0); c_chk = 3'b011; end           // LPUSH
               else begin ra(S); pop(PSP); c_chk = 0; wr(S, RALU); wr2(T2, X_A); end
        8'h35: if (step == 0) begin ra(S); rb(T); push(PSP, 1'b0); c_chk = 3'b101; wr(S, RB); end  // LPOP
               else begin pop(LSP); c_chk = 0; wr(T, RALU); end
        default: ;                                                                     // NOP, SKIP
        endcase
        c_pred = pred;
        c_adj  = (op == 8'h44) | (op == 8'h8A);
        c_bank = c_hw | (bank ^ walt);
        c_res  = 13'd0; c_res[res] = 1;
        c_alu  = ctl;
    end
endmodule
