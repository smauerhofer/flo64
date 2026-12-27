// decode.v: stage 2 of the flo64 processor, decode. After flo32's decode.v.
//
//   It takes the instruction from fetch (f_*) and gives execute the two operands, the
//   control word, and what sread.v shall read. The parts: decoder.v, sequencer.v (the
//   steps of long instructions), regfile.v.
//
// ---------------------------------------------------------------- a tick early
// Which registers and which kinds of constants an instruction takes is in flip-flops when it is in
// decode (d_a_sel .., ka ..). predecode.v works it out a tick early, in fetch's tick (f_next_p);
// for a next step of the same instruction the few lines below do it. The late signals
// (f_load, advance) only pick one. Undefined, a call, the last step: from predecode.v too (f_p).
//   decoder.v makes the control word; what it says of registers and constants is only
//   a check in the simulation.
//
// ---------------------------------------------------------------- redirects
// To fetch, the oldest instruction first:
//   from execute (or, through it, from stage 4);
//   a call or jump whose target is known here (JSRx, JMPx), as execute takes it;
//   an undefined opcode: it goes on as a NOP, and fetch puts EXC 1 at its place.

`include "control.vh"

module decode (
    input  wire        clk,
    input  wire        reset,

    // ---- from fetch
    input  wire        f_valid,
    input  wire [31:0] f_pc,
    input  wire [31:5] f_after,        // f_pc[31:5] + 1
    input  wire [31:0] f_instr,        // bytes past the end of the line are 0
    input  wire        f_inject,       // an INTR or EXC that fetch has put in
    input  wire        f_pred,         // fetch has taken the jump of this UNEXT or RET
    input  wire [38:0] f_p,            // what predecode.v says of f_instr
    input  wire [38:0] f_next_p,       // what f_p will be after the edge, if f_load
    input  wire        f_load,         // f_* takes a new instruction at the edge; without
                                       // regard to redirect, which throws it away again
    output wire        stall,          // fetch keeps f_*

    // ---- from execute
    input  wire        advance,        // it takes this instruction at the edge
    input  wire        bank,           // I of ST
    input  wire        ex_fault,        // a redirect from execute, whatever advance is
    input  wire        ex_jump,         // one if advance = 1
    input  wire [31:0] ex_redirect_pc,
    input  wire        ex_redirect_exc,
    input  wire [7:0]  ex_redirect_n,

    // ---- to fetch
    output wire        redirect,
    output wire        jump,            // redirect if advance = 1 (fetch.v)
    output wire        last,            // the last step
    output wire [31:0] redirect_pc,
    output wire        redirect_exc,   // put EXC redirect_n at redirect_pc
    output wire [7:0]  redirect_n,

    // ---- from writeback
    input  wire        w_en,
    input  wire [5:0]  w_sel,
    input  wire [63:0] w_data,
    input  wire        w2_en,
    input  wire [1:0]  w2_sel,
    input  wire [63:0] w2_data,
    input  wire        fp_en,          // the FPU's result
    input  wire [5:0]  fp_sel,
    input  wire [63:0] fp_data,

    // ---- to execute
    output wire        d_valid,
    output wire [31:0] d_pc,
    output reg         d_a_use,
    output reg  [5:0]  d_a_sel,
    output wire [63:0] d_a_data,
    output reg         d_b_use,
    output reg  [5:0]  d_b_sel,
    output wire [63:0] d_b_data,
    output wire [4:0]  d_sr,            // which register or constant sread.v reads
    output wire        d_sr_bank,
    output wire [63:0] d_imm,
    output wire [`CONTROL_BITS-1:0] d_control,

    // ---- to look at
    output wire [63:0] t,
    output wire [63:0] s,
    output wire [63:0] r,
    output wire [63:0] l
);
    wire [1:0] step;
    sequencer seq (.clk(clk), .reset(reset), .redirect(redirect), .f_valid(f_valid),
                   .last(f_p[23:22]), .hold(!advance), .step(step), .stall(stall));

    assign d_valid = f_valid;
    assign d_pc    = f_pc;

    // ================================================================ this instruction
    wire [63:0] a_const, b_const, a_reg, b_reg, now_a, now_b, now_imm;
    wire [31:0] target, now_target;
    wire        call = f_p[24], undef = f_p[21];
    wire        now_call, now_undef;
    wire        a_use, b_use;
    wire [5:0]  a_sel, b_sel;
    wire [6:0]  sr;
    decoder now (
        .pc(f_pc), .instr(f_instr), .step(step), .inject(f_inject), .pred(f_pred), .bank(bank),
        .a_use(a_use), .a_sel(a_sel), .a_const(now_a), .b_use(b_use), .b_sel(b_sel), .b_const(now_b),
        .sr(sr[4:0]), .sr_two(sr[5]), .sr_alt(sr[6]), .imm(now_imm), .call(now_call), .target(now_target), .undef(now_undef),
        .control(d_control));
    reg  [3:0]  ka, kb, ki;
    constants con (.pc(f_pc), .after(f_after), .instr(f_instr), .inject(f_inject), .pred(f_pred), .ka(ka), .kb(kb), .ki(ki),
        .a_const(a_const), .b_const(b_const), .imm(d_imm), .target(target));

    // ================================================================ the next one's registers and constants
    // step 1 of ROT DROT LPUSH: S T S; of MIN, MAX: the two, exchanged; of ABS: the same; LPOP: none;
    // CMP3: ST & 15. FMA3: its last two registers. CONS: L, and S T - with the constants -1 7 16
    localparam [5:0] T = 6'h20, S = 6'h21, L = 6'h23;
    wire [7:0] op    = f_instr[7:0];
    wire       cons  = (op[7:6] == 2'd0) & (op[2:0] == 3'd1);              // 31
    wire       minmax = op[7] & op[5] & !op[4];                                     // A0 .. A3, E0 .. E3
    wire       cmp3  = op[7] & op[4] & !op[5], fma = op[5] & op[4] & op[7];                                      // D7
    wire       first = (step == 2'd0);
    wire       sa_use = !(cmp3 | (!op[7] & (op[2:0] == 3'd5)));            // not LPOP (35)
    wire [5:0] sa_sel = fma ? f_instr[21:16] : minmax ? d_b_sel : op[7] ? d_a_sel : cons ? L : (op[2:0] == 3'd7) ? T : S;
    wire       sb_use = minmax | fma | (cons & !step[1]);
    wire [5:0] sb_sel = fma ? f_instr[29:24] : minmax ? d_a_sel : first ? S : T;
    wire [6:0] s_sr   = cmp3 ? 7'b00_10_010 : 7'b00_11_000;

    wire       go_on = f_valid & advance;
    reg  [6:0] sr_q;
    always @(posedge clk)
        if (f_load) begin
            {sr_q, d_b_use, d_b_sel, d_a_use, d_a_sel} <= f_next_p[20:0];
            {ki, kb, ka} <= f_next_p[38:27];
        end else if (go_on) begin
            {sr_q, d_b_use, d_b_sel, d_a_use, d_a_sel} <= {s_sr, sb_use, sb_sel, sa_use, sa_sel};
            ka <= cmp3 ? 4'd3 : 4'd0; kb <= 4'd0; ki <= !cons ? 4'd0 : first ? 4'd9 : step[0] ? 4'd10 : 4'd11;
        end
    // the bank goes in now, as only now I of ST is sure
    wire   other     = bank ^ sr_q[6];
    assign d_sr      = {sr_q[4:2], (sr_q[5] & (sr_q[4:3] == 2'b00)) ? other : sr_q[1], sr_q[0]};
    assign d_sr_bank = other;

`ifdef FLO64_SIM
    // the same as decoder.v says? If the instruction does nothing (a wrong one), it need not be
    `CONTROL_DECLARE(wire)
    assign `CONTROL = d_control;
    wire does = (|{c_mask, c_sop, c_wen, c_wen2, c_load, c_store, c_spop, c_lim, c_tmpl, c_tmph, c_step, c_tmp,
                   c_jump, c_loop, c_vec, c_wait, c_mul, c_fgo, c_fs, c_fload, c_fst}) | c_scf;
    always @(posedge clk)
        if (!reset & f_valid & (({call, undef} !== {now_call, now_undef}) | (call & (target !== now_target)) |
              (does & (({d_a_use, d_b_use} !== {a_use, b_use}) | (sr_q !== sr) |
                (a_use ? (d_a_sel !== a_sel) : (a_const !== now_a)) |
                (b_use ? (d_b_sel !== b_sel) : (!c_bsel & (b_const !== now_b))) |
                ((sr[4:0] == 5'b11_000) & (d_imm !== now_imm))))))
            $display("decode: predecode.v or constants.v is wrong, instruction %h step %0d", f_instr, step);
`endif

    regfile regs (
        .clk(clk), .reset(reset),
        .a_sel(d_a_sel), .a_data(a_reg),
        .b_sel(d_b_sel), .b_data(b_reg),
        .w_en(w_en), .w_sel(w_sel), .w_data(w_data), .w2_en(w2_en), .w2_sel(w2_sel), .w2_data(w2_data),
        .fp_en(fp_en), .fp_sel(fp_sel), .fp_data(fp_data), .t(t), .s(s), .r(r), .l(l));
    assign d_a_data = d_a_use ? a_reg : a_const;
    assign d_b_data = d_b_use ? b_reg : b_const;

    // ================================================================ redirects
    // (which one it is need not wait for advance: without redirect nobody looks)
    wire ex_redirect    = ex_fault | ex_jump;
    assign jump         = ex_jump | (f_valid & (call | undef));
    assign redirect     = ex_fault | (advance & jump);
    assign last         = (step == f_p[23:22]);
    assign redirect_pc  = ex_redirect ? ex_redirect_pc : call ? target : f_pc;
    assign redirect_exc = ex_redirect ? ex_redirect_exc : undef;
    assign redirect_n   = ex_redirect ? ex_redirect_n : 8'd1;
endmodule
