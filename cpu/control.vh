// control.vh: the control word that goes with an instruction from decode (stage2) into
// execute (stage3). One list for both sides: decoder.v packs it with `CONTROL, execute.v
// takes it apart with `CONTROL, so the fields always fit.
//
//   ALU
//   c_alu    the ALU's control wires (stage3/alu.v, aluctl)
//   c_bsel   the ALU's b: 1 = the value from sread.v (a register of execute, or the
//            constant d_imm), 0 = operand B. a is always operand A.
//   c_mask   the flags it sets {V, N, Z, C}
//   c_fsel   they come from: 0 the ALU, 1 the multiplier, 2 all four = bit 0 of sread's value
//   c_sop    the operation of status.v
//
//   the results
//   c_wen, c_rd             the main write: rd = the result, or what is loaded
//   c_res    one-hot: 0 the ALU, 1 A, 2 B, 3 sread's value, 4 TMP, 5 the flags (CMP3),
//            6 {ST, sread's value[31:0]}, a return address (INTR, EXC),
//            7 {A[39:0], sread's value[23:0]} (LITX24)
//            8 A if the condition holds, else 0 (SET)
//            9 A if it holds, else B (MIN ..)      10 the ALU if it holds, else A (ABS)
//            11 the product's low half, or the fast result of the FPU (c_fs)
//            12 the ALU, but 0 at the end of a loop (UNEXT, NEXT2, NEXT3)
//   c_wen2, c_rd2           the second write: T, S, R or L = c_res2:
//            0 the ALU's sum or logic, 1 the product's high half or the FPU's fast result, 2 A, 3 B
//
//   memory
//   c_load, c_store, c_size, c_signed;  c_data: the store's data, 0 A, 1 B
//   c_adr    the address: 0 stackregs.v (a push or pop), 1 the ALU's sum, 2 A (CONS's check)
//   c_cons   CONS's step 0: check A as L, against HLIM too
//   c_chk    the stack checks (limits.v)
//   c_scf    SCF: sread's value[4:0] = the stack caches to flush
//
//   execute's registers: written with the ALU's sum
//   c_spop, c_spsel, c_bank  the operation of stackregs.v; c_bank also for the limits
//   c_adj    SET only moves the pointer (ADDI2, INCR .. DECWR): it is still the same stack
//   c_frame  ENTER's 8n
//   c_lim    write PSPL PSPH RSPL RSPH LSPL LSPH HLIM VEC
//   c_tmpl, c_tmph  write it;  c_step: DIVS, MULS step TMPL;  c_tmp: TMP = A
//
//   jumps
//   c_jump, c_cond   jump if the condition holds (TZ: operand B = 0), to c_tgt: 0 A, 1 the sum
//   c_loop   UNEXT, NEXT2, NEXT3: operand B is the counter; sread's value the target
//   c_pred   fetch has taken this RET (no jump) or this UNEXT (then sread's value is the
//            next instruction, for its end)
//   c_vec    INTR, EXC: a jump to VEC + A (A = 8n)
//   c_hw     an INTR that fetch put in for a device
//   c_rti    RTI: ST = A[44:32]
//   c_wait   WAIT
//   c_mul    MUL, SMUL (c_smul)
//
//   floating point and whole divisions (fpu/fpu.v): c_fop the operation
//   c_fgo    it goes into the FPU; its result into c_rd, or T if c_rd is written already (a pop: S)
//   c_fs     a fast one, done in execute: FNEG, FABS, FCMP, FMIN, FMAX
//   c_fload  FMA3's first step: A is c        c_fst    FST = the ALU's sum

`define CONTROL_DECLARE(kind) \
    kind [18:0] c_alu;   kind c_bsel;         kind [3:0] c_mask;   kind [1:0] c_fsel; \
    kind [2:0]  c_sop;   kind c_wen;          kind [5:0] c_rd;     kind [12:0] c_res; \
    kind c_wen2;         kind [1:0] c_rd2;    kind [1:0] c_res2; \
    kind c_load;         kind c_store;        kind [1:0] c_size;   kind c_signed; \
    kind c_data;         kind [1:0] c_adr;    kind c_cons;         kind [2:0] c_chk; \
    kind c_scf;          kind [2:0] c_spop;   kind [1:0] c_spsel;  kind c_bank; kind c_adj; \
    kind [26:0] c_frame; kind [7:0] c_lim;    kind c_tmpl;         kind c_tmph; \
    kind c_step;         kind c_tmp;          kind c_jump;         kind [3:0] c_cond; \
    kind c_tgt;          kind c_loop;         kind c_pred;         kind c_vec; \
    kind c_hw;           kind c_rti;          kind c_wait;         kind c_mul; \
    kind c_smul;         kind c_fgo;          kind c_fs;           kind c_fload; \
    kind c_fst;          kind [5:0] c_fop;

`define CONTROL { \
    c_alu, c_bsel, c_mask, c_fsel, c_sop, c_wen, c_rd, c_res, c_wen2, c_rd2, c_res2, \
    c_load, c_store, c_size, c_signed, c_data, c_adr, c_cons, c_chk, c_scf, c_spop, \
    c_spsel, c_bank, c_adj, c_frame, c_lim, c_tmpl, c_tmph, c_step, c_tmp, c_jump, c_cond, c_tgt, \
    c_loop, c_pred, c_vec, c_hw, c_rti, c_wait, c_mul, c_smul, c_fgo, c_fs, \
    c_fload, c_fst, c_fop }

`define CONTROL_BITS 137
