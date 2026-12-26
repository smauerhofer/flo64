// regs_tb.v: the test bench of execute's registers (make test-regs).
//   forward.v: a small pipeline with random instructions, stalls, waits, jumps and faults.
//     Each instruction must get the values that a processor doing one instruction after
//     the other would give it.
//   sread.v, stackregs.v, limits.v, status.v, specials.v: random operations against a model, with
//     undo whenever a check fails, and at random.

`timescale 1ns/1ps

module regs_tb;
    reg clk = 0;
    always #5 clk = ~clk;
    integer errors = 0, i, k, n, half;
    task bad;
        begin
            errors = errors + 1;
            if (errors > 20) begin $display("regs: FAILED, too many errors"); $finish; end
        end
    endtask
    function [63:0] rnd(input integer dummy); rnd = {$random, $random}; endfunction
    // few registers, so that they meet often: r0 .. r3, T, S, R, L
    function [5:0] rsel(input integer dummy);
        reg [2:0] q;
        begin q = $random; rsel = {q[2], 3'b000, q[1:0]}; end
    endfunction

    // ================================================================ forwarding
    reg         reset, mem_stall, hold, flush, kill;
    reg         dv, dau, dbu, dw, dl, dw2;
    reg  [5:0]  das, dbs, drd;
    reg  [1:0]  ds2;
    reg  [63:0] dac, dbc, dr, dr2;             // constants; the results
    wire [63:0] da, db, ea, eb;
    reg         ew, el, ew2;
    reg  [5:0]  erd;
    reg  [1:0]  es2;
    reg  [63:0] er, er2;
    reg         xv, xw, xl, xw2, wv, ww, ww2;
    reg  [5:0]  xrd, wrd;
    reg  [1:0]  xs2, ws2;
    reg  [63:0] xr, xr2, xload, wd, wd2;
    reg  [63:0] rf [0:63], arch [0:63], old [0:63];
    wire        ev, lu, adv;
    integer     nf = 0, nl = 0, nk = 0;

    // the register file passes on what writeback writes; the main write wins
    assign da = !dau ? dac : (wv & ww & wrd == das) ? wd : (wv & ww2 & {4'b1000, ws2} == das) ? wd2 : rf[das];
    assign db = !dbu ? dbc : (wv & ww & wrd == dbs) ? wd : (wv & ww2 & {4'b1000, ws2} == dbs) ? wd2 : rf[dbs];

    forward dut (.clk(clk), .reset(reset), .mem_stall(mem_stall), .mem_hit(1'b1), .stall_hit(mem_stall), .stall_miss(1'b1), .hold(hold), .flush(flush), .kill(kill),
        .d_valid(dv), .d_a_use(dau), .d_a_sel(das), .d_a_data(da), .d_b_use(dbu), .d_b_sel(dbs), .d_b_data(db),
        .e_wen(ew), .e_rd(erd), .e_load(el), .e2_wen(ew2), .e2_sel(es2),
        .x_valid(xv), .x_wen(xw), .x_rd(xrd), .x_result(xr), .x2_wen(xw2), .x2_sel(xs2), .x2_data(xr2),
        .w_data(wd), .w2_data(wd2),
        .e_fgo(1'b0), .e_frd(6'd0), .e_fs(1'b0), .pend(36'd0), .fp_en(1'b0), .fp_sel(6'd0), .fp_data(64'd0),
        .e_valid(ev), .e_a(ea), .e_b(eb), .waits(), .load_use(lu), .advance(adv));

    reg         ecu, ecv;                      // execute's operands are constants
    reg  [63:0] eca, ecb;
    reg  [5:0]  esa, esb;

    task new_decode;
        begin
            dv = ($random & 7) != 0;  dau = ($random & 7) != 0;  dbu = ($random & 7) != 0;
            das = rsel(0); dbs = rsel(0); drd = rsel(0); dac = rnd(0); dbc = rnd(0);
            dw = ($random & 3) != 0;  dl = dw & (($random & 3) == 0);  dw2 = ($random & 3) == 0;
            ds2 = $random; dr = rnd(0); dr2 = rnd(0);
        end
    endtask

    task forwarding(input integer count);
        reg go, sadv, slu, sev;
        begin
            for (i = 0; i < 64; i = i + 1) begin rf[i] = rnd(0); arch[i] = rf[i]; old[i] = rf[i]; end
            reset = 1; mem_stall = 0; hold = 0; flush = 0; kill = 0; xv = 0; wv = 0;
            ew = 0; el = 0; ew2 = 0; erd = 0; es2 = 0; xw = 0; xw2 = 0; ww = 0; ww2 = 0; xl = 0;
            new_decode; @(posedge clk); #1; reset = 0;
            for (n = 0; n < count; n = n + 1) begin
                kill = xv & (($random & 31) == 0);
                mem_stall = !kill & (($random & 3) == 0);
                hold = ($random & 7) == 0;
                flush = 0; #1;
                go = ev & adv & !kill;
                flush = go & (($random & 7) == 0); #1;
                sadv = adv; slu = lu; sev = ev;
                if (go) begin
                    nf = nf + 1;
                    if (ea !== (ecu ? arch[esa] : eca)) begin $display("forward: A %h, not %h", ea, ecu ? arch[esa] : eca); bad; end
                    if (eb !== (ecv ? arch[esb] : ecb)) begin $display("forward: B %h, not %h", eb, ecv ? arch[esb] : ecb); bad; end
                    if (hold) begin $display("forward: hold does not hold"); bad; end
                end
                // it waits only for a reason
                if (ev & lu & !hold & !(xv & xl)) begin $display("forward: waits for nothing"); bad; end
                if (ev & lu & !hold) nl = nl + 1;
                @(posedge clk); #1;
                // writeback, then the stages move, the oldest first
                if (wv) begin
                    if (ww2) rf[{4'b1000, ws2}] = wd2;
                    if (ww)  rf[wrd] = wd;
                end
                if (kill) begin                // stage 4's instruction has done nothing
                    nk = nk + 1; wv = 0;
                    for (i = 0; i < 8; i = i + 1) arch[{i[2], 3'b0, i[1:0]}] = old[{i[2], 3'b0, i[1:0]}];
                end else wv = xv & !mem_stall;
                if (!wv) begin wd = rnd(0); wd2 = rnd(0); ww = $random; ww2 = $random; wrd = rsel(0); ws2 = $random; end
                else begin wd = xl ? xload : xr; wd2 = xr2; ww = xw; ww2 = xw2; wrd = xrd; ws2 = xs2; end
                if (go) begin
                    for (i = 0; i < 8; i = i + 1) old[{i[2], 3'b0, i[1:0]}] = arch[{i[2], 3'b0, i[1:0]}];
                    if (ew2) arch[{4'b1000, es2}] = er2;
                    if (ew)  arch[erd] = er;
                end
                if (!mem_stall) begin
                    xv = go; xw = ew; xw2 = ew2; xl = el; xrd = erd; xs2 = es2; xload = er; xr2 = er2;
                    xr = el ? rnd(0) : er;     // a load has no value yet
                end
                if (sadv | kill) begin
                    ew = dw; el = dl; ew2 = dw2; erd = drd; es2 = ds2; er = dr; er2 = dr2;
                    ecu = dau; ecv = dbu; eca = dac; ecb = dbc; esa = das; esb = dbs;
                    new_decode;
                end
            end
        end
    endtask

    // ================================================================ the registers
    reg         en, undo, bank, wbank, rbank, clre;
    reg  [2:0]  op, chk, sop;
    reg  [1:0]  sel;
    reg  [31:0] size, d;
    reg  [7:0]  lwe;
    reg         ltk, live;
    reg  [4:0]  rs;
    reg  [63:0] lwant, imm;
    wire [63:0] lval;
    wire [31:0] hl, vc, ptr, lim;
    wire        plate, llate, settle;
    wire [31:0] addr, p0, r0, p1, r1, fp, lsp, wp, wr, wf, wl, np, nr;
    wire [32:0] fr;
    wire        wb;
    wire [3:0]  exc;
    wire        past;
    reg  [2:0]  xop, xchk;
    reg  [1:0]  xsel;
    stackregs sr (.clk(clk), .en(en), .skip(1'b0), .undo(undo), .op(op), .sel(sel), .bank(bank), .size(size), .d(d),
        .addr(addr), .live(live), .rsel(rs[2:0]), .early(ptr), .late(plate), .psp0(p0), .rsp0(r0), .psp1(p1), .rsp1(r1), .fp(fp), .lsp(lsp),
        .was_psp(wp), .was_rsp(wr), .was_fp(wf), .was_lsp(wl), .was_bank(wb), .psp_(np), .rsp_(nr), .frame(fr));
    limits lm (.clk(clk), .reset(reset), .en(en), .we(lwe), .wbank(wbank), .d(d), .rsel(rs[2:0]), .rbank(rbank),
        .early(lim), .late(llate), .hlim(hl), .vec(vc), .take(en), .skip(1'b0), .chk(chk), .op(op), .sel(sel), .bank(bank), .psp(np), .rsp(nr),
        .fp(fp), .lsp(lsp), .frame(fr), .exc(exc), .past(past));

    reg  [3:0]  mask, af;
    reg  [6:0]  level;
    reg  [12:0] sd, mst, ost;
    wire [12:0] st;
    status stt (.clk(clk), .reset(reset), .en(en), .op(sop), .mask(mask), .alu_flags(af), .d(sd),
        .level(level), .undo(undo), .clre(clre), .st(st));

    reg         wtl, wst, wth, wtm;
    reg  [63:0] sy, ty, md, mtl, mth, mtm;
    wire [63:0] tl, th, tm;
    specials sp (.clk(clk), .en(en), .we_tmpl(wtl), .step(wst), .we_tmph(wth),
        .we_tmp(wtm), .d(sy), .tmpl_y(ty), .tmp_d(md),
        .tmpl(tl), .tmph(th), .tmp(tm));
    // d is the lower half of sy: one ALU result for all
    sread sd_ (.clk(clk), .take(ltk), .live(live), .sel(rs), .imm(imm), .ptr(ptr), .ptr_late(plate),
        .lim(lim), .lim_late(llate), .tmph(th), .we_tmph(wth), .tmpl(tl), .st(st), .eaddr(64'h0), .d(sy),
        .fst(13'd0), .f_busy(1'b0), .value(lval), .settle(settle));

    // the model: m[0] PSP, 1 iPSP, 2 RSP, 3 iRSP, 4 FP, 5 LSP; numbers without a wrap
    reg  [31:0] m [0:5], o [0:5], ml [0:11];
    reg signed [39:0] q, e1;
    reg  [3:0]  want;
    integer     x, ne = 0, nx = 0, seen = 0;
    reg         pend_st, gone;
    reg         have;

    function signed [39:0] cellof(input signed [39:0] v); cellof = v >>> 3; endfunction
    function signed [39:0] u(input [31:0] v); u = {8'h0, v}; endfunction
    // pointers and limits near each other, and some near 0
    function [31:0] near(input integer dummy);
        near = (($random & 7) == 0) ? ($random & 32'h3F) : 32'h0001_0000 + ($random & 32'h7F);
    endfunction

    task registers(input integer count);
        begin
            for (i = 0; i < 6; i = i + 1) begin m[i] = 0; o[i] = 0; end
            for (i = 0; i < 12; i = i + 1) ml[i] = 0;
            mst = 0; ost = 0; mtl = 0; mth = 0; mtm = 0; lwant = 0; ltk = 1; live = 0; imm = 0; gone = 1; want = 0; have = 0;
            reset = 1; en = 0; undo = 0; op = 0; sel = 0; bank = 0; size = 0; d = 0; lwe = 0; wbank = 0;
            rbank = 0; rs = 0; xop = 0; xsel = 0; xchk = 0; clre = 0; sop = 0; mask = 0; af = 0; sd = 0; level = 0;
            {wtl, wst, wth, wtm} = 0; sy = 0; ty = 0; md = 0;
            @(posedge clk); #1; reset = 0;
            for (n = 0; n < count; n = n + 1) begin
                // the instruction in execute
                op = $random; if (op > 5) op = 3; sel = $random; bank = $random;
                size = (($random & 15) == 0) ? {$random, 3'b000} : ($random & 32'h38);
                d = near(0); lwe = (($random & 3) == 0) ? (8'd1 << ($random & 7)) : 8'd0;
                wbank = $random; rbank = $random; rs = $random; if (rs[4:1] == 4'b0011) rs[2] = 0;
                if (rs[4:3] == 2) rs[2:0] = (rs[1:0] == 3) ? 0 : rs[1:0]; imm = rnd(0);
                sop = $random; if (sop == 7) sop = 0; mask = $random; af = $random; sd = $random; level = $random;
                {wtl, wst, wth, wtm} = $random; sy = {$random, d}; ty = rnd(0); md = rnd(0);
                chk = $random;
                #1;
                // ---- the check of the one in stage 4
                if (have) begin
                    ne = ne + 1;
                    if ((past & (exc !== want)) | (past !== (want != 0))) begin
                        $display("limits: exception %0d, not %0d (op %0d sel %0d chk %b)", exc, want, xop, xsel, xchk); bad;
                    end
                    seen = seen | (1 << want);
                end
                undo = have & (past | (($random & 15) == 0)); clre = $random;
                live = !gone & (($random & 7) != 0); ltk = !(settle & !gone) & (($random & 3) != 0);
                en = live & ltk & !undo;
                #1;
                // ---- the address
                x = (op == 4) ? 2 + bank : (op == 5) ? 4 : (sel == 0) ? bank : (sel == 1) ? 2 + bank : sel + 2;
                if ((op == 1 | op == 4) & addr !== m[x]) begin $display("addr %h, not %h", addr, m[x]); bad; end
                if ((op == 2 | op == 5) & addr !== m[x] + 32'd8) begin $display("addr %h, not %h", addr, m[x] + 32'd8); bad; end
                // ---- the model's step
                if (undo) begin
                    nx = nx + 1;
                    for (i = 0; i < 6; i = i + 1) m[i] = o[i];
                    mst = {ost[12:5], ost[4] & !clre, ost[3:0]};
                    have = 0;
                end else if (en) begin
                    for (i = 0; i < 6; i = i + 1) o[i] = m[i];
                    ost = mst; have = 1;
                    k = 4 * bank;
                    q = u(m[x]); want = 0;
                    if (chk[2] && ml[9][0] && cellof(u(m[5]) + 8) > cellof(u(ml[9]))) want = 13;
                    if (chk[1] && ml[k + 1][0] && cellof(u(m[bank]) + 8) > cellof(u(ml[k + 1]))) want = 9;
                    case (op)
                        1: begin
                            e1 = q - 8; m[x] = e1;
                            i = (sel == 0) ? k : (sel == 1) ? k + 2 : (sel == 3) ? 8 : -1;
                            if (chk[0] && i >= 0) if (ml[i][0] && cellof(e1) < cellof(u(ml[i])))
                                want = (sel == 0) ? 8 : (sel == 1) ? 10 : 12;
                        end
                        2: begin
                            e1 = q + 8; m[x] = e1;
                            i = (sel == 0) ? k + 1 : (sel == 1) ? k + 3 : (sel == 3) ? 9 : -1;
                            if (chk[0] && i >= 0) if (ml[i][0] && cellof(e1) > cellof(u(ml[i])))
                                want = (sel == 0) ? 9 : (sel == 1) ? 11 : 13;
                        end
                        3: m[x] = d;
                        4: begin
                            e1 = q - 8; m[4] = e1; e1 = e1 - u(size); m[x] = e1;
                            if (chk[0] && ml[k + 2][0] && cellof(e1) < cellof(u(ml[k + 2]))) want = 10;
                        end
                        5: begin
                            e1 = q + 8; m[2 + bank] = e1; m[4] = d;
                            if (chk[0] && ml[k + 3][0] && cellof(e1) > cellof(u(ml[k + 3]))) want = 11;
                        end
                        default: ;
                    endcase
                    // the check has seen the limits as they were before
                    for (i = 0; i < 8; i = i + 1)
                        if (lwe[i]) ml[(i >= 4) ? i + 4 : i + 4 * wbank] = (i == 7) ? d & 32'hFFFF_F800 : d;
                    case (sop)
                        0: mst[3:0] = (mst[3:0] & ~mask) | (af & mask);
                        1: mst[3:0] = sd[3:0];
                        2: mst[4:0] = sd[4:0];
                        3: mst[4] = 0;
                        4: mst[4] = 1;
                        5: mst[12:4] = {level, 2'b10};
                        6: mst = sd;
                        default: ;
                    endcase
                    if (wst) mtl = ty; else if (wtl) mtl = sy;
                    if (wth) mth = sy;
                    if (wtm) mtm = md;
                end else have = have;           // stage 4 holds: checked again
                // what undo throws away may read anything
                if (settle & !ltk) lwant = (undo | gone) ? 64'hx : pend_st ? {51'h0, mst} : mtl;
                else if (ltk & !undo)
                    case (rs[4:3])
                        0: lwant = {32'h0, (rs[2:0] < 4) ? m[{rs[0], rs[1]}] : m[rs[2:0]]};
                        1: lwant = {32'h0, ml[rs[2] ? rs[2:0] + 4 : rs[2:0] + 4 * rbank]};
                        2: begin lwant = (rs[1:0] == 0) ? mth : 64'hx; pend_st = rs[1]; end
                        default: lwant = imm;
                    endcase
                else if (ltk | undo) lwant = 64'hx;
                gone = undo | (gone & !ltk);     // execute's instruction is thrown away
                @(posedge clk); #1;
                if (^lwant !== 1'bx & lval !== lwant) begin $display("sread %b: %h, not %h", rs, lval, lwant); bad; end
                if (en) begin xop = op; xsel = sel; xchk = chk; end
                #1;
                if ({p0, p1, r0, r1, fp, lsp} !== {m[0], m[1], m[2], m[3], m[4], m[5]}) begin
                    $display("pointers: %h, not %h (op %0d sel %0d)", {p0, p1, r0, r1, fp, lsp},
                             {m[0], m[1], m[2], m[3], m[4], m[5]}, op, sel); bad;
                end
                if (st !== mst) begin $display("status: %b, not %b", st, mst); bad; end
                if ({tl, th, tm, hl, vc} !== {mtl, mth, mtm, ml[10], ml[11]}) begin $display("specials"); bad; end
            end
        end
    endtask

    initial begin
        // +forward or +registers: only that half (make test runs them side by side)
        half = $test$plusargs("registers") ? 2 : $test$plusargs("forward") ? 1 : 3;
        if (half[0]) forwarding(300000);
        if (half[1]) registers(200000);
        // all of the exceptions must have come, and enough of everything
        if (errors == 0 && (!half[0] | (nf > 50000 && nl > 5000 && nk > 1000)) && (!half[1] | seen == 32'h3F01))
            $display("regs: ok (forwarding: %0d instructions, %0d waits for loads, %0d faults; %0d checks, %0d undone)",
                     nf, nl, nk, ne, nx);
        else
            $display("regs: FAILED, %0d errors (%0d %0d %0d, exceptions seen %h)", errors, nf, nl, nk, seen);
        $finish;
    end
endmodule
