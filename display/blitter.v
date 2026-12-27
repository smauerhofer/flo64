// blitter.v: the blitter of the flo64 computer, 7000_F000: its registers, the queue, when a command starts and ends. blitter.md.
//   blitwalk.v works out what a command touches, blitdraw.v draws it, blitport.v leads to the DDR3's clock.
//
//   A store to CMD puts the registers with it into the queue, or is answered with io_full (exception 14) if 16 are there. Before a command starts
//   everything the processor stored in the region before it is with the DDR3's controller: the D-cache says with old = 1 that it still holds
//   something from before the last access to a device, the DDR3 with mem_busy that it works for the processor. A tick without both is enough.
//   DONE comes when the controller has all that was written: every later read sees it.
module blitter #(
    parameter [31:0] ID = 32'd1
) (
    input  wire         clk,
    input  wire         reset,
    input  wire         io_sel,
    input  wire         io_we,
    input  wire [1:0]   io_size,
    input  wire [11:0]  io_addr,
    input  wire [31:0]  io_wdata,
    output reg  [31:0]  io_rdata,
    output reg          io_ready,
    output reg          io_full,
    output reg          irq,                // interrupt 7
    // ---- the write-through region, and what the processor stored there
    input  wire [29:12] wt_base, wt_mask,
    input  wire         wt_on,
    input  wire         old,
    input  wire         mem_busy,
    // ---- the picture (video.v): its line, and 1 for a tick when the vertical blank begins
    input  wire [11:0]  line,
    input  wire         blank,
    // ---- the DDR3's port (../ddr3/ddr3.v)
    input  wire         d_clk,
    output wire         b_sel,
    output wire         b_we,
    output wire [29:5]  b_addr,
    output wire [255:0] b_wdata,
    output wire [31:0]  b_bytes,
    input  wire         b_take,
    input  wire         b_valid,
    input  wire [255:0] b_data
);
    // ================================================================ the registers. A store counts in the tick of io_ready
    wire        ok = (io_size == 2'd2) & (io_addr[11:7] == 5'd0) & (io_addr[1:0] == 2'd0);
    wire        w  = io_sel & io_we & io_ready & ok;
    wire [4:0]  at = io_addr[6:2];
    reg         ie, eie, done, error;
    reg  [31:0] dbase, dstride, dxy, sbase, sstride, sxy, colour, colour2, key, xy2, cmin, cmax;
    reg  [23:0] size, ssize;
    reg  [7:0]  alpha, thick;
    reg  [11:0] sync_line;
    reg  [4:0]  qw = 0, qr = 0;
    wire [4:0]  waiting = qw - qr;
    wire        busy, finished, bad;
    wire        put_cmd = w & (at == 5'h1C) & !io_full;
    wire        abort   = w & (at == 5'h03) & io_wdata[31];
    wire        kill    = reset | abort;
    always @(posedge clk) begin
        io_ready <= !reset & io_sel & !io_ready;
        io_full  <= !reset & io_sel & !io_ready & io_we & ok & (at == 5'h1C) & waiting[4];
        io_rdata <= !ok ? 32'd0 : (at == 5'd0) ? ID : (at == 5'd1) ? {19'd0, 5'd16 - waiting, 3'd0, error, 1'b0, ie, done, busy} :
                    (at == 5'd3) ? {30'd0, eie, ie} : 32'd0;
        irq <= (done & ie) | (error & eie);
        if (w) case (at)
            5'h02: begin if (io_wdata[1]) done <= 1'b0; if (io_wdata[4]) error <= 1'b0; end
            5'h03: {eie, ie} <= io_wdata[1:0];
            5'h08: dbase   <= io_wdata;
            5'h09: dstride <= io_wdata;
            5'h0A: dxy     <= io_wdata;
            5'h0B: size    <= {io_wdata[27:16], io_wdata[11:0]};
            5'h0C: sbase   <= io_wdata;
            5'h0D: sstride <= io_wdata;
            5'h0E: sxy     <= io_wdata;
            5'h0F: ssize   <= {io_wdata[27:16], io_wdata[11:0]};
            5'h10: colour  <= io_wdata;
            5'h11: colour2 <= io_wdata;
            5'h12: key     <= io_wdata;
            5'h13: alpha   <= io_wdata[7:0];
            5'h14: xy2     <= io_wdata;
            5'h15: thick   <= io_wdata[7:0];
            5'h18: cmin    <= io_wdata;
            5'h19: cmax    <= io_wdata;
            5'h1A: sync_line <= io_wdata[11:0];
            default: ;
        endcase
        if (finished) done  <= 1'b1;
        if (bad)      error <= 1'b1;
        if (reset) begin
            {ie, eie, done, error, irq} <= 5'd0; alpha <= 8'd255; thick <= 8'd1;
            {dbase, dstride, dxy, sbase, sstride, sxy, colour, colour2, key, xy2, cmin, cmax, size, ssize, sync_line} <= 444'd0;
        end
    end

    // ================================================================ the queue
    localparam W = 476;
    reg  [W-1:0] queue [0:15] /* synthesis syn_ramstyle = "distributed_ram" */;
    reg  [W-1:0] c;                         // the command that is being drawn
    wire         take;
    always @(posedge clk) begin
        if (put_cmd) queue[qw[3:0]] <= {dbase, dstride, dxy, sbase, sstride, sxy, colour, colour2, key, xy2, cmin, cmax, size, ssize, alpha, thick, sync_line, io_wdata[15:0]};
        if (put_cmd) qw <= qw + 1'b1;
        if (take) begin c <= queue[qr[3:0]]; qr <= qr + 1'b1; end
        if (kill) begin qw <= 5'd0; qr <= 5'd0; end
    end
    wire [31:0]  c_dbase, c_dstride, c_dxy, c_sbase, c_sstride, c_sxy, c_colour, c_colour2, c_key, c_xy2, c_cmin, c_cmax;
    wire [23:0]  c_size, c_ssize;
    wire [7:0]   c_alpha, c_thick;
    wire [11:0]  c_line;
    wire [15:0]  c_cmd;
    assign {c_dbase, c_dstride, c_dxy, c_sbase, c_sstride, c_sxy, c_colour, c_colour2, c_key, c_xy2, c_cmin, c_cmax, c_size, c_ssize, c_alpha, c_thick, c_line, c_cmd} = c;

    // ================================================================ one command after the other
    localparam [2:0] IDLE = 0, SYNC = 1, RUN = 2, LAST = 3, DRAIN = 4;
    reg  [2:0]   state = DRAIN;
    reg          stale = 0;                 // the processor's stores may still be on their way
    reg          turned;                    // the blank has begun
    reg  [4:0]   asked = 0;                 // lines that are to come, or wait in blitport.v
    wire         ended, ask, get, have, put, st, st_ok, pop_s, pop_d, exec, whole, fin, sel_lo, sel_hi;
    wire [29:5]  ask_addr, put_addr, to;
    wire [255:0] put_data, came;
    wire [31:0]  put_bytes;
    wire [4:0]   shift, lo, hi, used, coming;
    wire [2:0]   sbit;
    wire [1:0]   pos;
    wire         now   = (c_cmd[14:13] == 2'd0) | ((c_cmd[14:13] == 2'd1) ? turned : (line == c_line));
    // room for a line to be asked for: from a register, as the way on through blitwalk.v is long. It is a tick old: one more order may
    // be there by then, one more line coming, and one more asked for. So there are 2 places less than blitport.v has for blitdraw.v
    reg          roomy = 0;
    always @(posedge clk) roomy <= (asked < 5'd15) & (used + coming < 5'd12);
    wire         start = (state == SYNC) & now & !stale;
    wire         out   = (state == DRAIN) & have;           // nobody wants it any more
    assign       take     = (state == IDLE) & (qw != qr);
    assign       busy     = (state != IDLE) | (qw != qr);
    assign       finished = (state == LAST) & (used == 5'd0) & !put;
    always @(posedge clk) begin
        stale  <= put_cmd | (stale & (old | mem_busy));
        turned <= (state == SYNC) & (turned | blank);
        asked  <= asked + ask - (get | out);
        case (state)
            IDLE:    if (qw != qr) state <= SYNC;
            SYNC:    if (start) state <= RUN;
            RUN:     if (ended) state <= (c_cmd[15] | (qw == qr)) ? LAST : IDLE;
            LAST:    if (finished) state <= IDLE;
            default: if ((asked == 5'd0) & (used == 5'd0) & !put) state <= IDLE;       // what was drawn is written
        endcase
        if (kill) state <= DRAIN;
        if (reset) stale <= 1'b0;
    end

    blitwalk walk (
        .clk(clk), .kill(kill), .start(start), .error(bad), .op(c_cmd[3:0]), .fmt(c_cmd[5:4]), .clip(c_cmd[10]),
        .dbase(c_dbase), .dstride(c_dstride), .sbase(c_sbase), .sstride(c_sstride), .dx(c_dxy[15:0]), .dy(c_dxy[31:16]), .sx(c_sxy[15:0]), .sy(c_sxy[31:16]),
        .x2(c_xy2[15:0]), .y2(c_xy2[31:16]), .cx0(c_cmin[15:0]), .cy0(c_cmin[31:16]), .cx1(c_cmax[15:0]), .cy1(c_cmax[31:16]),
        .w(c_size[11:0]), .h(c_size[23:12]), .sw(c_ssize[11:0]), .sh(c_ssize[23:12]), .thick(c_thick),
        .wt_base(wt_base), .wt_mask(wt_mask), .wt_on(wt_on),
        .ask(ask), .ask_addr(ask_addr), .ask_ok(roomy & !put),
        .st(st), .st_ok(st_ok), .pop_s(pop_s), .pop_d(pop_d), .exec(exec), .whole(whole), .fin(fin), .sel_lo(sel_lo), .sel_hi(sel_hi),
        .shift(shift), .lo(lo), .hi(hi), .sbit(sbit), .pos(pos), .to(to));
    blitdraw draw (
        .clk(clk), .kill(kill), .op(c_cmd[3:0]), .fmt(c_cmd[5:4]), .rop(c_cmd[9:6]), .see_through(c_cmd[11]), .keyed(c_cmd[12]),
        .colour(c_colour), .colour2(c_colour2), .key(c_key), .alpha(c_alpha),
        .st(st), .st_ok(st_ok), .pop_s(pop_s), .pop_d(pop_d), .exec(exec), .whole(whole), .fin(fin), .sel_lo(sel_lo), .sel_hi(sel_hi),
        .shift(shift), .lo(lo), .hi(hi), .sbit(sbit), .pos(pos), .to(to), .ended(ended),
        .have(have), .line(came), .get(get), .used(used), .coming(coming),
        .put(put), .put_addr(put_addr), .put_data(put_data), .put_bytes(put_bytes));
    blitport port (
        .clk(clk), .put(put | ask), .we(put), .addr(put ? put_addr : ask_addr), .data(put_data), .bytes(put_bytes), .used(used),
        .have(have), .line(came), .get(get | out),
        .d_clk(d_clk), .b_sel(b_sel), .b_we(b_we), .b_addr(b_addr), .b_wdata(b_wdata), .b_bytes(b_bytes), .b_take(b_take),
        .b_valid(b_valid), .b_data(b_data));
endmodule
