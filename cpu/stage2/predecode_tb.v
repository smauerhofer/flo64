// predecode_tb.v: predecode.v against decoder.v's step 0: every opcode with COUNT random operands.
// And of all steps: none writes a stack limit and is checked against one (../stage3/limits.v).
//   vvp pre.vvp +part=<0..7, 32 opcodes each> +count=<n>      (make runs eight parts side by side)
`timescale 1ns/1ps
`include "control.vh"
module predecode_tb;
    reg  [31:0] i, pc;
    reg         pred, inject;
    reg  [1:0]  st;
    wire [38:0] p;
    wire        au, bu, call, undef, two, alt;
    wire [5:0]  as, bs;
    wire [4:0]  sr;
    wire [63:0] ca, cb, ci, na, nb, ni;
    wire [31:0] target, ntarget;
    wire [`CONTROL_BITS-1:0] control;
    predecode pre (.instr(i), .p(p));
    constants con (.pc(pc), .after(pc[31:5] + 27'd1), .instr(i), .inject(inject), .pred(pred), .ka(p[30:27]), .kb(p[34:31]), .ki(p[38:35]),
        .a_const(ca), .b_const(cb), .imm(ci), .target(target));
    decoder dec (.pc(pc), .instr(i), .step(st), .inject(inject), .pred(pred), .bank(1'b0), .a_use(au), .a_sel(as), .a_const(na),
        .b_use(bu), .b_sel(bs), .b_const(nb), .sr(sr), .sr_two(two), .sr_alt(alt), .imm(ni), .call(call), .target(ntarget),
        .undef(undef), .control(control));
    `CONTROL_DECLARE(wire)
    assign `CONTROL = control;
    wire   wr_r = (c_wen & (c_rd == 6'h22)) | (c_wen2 & (c_rd2 == 2'd2)) | (c_fgo & (c_rd == 6'h22));
    wire   does = (|{c_mask, c_sop, c_wen, c_wen2, c_load, c_store, c_spop, c_lim, c_tmpl, c_tmph, c_step, c_tmp,
                     c_jump, c_loop, c_vec, c_wait, c_mul, c_fgo, c_fs, c_fload, c_fst}) | c_scf;
    integer k, op, n, part, from, to, count, wrong = 0, seed = 1, spare = 0, some = 0;
    initial begin
        if (!$value$plusargs("part=%d", part)) part = 0;
        from = 32 * part; to = from + 31;
        if (!$value$plusargs("count=%d", count)) count = 3000;
        seed = from + 1;
        for (op = from; op <= to; op = op + 1)
            for (n = 0; n < count; n = n + 1) begin
                i = {$random(seed)}; i[7:0] = op;
                if (n[0]) begin i[15:14] = 0; if (n[1]) i[13:8]  = 6'h20 + i[10:8]; end
                pc = {$random(seed)}; pred = $random(seed); inject = $random(seed);
                st = 0; #1; some = some + (does | call);
                if (({p[21], p[24]} !== {undef, call}) | (call & (target !== ntarget)) | (wr_r & !p[25]) |
                    (c_store & (c_adr != 2'd0) & !p[26]) |
                    (does & (({p[6], p[13]} !== {au, bu}) | (p[20:14] !== {alt, two, sr}) |
                        (au ? (p[5:0] !== as) : (ca !== na)) | (bu ? (p[12:7] !== bs) : (!c_bsel & (cb !== nb))) |
                        ((sr == 5'b11_000) & (ci !== ni))))) begin
                    wrong = wrong + 1;
                    if (wrong < 20) $display("predecode: %h gives %b %h %b %h %b %h %h %h, not %b %h %b %h %b %h %h %h", i, p[6], p[5:0], p[13], p[12:7],
                        p[20:14], ca, cb, ci, au, as, bu, bs, {alt, two, sr}, na, nb, ni);
                end
                spare = spare + (p[25] & !wr_r);
                // limits.v: no step writes a stack limit and is checked
                for (k = 0; k < 4; k = k + 1) begin
                    st = k; #1;
                    if ((|c_lim) & (|c_chk)) begin wrong = wrong + 1; if (wrong < 20) $display("%h, step %0d: writes a limit and is checked", i, st); end
                end
            end
        $display("predecode: %0d instructions, %0d wrong; %0d of them do something, %0d times R only perhaps", (to - from + 1) * count, wrong, some, spare);
        $finish;
    end
endmodule
