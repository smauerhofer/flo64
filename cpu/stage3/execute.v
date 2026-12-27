// execute.v: stage 3 of the flo64 processor, execute: its parts connected.
//
//   forward.v    the two operands, from later stages if need be, and the waiting
//   sread.v      one of execute's registers, or a constant, as the ALU's b
//   alu.v, mul.v, cond.v
//   stackregs.v  PSP, RSP, FP, LSP       limits.v   the stack limits, HLIM, VEC
//   status.v     ST                      specials.v TMPL, TMPH, TMP
//   ../fpu/fpu.v the floating-point stages and the divider
//
// What an instruction does here is in its control word (../control.vh), c_*.
//
// ---------------------------------------------------------------- when it goes on
//   go = it is valid, waits for nothing, and stage 4 takes it. All of execute's registers are
//   written at that edge, and x_*, the registers in front of stage 4. It waits
//     - for a value being loaded (forward.v)
//     - a tick to read ST or TMPL (sread.v)
//     - MUL, SMUL: two ticks more, once its operands are there
//     - WAIT: until a device asks
//     - for a result of the FPU that it reads (forward.v), or whose register it writes (f_waits)
//     - a second division for the first
//     - FNEG, FABS, FCMP, FMIN, FMAX: a tick more, once the operands are there; whole divisions too, to see b = 0
//     - with an exception enabled in FST: until the FPU has tried the operation (trial)
//     - writing FST, reading it: until the FPU is empty
//     - a tick for a jump to a sum (a write to PC, as ADDR PC): the way through the adder
//       and on into fetch is too long for one
//
// ---------------------------------------------------------------- jumps
//   A jump throws away the instruction that comes from decode at this edge. The loops
//   (UNEXT, NEXT2, NEXT3): the counter is operand B; if it is not 0, B - 1 is written and
//   the target taken (skip = 1: no pop); at the end 0 is written, or R is popped.
//   An UNEXT that fetch has jumped for (c_pred) jumps here only at its end.
//
// ---------------------------------------------------------------- a fault
//   fault comes from stage 4 (../stage4/check.v) about the instruction in x_*. Then:
//   the one here is thrown away, the pointers and ST go back (undo), and fetch is sent to
//   the failing instruction with the exception. If it was an INTR or EXC whose push of R
//   fails: to entry 0 of the vector table, with E = 0 and no exception.
//
// ---------------------------------------------------------------- the FPU's exceptions
//   raise: a division by 0, or the trial has shown an exception that is enabled. The instruction does nothing,
//   and fetch is sent back to it with the exception. Without one the operation begins again, now for good.
//
// ---------------------------------------------------------------- a device's interrupt
//   Fetch has put INTR 64 + k in front of an instruction (c_hw). It is taken only if E = 1
//   and the controller still offers k; else (refuse) it does nothing, and fetch goes back to
//   the instruction. A = 8 * (64 + k), so k is A[8:3], and LEVEL = 64 - k.

`include "control.vh"

module execute (
    input  wire        clk,
    input  wire        reset,

    // ---- from decode
    input  wire        d_valid,
    input  wire [31:0] d_pc,
    input  wire        d_a_use,
    input  wire [5:0]  d_a_sel,
    input  wire [63:0] d_a_data,
    input  wire        d_b_use,
    input  wire [5:0]  d_b_sel,
    input  wire [63:0] d_b_data,
    input  wire [4:0]  d_sr,
    input  wire        d_sr_bank,
    input  wire [63:0] d_imm,
    input  wire [`CONTROL_BITS-1:0] d_control,
    output wire        advance,

    // ---- the interrupt controller
    input  wire        irq,            // k asks, with 64 - k > LEVEL
    input  wire [5:0]  irq_num,        // k
    input  wire        irq_live,       // and it still does

    // ---- stage 4
    input  wire        mem_stall,      // it cannot take x_*
    input  wire        mem_hit,        // the parts of mem_stall (memaccess.v, forward.v)
    input  wire        stall_hit,
    input  wire        stall_miss,
    input  wire        fault,
    input  wire [7:0]  fault_n,
    input  wire [63:0] eaddr,
    output reg         x_mem,          // x_valid, and a load or store
    output reg         x_valid,
    output reg         x_load,
    output reg         x_store,
    output reg         x_again,        // ROT, DROT: this cell is stored in the next step
    output reg         x_cons,
    output reg         x_two,
    output reg         x_stack,
    output reg  [2:0]  x_spop,         // what it does to which stack pointer (stackregs.v)
    output reg  [1:0]  x_spsel,
    output wire        x_bank,
    output reg         x_adj,
    output reg         x_vec,
    output reg         x_full,
    output wire [3:0]  x_limit,        // the stack limit that is passed: 8 .. 13
    output wire        x_past,         // one is
    output reg  [1:0]  x_size,
    output reg         x_signed,
    output reg  [63:0] x_addr,
    output wire [13:5] q_index,        // these bits of x_addr a tick earlier, for the D-cache (a push or pop does not need them)
    output reg  [21:0] x_slots /* synthesis syn_preserve = 1 */,   // eleven copies of x_addr[6:5], for the stack caches
    output reg  [31:0] x_addr2,
    output reg  [63:0] x_wdata,
    output reg  [4:0]  x_scf,          // SCF: the stack caches to flush
    output reg         x_wen,
    output reg  [5:0]  x_rd,
    output reg  [63:0] x_result,
    output reg         x2_wen,
    output reg  [1:0]  x2_sel,
    output reg  [63:0] x2_data,
    output wire [4:0]  perf,           // for the performance counters (../perf.v): an instruction is here; it waits; for a load; it is WAIT; INTR for a device
    output wire        e_wr_r,         // the instruction here writes R, or the FPU will (for a RET in fetch)

    // ---- the FPU's results, to the register file
    output wire        fp_en,
    output wire [5:0]  fp_sel,
    output wire [63:0] fp_data,

    // ---- stage 5
    input  wire [63:0] w_data,
    input  wire [63:0] w2_data,

    // ---- to decode and fetch
    output wire        jump,           // a redirect if advance = 1; one by fault comes whatever advance is
    output wire [31:0] redirect_pc,
    output wire        redirect_exc,
    output wire [7:0]  redirect_n,
    output wire [12:0] st,

    // ---- for the stack caches
    output wire [31:0] psp0, output wire [31:0] rsp0,
    output wire [31:0] psp1, output wire [31:0] rsp1,
    output wire [31:0] lsp
);
    // ================================================================ the control word
    // (in flip-flops: Gowin would make a ROM of the decoder and this, in a slow block RAM)
    reg  [`CONTROL_BITS-1:0] control /* synthesis syn_romstyle = "logic" */;
    `CONTROL_DECLARE(wire)
    assign `CONTROL = control;
    reg  [31:0] pc, x_pc;
    always @(posedge clk) if (advance) begin control <= d_control; pc <= d_pc; end

    // ================================================================ the operands
    wire        valid, waits, load_use, by_load, settle, tz;
    wire [63:0] a, b, sv, ys, y_cs, y_sh, y_few, tmpl_y, tmpl, tmph, tmp;
    wire [3:0]  fl;
    wire        skip    = c_loop & !tz;
    wire        load    = c_load & !skip;
    reg  [1:0]  mtick;
    wire        f_waits, raise;
    wire        hold    = f_waits | settle | (c_jump & c_tgt & (mtick == 2'd0)) | (c_mul & (mtick != 2'd2)) | (c_wait & !irq);
    wire        go      = valid & advance & !fault;
    wire        refuse  = c_hw & !(irq & irq_live & st[4] & (irq_num == a[8:3]));
    wire        act     = go & !refuse & !raise;
    wire        jumping;
    assign      perf    = {valid, load_use, by_load, c_wait, c_hw};

    // mul.v takes a and b in every tick, and gives their product two ticks later;
    // mtick counts the ticks since the operands are there
    always @(posedge clk)
        if (reset | advance | fault | waits | settle) mtick <= 2'd0;
        else if (mtick != 2'd2)              mtick <= mtick + 2'd1;

    // of the FPU: which registers wait for it, its status, whether it works; the result's register
    wire [35:0]  pend;
    wire [12:0]  fst;
    wire         f_busy;
    wire [5:0]   f_rd  = c_wen ? 6'h20 : c_rd;              // with a pop: that writes S
    forward fwd (
        .clk(clk), .reset(reset), .mem_stall(mem_stall), .mem_hit(mem_hit), .stall_hit(stall_hit), .stall_miss(stall_miss), .hold(hold), .flush(jumping), .kill(fault),
        .d_valid(d_valid), .d_a_use(d_a_use), .d_a_sel(d_a_sel), .d_a_data(d_a_data),
        .d_b_use(d_b_use), .d_b_sel(d_b_sel), .d_b_data(d_b_data),
        .e_wen(c_wen), .e_rd(c_rd), .e_load(load), .e2_wen(c_wen2), .e2_sel(c_rd2),
        .x_valid(x_valid), .x_wen(x_wen), .x_rd(x_rd), .x_result(x_result),
        .x2_wen(x2_wen), .x2_sel(x2_sel), .x2_data(x2_data), .w_data(w_data), .w2_data(w2_data),
        .e_fgo(c_fgo), .e_frd(f_rd), .e_fs(c_fop[5] & c_fop[3]), .pend(pend), .fp_en(fp_en), .fp_sel(fp_sel), .fp_data(fp_data),
        .e_valid(valid), .e_a(a), .e_b(b), .waits(waits), .load_use(load_use), .by_load(by_load), .advance(advance));

    wire [31:0] ptr, lim, hlim, vec;
    wire        ptr_late, lim_late;
    sread srd (
        .clk(clk), .take(advance), .live(valid), .sel(d_sr), .imm(d_imm), .ptr(ptr), .ptr_late(ptr_late),
        .lim(lim), .lim_late(lim_late), .tmph(tmph), .we_tmph(c_tmph), .tmpl(tmpl), .st(st),
        .eaddr(eaddr), .fst(fst), .f_busy(f_busy), .d(ys), .value(sv), .settle(settle));

    assign e_wr_r = pend[34] | (valid & ((c_wen & (c_rd == 6'h22)) | (c_wen2 & (c_rd2 == 2'd2)) | (c_fgo & (f_rd == 6'h22))));

    // ================================================================ calculating
    // operand b, and a copy for the comparison, as it goes to so many places
    wire [63:0] b_op /* synthesis syn_keep = 1 */ = c_bsel ? sv : b;
    wire [63:0] b_cp /* synthesis syn_keep = 1 */ = c_bsel ? sv : b;
    alu alu (.ctl(c_alu), .a(a), .b(b_op), .b_cp(b_cp), .cin(st[0]), .tmpl(tmpl),
             .y(), .ys(ys), .y_cs(y_cs), .y_sh(y_sh), .y_few(y_few), .tmpl_y(tmpl_y), .flags(fl));

    wire [127:0] product;
    wire         mz, mn;
    mul mul (.clk(clk), .a(a), .b(b), .sgn(c_smul), .p(product), .z(mz), .n(mn));

    // ---- the FPU
    wire [63:0]  fast;
    wire [3:0]   fast_flags;
    wire         div_busy, t_done;
    wire [4:0]   t_flags;
    wire         whole = c_fgo & c_fop[5];
    wire         divs  = c_fgo & (c_fop[5] | (c_fop == 6'd0) | (c_fop == 6'd19));
    wire         trial = ((c_fgo & !c_fop[5]) | c_fs) & (fst[12:8] != 5'd0);
    reg          t_run, t_have, b_zero;
    reg  [4:0]   t_fl;
    function     waiting(input [35:0] p, input [5:0] sel); waiting = sel[5] ? p[{4'b1000, sel[1:0]}] : p[{1'b0, sel[4:0]}]; endfunction
    wire         taken = ((c_wen | c_fgo) & waiting(pend, c_rd)) | (c_wen2 & pend[{4'b1000, c_rd2}])
                       | (c_fgo & ((c_wen & pend[32]) | (c_fop[5] & c_fop[3] & pend[33])));
    assign f_waits = taken | (c_fst & f_busy) | (divs & div_busy) | ((c_fs | whole) & (mtick == 2'd0)) | (trial & !t_have);
    wire         try_  = valid & trial & !t_run & !waits & !mem_stall & !fault & !(divs & div_busy);
    wire [4:0]   seen  = t_fl & fst[12:8] & {5{t_have}};
    assign raise = (seen != 5'd0) | (whole & b_zero);
    wire [7:0]   raise_n = !t_have ? 8'd6 : seen[4] ? 8'd20 : seen[3] ? 8'd19 : seen[2] ? 8'd18 : seen[1] ? 8'd17 : 8'd16;
    always @(posedge clk) begin
        b_zero <= tz;
        if (reset | advance | fault) begin t_run <= 1'b0; t_have <= 1'b0; end
        else begin
            if (try_) t_run <= 1'b1;
            if (t_run & t_done) t_have <= 1'b1;
        end
        if (t_done) t_fl <= t_flags;
    end
    fpu fpu (
        .clk(clk), .reset(reset), .a(a), .b(b), .op(c_fop), .load_c(act & c_fload), .go(act & c_fgo), .try_(try_), .rd(f_rd),
        .kill(fault), .fast_go(act & c_fs), .div_busy(div_busy), .busy(f_busy), .pend(pend), .t_done(t_done), .t_flags(t_flags),
        .w_en(fp_en), .w_sel(fp_sel), .w_data(fp_data), .fast(fast), .fast_flags(fast_flags),
        .fst_we(act & c_fst), .fst_d(ys[12:0]), .fst(fst));
    // MUL's product, or the FPU's fast result
    wire [63:0]  late_low  = c_fs ? fast : product[63:0];
    wire [63:0]  late_high = c_fs ? fast : product[127:64];

    reg    [31:0] sum_q;                               // the target of a jump to a sum
    always @(posedge clk) sum_q <= ys[31:0];

    assign tz = (b == 64'h0);
    wire   take;
    cond cnd (.cond(c_cond), .f(st[3:0]), .tz(tz), .take(take));

    // The sum, CSUB's choice and the shifter are the late ones. Each has a LUT of its own with its enable, and only one OR
    // behind it; without syn_keep Gowin puts them all into one selection, 4 to 6 LUTs deep.
    wire         e_sum = (c_res[0] & ((c_alu[9] & !c_alu[3]) | c_alu[13])) | (c_res[10] & take) | (c_res[12] & !tz);
    wire         e_cs  = c_res[0] & c_alu[9] & c_alu[3];
    wire         e_sh  = c_res[0] & c_alu[14];
    wire [63:0]  r_sum  /* synthesis syn_keep = 1 */ = {64{e_sum}} & ys;
    wire [63:0]  r_cs   /* synthesis syn_keep = 1 */ = {64{e_cs}}  & y_cs;
    wire [63:0]  r_sh   /* synthesis syn_keep = 1 */ = {64{e_sh}}  & y_sh;
    wire [63:0]  r_rest /* synthesis syn_keep = 1 */ =
          ({64{c_res[0]}}  & y_few)
        | ({64{c_res[1] | (c_res[8] & take) | (c_res[9] & take) | (c_res[10] & !take)}} & a)
        | ({64{c_res[2] | (c_res[9] & !take)}} & b)
        | ({64{c_res[3]}}  & sv)
        | ({64{c_res[4]}}  & tmp)
        | ({64{c_res[5]}}  & {60'h0, fl})
        | ({64{c_res[6]}}  & {19'h0, st, sv[31:0]})
        | ({64{c_res[7]}}  & {a[39:0], sv[23:0]})
        | ({64{c_res[11]}} & late_low);
    wire [63:0] result = r_sum | r_cs | r_sh | r_rest;
    wire [63:0] result2 = (c_res2 == 2'd0) ? ys : (c_res2 == 2'd1) ? late_high : (c_res2 == 2'd2) ? a : b;

    // ================================================================ execute's registers
    wire [31:0] sp_addr, fp, was_psp, was_rsp, was_fp, was_lsp, now_psp, now_rsp;
    wire [32:0] frame;
    wire        was_bank;
    stackregs ptrs (
        .clk(clk), .en(act), .skip(skip), .undo(fault), .op(c_spop), .sel(c_spsel), .bank(c_bank),
        .size({5'h0, c_frame}), .d(ys[31:0]), .addr(sp_addr),
        .live(valid & !skip), .rsel(d_sr[2:0]), .early(ptr), .late(ptr_late),
        .psp0(psp0), .rsp0(rsp0), .psp1(psp1), .rsp1(rsp1), .fp(fp), .lsp(lsp),
        .was_psp(was_psp), .was_rsp(was_rsp), .was_fp(was_fp), .was_lsp(was_lsp),
        .was_bank(was_bank), .psp_(now_psp), .rsp_(now_rsp), .frame(frame));

    assign     x_bank = was_bank;
    limits lims (
        .clk(clk), .reset(reset), .en(act), .we(c_lim), .wbank(c_bank), .d(ys[31:0]),
        .rsel(d_sr[2:0]), .rbank(d_sr_bank), .early(lim), .late(lim_late), .hlim(hlim), .vec(vec),
        .take(!mem_stall), .skip(skip), .chk(c_chk), .op(c_spop), .sel(c_spsel), .bank(c_bank), .psp(now_psp), .rsp(now_rsp),
        .fp(fp), .lsp(lsp), .frame(frame), .exc(x_limit), .past(x_past));

    wire [3:0] new_flags = c_fsel[1] ? {4{sv[0]}} : c_fsel[0] ? (c_fs ? fast_flags : {1'b0, mn, mz, 1'b0}) : fl;
    status stat (
        .clk(clk), .reset(reset), .en(act), .op(c_sop), .mask(c_mask), .alu_flags(new_flags),
        .d(c_rti ? a[44:32] : ys[12:0]), .level({a[8:3] == 6'd0, 6'd0 - a[8:3]}),
        .undo(fault), .clre(x_vec), .st(st));

    specials spec (
        .clk(clk), .en(act), .we_tmpl(c_tmpl), .step(c_step), .we_tmph(c_tmph), .we_tmp(c_tmp),
        .d(ys), .tmpl_y(tmpl_y), .tmp_d(a), .tmpl(tmpl), .tmph(tmph), .tmp(tmp));

    // ================================================================ jumps
    wire loop_jump = c_loop & (c_pred ? tz : !tz);
    assign jump    = valid & !fault & ((c_jump & take & (c_wait | !c_pred)) | loop_jump | c_vec | raise);
    assign jumping = advance & jump;
    assign redirect_pc  = fault  ? (x_vec ? vec : x_pc) :
                          raise  ? pc :
                          c_vec  ? (refuse ? sv[31:0] : {vec[31:11], a[10:3], 3'd0}) :
                          c_loop ? sv[31:0] : c_tgt ? sum_q : a[31:0];
    assign redirect_exc = fault ? !x_vec : raise;
    assign redirect_n   = fault ? fault_n : raise_n;

    // ================================================================ to stage 4
    // a load's address is a + b, + sv, or a alone (c_adr = 2): an adder of its own, short and near the D-cache
    wire [13:0] q_add /* synthesis syn_keep = 1 */ = (c_bsel ? sv[13:0] : b[13:0]) & {14{c_adr[0]}};
    wire [13:0] q_sum = a[13:0] + q_add;
    assign      q_index = q_sum[13:5];
    // the second address of LPUSH, LPOP, CONS: the cell a later step pops
    wire [31:0] later = c_chk[2] ? lsp : c_bank ? psp1 : psp0;
    always @(posedge clk) begin
        if (reset | fault)   begin x_valid <= 1'b0; x_mem <= 1'b0; end    // (mem_stall may be 1 in the tick of a fault)
        else if (!mem_stall) begin x_valid <= act;  x_mem <= act & (load | c_store); end
        if (!mem_stall) begin
            x_pc     <= pc;
            x_load   <= load;
            x_store  <= c_store;
            x_again  <= c_tmp;
            x_cons   <= c_cons;
            x_two    <= c_chk[1] | c_chk[2];
            x_stack  <= (c_adr == 2'd0);
            x_vec    <= c_vec;
            x_full   <= !fl[0];                        // CONS: HLIM - L borrows
            x_size   <= c_size;
            x_signed <= c_signed;
            x_addr   <= (c_adr == 2'd0) ? {32'h0, sp_addr} : (c_adr == 2'd1) ? ys : a;
            x_slots  <= {11{(c_adr == 2'd0) ? sp_addr[6:5] : (c_adr == 2'd1) ? ys[6:5] : a[6:5]}};
            x_addr2  <= later + 32'd8;
            x_wdata  <= c_data ? b : a;
            x_scf    <= sv[4:0] & {5{c_scf}};
            x_wen    <= c_wen;
            x_rd     <= c_rd;
            x_result <= result;
            x2_wen   <= c_wen2;
            x2_sel   <= c_rd2;
            x2_data  <= result2;
            x_spop   <= c_spop;
            x_spsel  <= c_spsel;
            x_adj    <= c_adj;
        end
    end
endmodule
