// cpu.v: the flo64 processor: its stages connected (cpu.md).
//
//   stage1/fetch.v    stage2/decode.v    stage3/execute.v
//   stage4/check.v    stage4/memaccess.v with stackcache.v
//
// Outside are the memory, on two ports: lines of code (line_*) and data (b_*), both as described
// in fetch.v and memaccess.v (bus.v leads them to the boot RAM or the caches), and the devices
// (io_*). Stage 5 is the registers w_* here.

`include "control.vh"

module cpu (
    input  wire         clk,
    input  wire         reset,

    // ---- the lines of code (stage1/fetch.v)
    output wire         line_sel,
    output wire [31:5]  line_addr,
    input  wire [255:0] line_data,
    input  wire         line_ready,
    output wire [31:5]  next_line,

    // ---- the interrupt controller (irqc.md)
    input  wire         irq,
    input  wire [5:0]   irq_num,
    input  wire         irq_live,

    // ---- the memory
    input  wire         boot_lock,
    output wire         b_sel,
    output wire         b_we,
    output wire         b_line,
    output wire [31:3]  b_addr,
    output wire [7:0]   b_be,
    output wire [255:0] b_wdata,
    input  wire [255:0] b_rdata,
    input  wire         b_ready,

    // ---- the caches (../cache): a load while it is in execute (q_index: bits 13..5 of its address)
    //      and then in stage 4 (q_addr); each store in stage 4
    output wire [13:5]  q_index,
    output wire [31:3]  q_addr,
    input  wire         q_hit,
    input  wire [63:0]  q_cell,
    output wire         snoop,

    // ---- the devices
    output wire         io_sel,
    output wire         io_we,
    output wire [1:0]   io_size,
    output wire [20:0]  io_addr,
    output wire [63:0]  io_wdata,
    input  wire [63:0]  io_rdata,
    input  wire         io_ready,
    input  wire         io_full,

    // ---- the performance counters (perf.v)
    output reg  [17:0]  perf,
    output wire [1:0]   m_perf,

    output wire [12:0]  st
);
    // ================================================================ stage 1
    wire        jump, last, fault, redirect_exc, advance;
    wire [31:0] redirect_pc;
    wire [7:0]  redirect_n;
    wire        f_valid, f_inject, f_pred, f_load;
    wire [31:5] f_after;
    wire [31:0] f_pc, f_instr, f_next_instr;
    wire [38:0] f_p, f_next_p;
    wire [63:0] t, s, r, l;
    wire        r_free, f_store, f_line_sel, f_lacks;
    wire [31:5] f_next_line;
    wire        x_valid, x_load, x_store;
    wire [63:0] x_addr;
    fetch fe (
        .clk(clk), .reset(reset), .advance(advance), .fault(fault), .jump(jump), .last(last), .redirect_pc(redirect_pc),
        .redirect_exc(redirect_exc), .redirect_n(redirect_n), .irq_pending(irq & st[4]), .irq_num(irq_num),
        .snoop(snoop), .snoop_line(x_addr[31:5]), .r(r[31:0]), .r_free(r_free), .f_store(f_store),
        .f_valid(f_valid), .f_pc(f_pc), .f_after(f_after), .f_instr(f_instr), .f_inject(f_inject),
        .f_pred(f_pred), .f_next_instr(f_next_instr), .f_p(f_p), .f_next_p(f_next_p), .f_load(f_load), .f_lacks(f_lacks),
        .line_sel(f_line_sel), .line_addr(line_addr), .line_data(line_data), .line_ready(line_ready),
        .next_line(f_next_line));
    assign      next_line = f_line_sel ? line_addr : f_next_line;     // what line_addr will be
    assign      snoop     = x_valid & x_store;
    assign      q_addr    = x_addr[31:3];
    // a line is not asked for while an older store is on its way to the memory
    wire        hold_code;
    reg         line_on;
    assign      line_sel = f_line_sel & (line_on | !hold_code);
    always @(posedge clk) line_on <= !reset & line_sel & !line_ready;

    // ================================================================ stage 2
    reg         w_en, w2_en;
    reg  [5:0]  w_sel;
    reg  [1:0]  w2_sel;
    reg  [63:0] w_data, w2_data;
    wire        ex_jump, ex_redirect_exc, d_valid, d_a_use, d_b_use, d_sr_bank;
    wire [31:0] ex_redirect_pc, d_pc;
    wire [7:0]  ex_redirect_n;
    wire [5:0]  d_a_sel, d_b_sel;
    wire [63:0] d_a_data, d_b_data, d_imm;
    wire [4:0]  d_sr;
    wire [`CONTROL_BITS-1:0] d_control;
    wire        fp_en;                 // the FPU's results
    wire [5:0]  fp_sel;
    wire [63:0] fp_data;
    decode dec (
        .clk(clk), .reset(reset), .f_valid(f_valid), .f_pc(f_pc), .f_after(f_after), .f_instr(f_instr), .f_inject(f_inject),
        .f_pred(f_pred), .f_p(f_p), .f_next_p(f_next_p), .f_load(f_load), .stall(), .advance(advance), .bank(st[5]),
        .ex_fault(fault), .ex_jump(ex_jump), .ex_redirect_pc(ex_redirect_pc), .ex_redirect_exc(ex_redirect_exc),
        .ex_redirect_n(ex_redirect_n), .redirect(), .jump(jump), .last(last), .redirect_pc(redirect_pc),
        .redirect_exc(redirect_exc), .redirect_n(redirect_n),
        .w_en(w_en), .w_sel(w_sel), .w_data(w_data), .w2_en(w2_en), .w2_sel(w2_sel), .w2_data(w2_data),
        .fp_en(fp_en), .fp_sel(fp_sel), .fp_data(fp_data), .d_valid(d_valid), .d_pc(d_pc), .d_a_use(d_a_use), .d_a_sel(d_a_sel), .d_a_data(d_a_data),
        .d_b_use(d_b_use), .d_b_sel(d_b_sel), .d_b_data(d_b_data), .d_sr(d_sr), .d_sr_bank(d_sr_bank),
        .d_imm(d_imm), .d_control(d_control), .t(t), .s(s), .r(r), .l(l));

    // ================================================================ stage 3
    wire        mem_stall, mem_hit, stall_hit, stall_miss, x_mem, io_fault, io_blit, x_stack, x_bank, x_adj, x_signed;
    wire [2:0]  x_spop;
    wire [1:0]  x_spsel, x_size;
    wire [63:0] x_wdata, m_result;
    wire [21:0] x_slots;
    wire [4:0]  x_scf;
    wire        x_again, x_cons, x_two, x_vec, x_full, x_past, x_wen, x2_wen, e_wr_r;
    wire [7:0]  fault_n;
    wire [3:0]  x_limit;
    wire [1:0]  x2_sel;
    wire [63:0] x_result, x2_data, eaddr;
    wire [31:0] x_addr2;
    wire [5:0]  x_rd;
    wire [4:0]  e_perf;
    execute ex (
        .clk(clk), .reset(reset), .d_valid(d_valid), .d_pc(d_pc), .d_a_use(d_a_use), .d_a_sel(d_a_sel),
        .d_a_data(d_a_data), .d_b_use(d_b_use), .d_b_sel(d_b_sel), .d_b_data(d_b_data), .d_sr(d_sr),
        .d_sr_bank(d_sr_bank), .d_imm(d_imm), .d_control(d_control), .advance(advance),
        .irq(irq), .irq_num(irq_num), .irq_live(irq_live),
        .mem_stall(mem_stall), .mem_hit(mem_hit), .stall_hit(stall_hit), .stall_miss(stall_miss),
        .fault(fault), .fault_n(fault_n), .eaddr(eaddr), .perf(e_perf), .e_wr_r(e_wr_r),
        .fp_en(fp_en), .fp_sel(fp_sel), .fp_data(fp_data),
        .x_mem(x_mem), .x_valid(x_valid), .x_load(x_load), .x_store(x_store), .x_again(x_again), .x_cons(x_cons), .x_two(x_two),
        .x_stack(x_stack), .x_spop(x_spop), .x_spsel(x_spsel), .x_bank(x_bank), .x_adj(x_adj),
        .x_vec(x_vec), .x_full(x_full), .x_limit(x_limit), .x_past(x_past), .x_size(x_size),
        .x_signed(x_signed), .x_addr(x_addr), .q_index(q_index), .x_slots(x_slots), .x_addr2(x_addr2), .x_wdata(x_wdata), .x_scf(x_scf),
        .x_wen(x_wen), .x_rd(x_rd), .x_result(x_result), .x2_wen(x2_wen), .x2_sel(x2_sel), .x2_data(x2_data),
        .w_data(w_data), .w2_data(w2_data), .jump(ex_jump), .redirect_pc(ex_redirect_pc),
        .redirect_exc(ex_redirect_exc), .redirect_n(ex_redirect_n), .st(st),
        .psp0(), .rsp0(), .psp1(), .rsp1(), .lsp());

    // for a RET in fetch: does an instruction on its way write R? (The one in stage 5
    // passes through the register file.) And does the one in decode store, not on a stack?
    localparam [5:0] R = 6'h22;
    assign r_free  = !(f_valid & f_p[25]) & !e_wr_r
                   & !(x_valid & ((x_wen & (x_rd == R)) | (x2_wen & (x2_sel == R[1:0]))));
    assign f_store = f_p[26];

    // ================================================================ stage 4
    check chk (
        .clk(clk), .reset(reset), .boot_lock(boot_lock), .x_valid(x_valid), .x_load(x_load), .x_store(x_store),
        .x_again(x_again), .x_cons(x_cons), .x_two(x_two), .x_stack(x_stack), .x_vec(x_vec), .x_full(x_full),
        .x_limit(x_limit), .x_past(x_past), .x_size(x_size), .x_addr(x_addr), .x_addr2(x_addr2),
        .io_fault(io_fault), .io_blit(io_blit), .fault(fault), .fault_n(fault_n), .eaddr(eaddr));
    memaccess mem (
        .clk(clk), .reset(reset), .x_mem(x_mem), .x_valid(x_valid), .x_load(x_load), .x_store(x_store),
        .x_stack(x_stack), .x_spop(x_spop), .x_spsel(x_spsel), .x_bank(x_bank), .x_adj(x_adj), .x_size(x_size),
        .x_signed(x_signed), .x_addr(x_addr[31:0]), .x_slots(x_slots), .x_wdata(x_wdata), .x_scf(x_scf), .fault(fault),
        .stall(mem_stall), .hit(mem_hit), .stall_hit(stall_hit), .stall_miss(stall_miss), .x_result(x_result), .m_result(m_result), .io_fault(io_fault), .io_blit(io_blit), .hold_code(hold_code), .perf(m_perf),
        .b_sel(b_sel), .b_we(b_we), .b_line(b_line), .b_addr(b_addr), .b_be(b_be), .b_wdata(b_wdata),
        .b_rdata(b_rdata), .b_ready(b_ready), .q_hit(q_hit), .q_cell(q_cell), .io_sel(io_sel), .io_we(io_we), .io_size(io_size),
        .io_addr(io_addr), .io_wdata(io_wdata), .io_rdata(io_rdata), .io_ready(io_ready), .io_full(io_full));

    // ================================================================ stage 5
    always @(posedge clk) begin
        w_en    <= !reset & x_valid & !mem_stall & !fault & x_wen;
        w2_en   <= !reset & x_valid & !mem_stall & !fault & x2_wen;
        w_sel   <= x_rd;
        w2_sel  <= x2_sel;
        w_data  <= m_result;
        w2_data <= x2_data;
    end

    // ================================================================ for the performance counters (perf.v): this tick, in flip-flops
    // counts: the last step of an instruction of the program; not what fetch puts in, nor an undefined one. main: LEVEL is 0
    reg         e_counts, x_counts, x_hw, x_main;
    wire        main = (st[12:6] == 7'd0);
    always @(posedge clk) begin
        if (advance)    e_counts <= last & !f_inject & !f_p[21];
        if (!mem_stall) begin x_counts <= e_counts; x_hw <= e_perf[0]; x_main <= main & !e_perf[0]; end
        perf <= {main, x_mem & x_addr[30], mem_hit, stall_hit, stall_miss, e_perf[4:1], fault, jump, f_lacks,
                 x_mem, x_load, x_stack, x_valid & x_counts, x_valid & x_hw, x_main};
    end
endmodule
