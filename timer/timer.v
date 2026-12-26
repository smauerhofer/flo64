// timer.v: four timers and TICKS, page 7000_2000 (timer.md). 32 bits each (LDRW, STRW), but TICKS has 64 (LDR):
//   0x10 n + 0x0 CTRL    0x4 PERIOD    0x8 COUNT    0xC FLAGS      0x40 TICKS
// What a program writes is taken in the tick of io_ready; what it reads is from the tick before.
module timer (
    input  wire         clk,
    input  wire         reset,
    input  wire         io_sel,
    input  wire         io_we,
    input  wire [1:0]   io_size,
    input  wire [11:0]  io_addr,
    input  wire [31:0]  io_wdata,
    output reg  [63:0]  io_rdata,
    output reg          io_ready,
    output wire [3:0]   irq
);
    wire         one = (io_size == 2'd2) & (io_addr[11:6] == 6'd0) & (io_addr[1:0] == 2'd0);
    reg  [15:0]  w;                         // a store into register {timer, reg}: 1 in the tick of io_ready
    wire [127:0] value;
    reg  [63:0]  ticks;
    genvar n;
    generate for (n = 0; n < 4; n = n + 1) begin : t
        timer_one one_ (.clk(clk), .reset(reset), .w(w[4 * n +: 4]), .reg_(io_addr[3:2]), .wdata(io_wdata),
            .rdata(value[32 * n +: 32]), .irq(irq[n]));
    end endgenerate
    always @(posedge clk) begin
        io_ready <= !reset & io_sel & !io_ready;
        w        <= {15'd0, !reset & io_sel & !io_ready & io_we & one} << io_addr[5:2];
        io_rdata <= one ? {32'd0, value[{io_addr[5:4], 5'd0} +: 32]} :
                    ((io_size == 2'd3) & (io_addr == 12'h040)) ? ticks : 64'd0;
        ticks    <= reset ? 64'd0 : ticks + 64'd1;
    end
endmodule

module timer_one (
    input  wire         clk,
    input  wire         reset,
    input  wire [3:0]   w,                  // a store into CTRL, PERIOD, COUNT, FLAGS
    input  wire [1:0]   reg_,               // the one that is read
    input  wire [31:0]  wdata,
    output wire [31:0]  rdata,
    output wire         irq
);
    reg          en, ie, oneshot, f, ovr;
    reg  [31:0]  period, count;
    wire         event_  = en & (count == 32'd0);
    wire         clear   = w[3];
    wire         clear_f = clear & wdata[0];
    assign irq   = f & ie;
    assign rdata = (reg_ == 2'd0) ? {29'd0, oneshot, ie, en} : (reg_ == 2'd1) ? period :
                   (reg_ == 2'd2) ? count : {30'd0, ovr, f};
    // one adder: PERIOD - 1, or COUNT - 1
    wire         w_period = w[1];
    wire [31:0]  less     = (w_period ? wdata : event_ ? period : count) - 32'd1;
    always @(posedge clk) begin
        if (w_period) begin period <= wdata; count <= less; end
        else if (w[2]) count <= wdata;
        else if (en & !(event_ & oneshot)) count <= less;
        if (w[0]) {oneshot, ie, en} <= wdata[2:0];            // wins over the end of a ONESHOT
        else if (event_ & oneshot) en <= 1'b0;
        f   <= event_ | (f & !clear_f);                                    // an event wins over a clear
        ovr <= (event_ & f & !clear_f) | (ovr & !(clear & wdata[1]));
        if (reset) begin
            {oneshot, ie, en} <= 3'd0; f <= 1'b0; ovr <= 1'b0; period <= 32'd0; count <= 32'd0;
        end
    end
endmodule
