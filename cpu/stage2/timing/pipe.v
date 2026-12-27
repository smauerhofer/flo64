// pipe.v: decode, execute and stage 4's checks between registers, only to see their size and
// speed on the chip (make timing). Fetch, the memory and writeback are registers fed with any
// bits; the results are XORed down to one pin. The line store of fetch, the stack caches and the
// D-cache are missing, so the processor will be slower than this.
`include "control.vh"

module top (
    input  wire clk,
    input  wire si,
    output reg  so
);
    reg [239:0] sr, q;
    always @(posedge clk) begin sr <= {sr[238:0], si}; q <= sr; end
    wire reset = q[0];

    // ---- fetch
    reg         f_valid, f_inject, f_pred;
    reg  [31:0] f_pc, f_instr, n_instr;
    reg  [31:5] f_after;
    wire        stall, redirect, redirect_exc, advance;
    wire [31:0] redirect_pc;
    wire [7:0]  redirect_n;
    wire        f_load = q[1] & (!f_valid | !stall);
    reg  [31:0] pc;
    reg  [8:0]  exc;
    always @(posedge clk) begin
        n_instr <= q[33:2];
        if (redirect)    f_valid <= 1'b0;
        else if (f_load) f_valid <= 1'b1;
        else if (!stall) f_valid <= 1'b0;
        if (f_load) begin f_instr <= n_instr; f_pc <= pc; f_after <= pc[31:5] + 27'd1; f_inject <= q[34]; f_pred <= q[35]; end
        pc  <= redirect ? redirect_pc : f_load ? pc + 32'd4 : pc;
        exc <= {redirect_exc, redirect_n};
    end

    reg         w_en, w2_en;
    reg  [5:0]  w_sel;
    reg  [1:0]  w2_sel;
    reg  [63:0] w_data, w2_data;
    wire        xr, xe, fault, d_valid, d_a_use, d_b_use, d_sr_bank;
    wire [31:0] xpc, d_pc;
    wire [7:0]  xn;
    wire [5:0]  d_a_sel, d_b_sel;
    wire [63:0] d_a_data, d_b_data, d_imm, t, s, r, l;
    wire [4:0]  d_sr;
    wire [`CONTROL_BITS-1:0] d_control;
    wire [12:0] st;
    wire [38:0] n_p, f_p;
    predecode pre0 (.instr(n_instr), .p(n_p));
    predecode pre1 (.instr(f_instr), .p(f_p));
    wire        fp_en;
    wire [5:0]  fp_sel;
    wire [63:0] fp_data;
    decode dec (
        .fp_en(fp_en), .fp_sel(fp_sel), .fp_data(fp_data),
        .clk(clk), .reset(reset), .f_valid(f_valid), .f_pc(f_pc), .f_after(f_after), .f_instr(f_instr), .f_inject(f_inject),
        .f_pred(f_pred), .f_p(f_p), .f_next_p(n_p), .f_load(f_load), .stall(stall), .advance(advance), .bank(st[5]),
        .ex_fault(fault), .ex_jump(xr), .ex_redirect_pc(xpc), .ex_redirect_exc(xe), .ex_redirect_n(xn),
        .redirect(redirect), .jump(), .last(), .redirect_pc(redirect_pc), .redirect_exc(redirect_exc), .redirect_n(redirect_n),
        .w_en(w_en), .w_sel(w_sel), .w_data(w_data), .w2_en(w2_en), .w2_sel(w2_sel), .w2_data(w2_data),
        .d_valid(d_valid), .d_pc(d_pc), .d_a_use(d_a_use), .d_a_sel(d_a_sel), .d_a_data(d_a_data),
        .d_b_use(d_b_use), .d_b_sel(d_b_sel), .d_b_data(d_b_data), .d_sr(d_sr), .d_sr_bank(d_sr_bank),
        .d_imm(d_imm), .d_control(d_control), .t(t), .s(s), .r(r), .l(l));

    // ---- stage 4: busy for as long as a bit says so
    wire        x_valid, x_load, x_store, x_again, x_cons, x_two, x_stack, x_vec, x_full, x_past, x_signed, x_wen, x2_wen;
    wire [7:0]  fault_n;
    wire [3:0]  x_limit;
    wire [1:0]  x_size, x2_sel;
    wire [63:0] x_addr, x_wdata, x_result, x2_data, eaddr;
    wire [31:0] x_addr2, p0, r0, p1, r1, lsp;
    wire [5:0]  x_rd;
    wire [4:0]  x_scf;
    wire        mem_stall = x_valid & (x_load | x_store) & q[36];
    execute ex (
        .fp_en(fp_en), .fp_sel(fp_sel), .fp_data(fp_data),
        .clk(clk), .reset(reset), .d_valid(d_valid), .d_pc(d_pc), .d_a_use(d_a_use), .d_a_sel(d_a_sel),
        .d_a_data(d_a_data), .d_b_use(d_b_use), .d_b_sel(d_b_sel), .d_b_data(d_b_data), .d_sr(d_sr),
        .d_sr_bank(d_sr_bank), .d_imm(d_imm), .d_control(d_control), .advance(advance),
        .irq(q[37]), .irq_num(q[43:38]), .irq_live(q[44]),
        .mem_stall(mem_stall), .mem_hit(1'b1), .stall_hit(mem_stall), .stall_miss(1'b1), .fault(fault), .fault_n(fault_n), .eaddr(eaddr),
        .x_mem(), .x_valid(x_valid), .x_load(x_load), .x_store(x_store), .x_again(x_again), .x_cons(x_cons), .x_two(x_two),
        .x_stack(x_stack), .x_spop(), .x_spsel(), .x_bank(), .x_adj(), .x_vec(x_vec), .x_full(x_full),
        .x_limit(x_limit), .x_past(x_past), .x_size(x_size), .x_signed(x_signed), .x_addr(x_addr), .x_addr2(x_addr2), .x_wdata(x_wdata), .x_scf(x_scf),
        .x_wen(x_wen), .x_rd(x_rd), .x_result(x_result), .x2_wen(x2_wen), .x2_sel(x2_sel), .x2_data(x2_data),
        .w_data(w_data), .w2_data(w2_data), .jump(xr), .redirect_pc(xpc),
        .redirect_exc(xe), .redirect_n(xn), .st(st), .psp0(p0), .rsp0(r0), .psp1(p1), .rsp1(r1), .lsp(lsp));
    check chk (
        .clk(clk), .reset(reset), .boot_lock(q[45]), .x_valid(x_valid), .x_load(x_load), .x_store(x_store),
        .x_again(x_again), .x_cons(x_cons), .x_two(x_two), .x_stack(x_stack), .x_vec(x_vec), .x_full(x_full),
        .x_limit(x_limit), .x_past(x_past), .x_size(x_size), .x_addr(x_addr), .x_addr2(x_addr2), .io_fault(1'b0), .io_blit(1'b0),
        .fault(fault), .fault_n(fault_n), .eaddr(eaddr));

    // ---- writeback
    always @(posedge clk) begin
        w_en    <= x_valid & !mem_stall & !fault & x_wen;
        w2_en   <= x_valid & !mem_stall & !fault & x2_wen;
        w_sel   <= x_rd;    w2_sel  <= x2_sel;
        w_data  <= x_load ? q[109:46] : x_result;
        w2_data <= x2_data;
    end

    // ---- out
    reg  [255:0] o;
    reg  [31:0]  o2;
    integer i;
    always @(posedge clk) begin
        o  <= {x_addr ^ x_wdata, w_data ^ w2_data, t ^ s, r ^ l}
            ^ {pc, exc, x_scf, x_size, x_signed, st, eaddr, p0 ^ r0, p1 ^ r1, lsp};
        for (i = 0; i < 32; i = i + 1) o2[i] <= ^o[8*i +: 8];
        so <= ^o2;
    end
endmodule
