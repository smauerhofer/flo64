// forward.v: forwarding for the flo64 pipeline, in stage 3 (execute).
//
//   It holds the two operands of the instruction in execute and gives their up-to-date
//   values, taken from the instructions further down the pipeline that have not
//   written them back yet. After flo32's forward.v.
//
// Decode reads the registers a tick before execute. An older instruction that will
// write one of them is then
//   in stage 5:  it writes now; the register file passes it through to decode
//   in stage 4:  a tick later in stage 5: the operand comes from w_* (writeback)
//   in stage 3:  a tick later in stage 4: the operand comes from x_*
// The youngest wins. An instruction can write two registers, the main one (rd) and
// one of T, S, R, L (the second write, sel2); if both are the same, the main one wins.
//
// ---------------------------------------------------------------- worked out a tick early
// Where an operand comes from is found in decode's tick and kept one-hot (from, in
// operand below), so in execute there is only an AND-OR of five values.
//   For that an instruction that goes on must do the writes it has announced (e_wen,
//   e2_wen). It may drop them only when the one behind it is thrown away too: a jump
//   (flush) or a fault (kill). So NEXT2 at its end writes its counter's 0 again.
//   e_load is 1 only if it really loads: UNEXT on R loads R (a pop) only at its end.
//
// ---------------------------------------------------------------- waiting
//   A load's value is there when the load is in stage 5. If the instruction in execute
//   needs it while the load is in stage 4, it waits (load_use), and execute sends
//   bubbles into stage 4. hold makes it wait the same way (WAIT, MUL ..).
//   A result of the FPU can be many ticks away. pend says which registers wait for one; an operand that
//   needs it (late) waits, and takes it when it comes (fp_*).
//   While an instruction waits, for that or because stage 4 is busy (mem_stall), the
//   others move on and w_* goes away. So an operand that is there is taken into the
//   operand register in the first tick of waiting, and comes from there on.
//
// ---------------------------------------------------------------- what is thrown away
//   flush   a jump taken in execute: the instruction coming from decode at this edge
//   kill    a fault in stage 4: that one, and the one in execute too
//
// An operand that is not a register (use = 0) is the value decode gave: a constant.
// A register is its 6-bit selector (../isa.md); only the register file is forwarded.

module forward (
    input  wire        clk,
    input  wire        reset,          // synchronous, active high

    input  wire        mem_stall,      // stage 4 cannot take x_*
    input  wire        mem_hit,        // the same, still in parts: mem_stall = mem_hit ? stall_hit : stall_miss
    input  wire        stall_hit,
    input  wire        stall_miss,
    input  wire        hold,
    input  wire        flush,
    input  wire        kill,

    // decode's instruction
    input  wire        d_valid,
    input  wire        d_a_use,
    input  wire [5:0]  d_a_sel,
    input  wire [63:0] d_a_data,
    input  wire        d_b_use,
    input  wire [5:0]  d_b_sel,
    input  wire [63:0] d_b_data,

    // the instruction in execute: what it will write
    input  wire        e_wen,
    input  wire [5:0]  e_rd,
    input  wire        e_load,
    input  wire        e2_wen,
    input  wire [1:0]  e2_sel,         // T, S, R, L

    // the instruction in stage 4
    input  wire        x_valid,
    input  wire        x_wen,
    input  wire [5:0]  x_rd,
    input  wire [63:0] x_result,
    input  wire        x2_wen,
    input  wire [1:0]  x2_sel,
    input  wire [63:0] x2_data,

    // the instruction in stage 5 (which register it writes was seen a tick earlier)
    input  wire [63:0] w_data,
    input  wire [63:0] w2_data,

    // the FPU
    input  wire        e_fgo,          // the instruction in execute goes into it,
    input  wire [5:0]  e_frd,          // with this destination,
    input  wire        e_fs,           // and S too (DIVMOD)
    input  wire [35:0] pend,           // r0 .. r31, T, S, R, L
    input  wire        fp_en,          // a result
    input  wire [5:0]  fp_sel,
    input  wire [63:0] fp_data,

    output reg         e_valid,
    output wire [63:0] e_a,
    output wire [63:0] e_b,
    output wire        waits,          // an operand is not there yet (a load in stage 4)
    output wire        load_use,
    output wire        by_load,        // waits, for a load (perf.v)
    output wire        advance         // execute takes decode's instruction at the edge
);
    wire a_ld, b_ld, a_by, b_by;
    assign by_load  = a_by | b_by;
    assign waits    = a_ld | b_ld;
    assign load_use = e_valid & (waits | hold);
    // mem_hit is the latest signal of the processor: all else is worked out before it, for both cases
    wire go_hit  /* synthesis syn_keep = 1 */ = !(stall_hit  | load_use);
    wire go_miss /* synthesis syn_keep = 1 */ = !(stall_miss | load_use);
    assign advance  = mem_hit ? go_hit : go_miss;

    always @(posedge clk)
        if (reset | kill) e_valid <= 1'b0;
        else if (advance) e_valid <= d_valid & !flush;

    operand a (.clk(clk), .advance(advance), .mem_stall(mem_stall),
        .is_reg(d_a_use), .sel(d_a_sel), .data(d_a_data),
        .e_wen(e_valid & e_wen), .e_rd(e_rd), .e_load(e_load), .e2_wen(e_valid & e2_wen), .e2_sel(e2_sel),
        .x_wen(x_valid & x_wen), .x_rd(x_rd), .x_result(x_result),
        .x2_wen(x_valid & x2_wen), .x2_sel(x2_sel), .x2_data(x2_data),
        .w_data(w_data), .w2_data(w2_data),
        .e_fgo(e_valid & e_fgo), .e_frd(e_frd), .e_fs(e_fs), .pend(pend), .fp_en(fp_en), .fp_sel(fp_sel), .fp_data(fp_data), .value(e_a), .by_load(a_by), .waits(a_ld));

    operand b (.clk(clk), .advance(advance), .mem_stall(mem_stall),
        .is_reg(d_b_use), .sel(d_b_sel), .data(d_b_data),
        .e_wen(e_valid & e_wen), .e_rd(e_rd), .e_load(e_load), .e2_wen(e_valid & e2_wen), .e2_sel(e2_sel),
        .x_wen(x_valid & x_wen), .x_rd(x_rd), .x_result(x_result),
        .x2_wen(x_valid & x2_wen), .x2_sel(x2_sel), .x2_data(x2_data),
        .w_data(w_data), .w2_data(w2_data),
        .e_fgo(e_valid & e_fgo), .e_frd(e_frd), .e_fs(e_fs), .pend(pend), .fp_en(fp_en), .fp_sel(fp_sel), .fp_data(fp_data), .value(e_b), .by_load(b_by), .waits(b_ld));
endmodule

// operand: one operand of the instruction in execute.
module operand (
    input  wire        clk,
    input  wire        advance,
    input  wire        mem_stall,
    input  wire        is_reg,
    input  wire [5:0]  sel,
    input  wire [63:0] data,
    input  wire        e_wen,
    input  wire [5:0]  e_rd,
    input  wire        e_load,
    input  wire        e2_wen,
    input  wire [1:0]  e2_sel,
    input  wire        x_wen,
    input  wire [5:0]  x_rd,
    input  wire [63:0] x_result,
    input  wire        x2_wen,
    input  wire [1:0]  x2_sel,
    input  wire [63:0] x2_data,
    input  wire [63:0] w_data,
    input  wire [63:0] w2_data,
    input  wire        e_fgo,
    input  wire [5:0]  e_frd,
    input  wire        e_fs,
    input  wire [35:0] pend,
    input  wire        fp_en,
    input  wire [5:0]  fp_sel,
    input  wire [63:0] fp_data,
    output wire [63:0] value,
    output wire        by_load,
    output wire        waits           // it comes from a load that is in stage 4, or from the FPU
);
    localparam [4:0] VAL = 5'b00001, X = 5'b00010, X2 = 5'b00100, W = 5'b01000, W2 = 5'b10000;

    reg [63:0] val;
    reg [4:0]  from;
    reg        ld;                     // from X, and that is a load
    reg        late;                   // from the FPU, not there yet
    reg [5:0]  own;                    // the register
    initial begin from = VAL; ld = 1'b0; late = 1'b0; end

    wire hit_e  = is_reg & e_wen  & (sel == e_rd);
    wire hit_e2 = is_reg & e2_wen & (sel == {4'b1000, e2_sel});
    wire hit_x  = is_reg & x_wen  & (sel == x_rd);
    wire hit_x2 = is_reg & x2_wen & (sel == {4'b1000, x2_sel});

    assign value = ({64{from[0]}} & val)
                 | ({64{from[1]}} & x_result)
                 | ({64{from[2]}} & x2_data)
                 | ({64{from[3]}} & w_data)
                 | ({64{from[4]}} & w2_data);
    assign waits = ld | late;
    assign by_load = ld;
    wire comes = fp_en & (fp_sel == own);
    // (a wrong instruction may name a register outside the file: it waits for nothing)
    wire hit_f = is_reg & ((e_fgo & ((sel == e_frd) | (e_fs & (sel == 6'h21))))
                         | ((sel[5] ? (sel[4:2] == 3'd0) & pend[{4'b1000, sel[1:0]}] : pend[{1'b0, sel[4:0]}]) & !(fp_en & (fp_sel == sel))));

    always @(posedge clk)
        if (advance) begin
            val  <= data;
            from <= hit_e ? X : hit_e2 ? X2 : hit_x ? W : hit_x2 ? W2 : VAL;
            ld   <= hit_e & e_load;
            late <= hit_f;
            own  <= sel;
        end else if (late) begin
            val  <= fp_data;
            from <= VAL;
            late <= !comes;
        end else if (!ld) begin        // it is here: keep it
            val  <= value;
            from <= VAL;
        end else if (!mem_stall) begin // the load goes on into stage 5
            from <= W;
            ld   <= 1'b0;
        end
endmodule
