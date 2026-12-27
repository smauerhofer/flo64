// path.v: execute's parts connected as execute.v will connect them, for the timing
// (make timing-path): forwarding, the ALU and its result back into forwarding; the
// pointers, limits, ST and the others written from the ALU; stage 4's stack check and the
// undo; a jump. Only the paths count: the control bits are any bits, no program runs.
//
//   s3 is a register of execute (or a constant) as the ALU's b, from sread.v. ys (adder and logic only) goes to addresses, jumps and execute's registers.

module path (
    input  wire         clk,
    input  wire [479:0] d,             // decode's side: any bits
    output reg  [135:0] out
);
    // ---- the control word, held in execute
    reg  [130:0] c;
    wire [18:0] ctl;
    aluctl dec (.op(d[5:0]), .ctl(ctl));

    wire        adv, ev, lu, take, redirect;
    wire [63:0] a, b, y, ys, ty, tmpl, tmph, tmp;
    wire [3:0]  fl, exc;
    wire        past;
    wire [12:0] st;
    wire [31:0] addr, p0, r0, p1, r1, fp, lsp, wp, wr, wf, wl, np, nr, hlim, vec;
    wire [32:0] fr;
    wire        wb, settle;
    always @(posedge clk) if (adv) c <= {d[135:24], ctl};
    wire [63:0] imm   = c[82:19];
    wire        bsel  = c[97], wen = c[99], load = c[100], wen2 = c[101];
    wire [5:0]  rd    = c[107:102];
    wire [1:0]  sel2  = c[109:108], res = c[111:110], spsel = c[113:112];
    wire [2:0]  spop  = c[116:114], stop = c[119:117], chk = c[122:120];
    wire [3:0]  mask  = c[126:123];
    wire        usec  = c[127], jump = c[128], adra = c[129], tgt = c[130];
    // more controls, from decode's registers too
    reg  [23:0] k;
    always @(posedge clk) if (adv) k <= d[159:136];

    // ---- stage 4 and 5
    reg         xv, xw, xw2, xl;
    reg  [5:0]  xrd;
    reg  [1:0]  xs2;
    reg  [2:0]  xop, xchk;
    reg  [1:0]  xsel;
    reg  [63:0] xr, xr2, wd, wd2, xa, xpc;
    reg         busy, hold, dv;
    wire        fault = xv & past;
    wire        en    = ev & adv & !fault;

    forward f (.clk(clk), .reset(d[160]), .mem_stall(busy), .mem_hit(1'b1), .stall_hit(busy), .stall_miss(1'b1), .hold(hold | settle), .flush(redirect), .kill(fault),
        .d_valid(dv), .d_a_use(d[161]), .d_a_sel(d[167:162]), .d_a_data(d[231:168]),
        .d_b_use(d[232]), .d_b_sel(d[238:233]), .d_b_data(d[302:239]),
        .e_wen(wen), .e_rd(rd), .e_load(load), .e2_wen(wen2), .e2_sel(sel2),
        .x_valid(xv), .x_wen(xw), .x_rd(xrd), .x_result(xr), .x2_wen(xw2), .x2_sel(xs2), .x2_data(xr2),
        .w_data(wd), .w2_data(wd2),
        .e_fgo(1'b0), .e_frd(6'd0), .e_fs(1'b0), .pend(36'd0), .fp_en(1'b0), .fp_sel(6'd0), .fp_data(64'd0), .e_valid(ev), .e_a(a), .e_b(b), .waits(), .load_use(lu), .advance(adv));

    // ---- s3
    wire [63:0] s3;
    wire [31:0] ptr, lim;
    wire        plate, llate;
    sread r (.clk(clk), .take(adv), .live(ev), .sel(d[438:434]), .imm(d[106:43]), .ptr(ptr), .ptr_late(plate),
        .lim(lim), .lim_late(llate), .tmph(tmph), .we_tmph(k[15]), .tmpl(tmpl), .st(st), .eaddr(64'h0), .d(ys),
        .fst(13'd0), .f_busy(1'b0), .value(s3), .settle(settle));
    wire [63:0] ib = bsel ? s3 : b;
    alu u (.ctl(c[18:0]), .a(a), .b(ib), .b_cp(ib), .cin(usec & st[0]), .tmpl(tmpl),
           .y(y), .ys(ys), .tmpl_y(ty), .flags(fl));

    // ---- execute's registers
    stackregs s (.clk(clk), .en(en), .skip(1'b0), .undo(fault), .op(spop), .sel(spsel), .bank(k[0]), .size(imm[31:0]),
        .d(ys[31:0]), .addr(addr), .live(ev), .rsel(d[436:434]), .early(ptr), .late(plate), .psp0(p0), .rsp0(r0), .psp1(p1), .rsp1(r1), .fp(fp), .lsp(lsp),
        .was_psp(wp), .was_rsp(wr), .was_fp(wf), .was_lsp(wl), .was_bank(wb), .psp_(np), .rsp_(nr), .frame(fr));
    limits l (.clk(clk), .reset(d[160]), .en(en), .we({k[17:16], k[6:1]}), .wbank(k[7]), .d(ys[31:0]),
        .rsel(d[436:434]), .rbank(d[439]), .early(lim), .late(llate), .hlim(hlim), .vec(vec), .take(!busy), .skip(1'b0), .chk(chk), .op(spop), .sel(spsel), .bank(k[0]),
        .psp(np), .rsp(nr), .fp(fp), .lsp(lsp), .frame(fr), .exc(exc), .past(past));
    status t (.clk(clk), .reset(d[160]), .en(en), .op(stop), .mask(mask), .alu_flags(fl), .d(ys[12:0]),
        .level(imm[6:0]), .undo(fault), .clre(k[12]), .st(st));
    specials p (.clk(clk), .en(en), .we_tmpl(k[13]), .step(k[14]), .we_tmph(k[15]),
        .we_tmp(k[18]), .d(ys), .tmpl_y(ty), .tmp_d(a),
        .tmpl(tmpl), .tmph(tmph), .tmp(tmp));

    // ---- a jump: the condition, or T = 0
    cond n (.cond(imm[63:60]), .f(st[3:0]), .tz(b == 64'h0), .take(take));
    assign redirect = en & jump & take;

    always @(posedge clk) begin
        dv <= d[303];  hold <= d[304];  busy <= d[305];
        if (d[160] | fault) xv <= 1'b0;
        else if (!busy)     xv <= en;
        if (!busy) begin
            xw <= wen;  xw2 <= wen2;  xl <= load;  xrd <= rd;  xs2 <= sel2;
            xop <= spop;  xsel <= spsel;  xchk <= chk;
            xr  <= (res == 2'd0) ? y : (res == 2'd1) ? s3 : (res == 2'd2) ? a : tmp;
            xr2 <= k[19] ? ys : k[20] ? a : b;
            xa  <= adra ? ys : {32'h0, addr};
        end
        wd  <= xl ? d[369:306] : xr;
        wd2 <= xr2;
        // fetch's next address
        xpc <= fault ? vec + exc : redirect ? (tgt ? ys : a) : d[433:370];
        out <= {adv, lu, ev, 5'h0, xa, xpc} ^ {72'h0, xr2 ^ {tmph[31:0], hlim}};
    end
endmodule
