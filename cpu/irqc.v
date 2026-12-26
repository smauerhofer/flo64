// irqc.v: the interrupt controller, page 7000_1000 (irqc.md). 64 bits each, LDR and STR only:
//   0x00 IRQ_FLAGS    0x08 IRQ_ENABLE   0x10 IRQ_EDGE   0x18 IRQ_SET
//   0x20 IRQ_NUMBER   0x28 IRQ_ON       0x30 IRQ_OFF
// What a program writes is taken in the tick of io_ready.
//
// Two steps of registers lie between a line and the processor:
//   tick 0   a line changes, or IRQ_ENABLE, or a flag that is kept
//   tick 1   asks                the flags that are enabled
//   tick 2   irq, irq_num        the lowest of them, compared with LEVEL
// So irq can be 1 for two ticks after the device was served. As only an access to a device can serve one,
// irq_live is 0 for these two ticks. The processor then does not take the interrupt; it asks again at
// once, and by then irq is right. LEVEL is a tick late, too: it changes when an interrupt is taken, which
// clears E, and no SETE of the handler gets to execute as early as that.
module irqc (
    input  wire         clk,
    input  wire         reset,
    input  wire [63:0]  lines,              // the devices: 1 while one asks. 62, 63 are not used
    // ---- the processor
    input  wire [6:0]   level,              // ST bits 12..6
    output reg          irq,
    output reg  [5:0]   irq_num,
    output reg          irq_live,
    input  wire         io_busy,            // an access to any device is under way
    // ---- the registers
    input  wire         io_sel,
    input  wire         io_we,
    input  wire [1:0]   io_size,
    input  wire [11:0]  io_addr,
    input  wire [63:0]  io_wdata,
    output reg  [63:0]  io_rdata,
    output reg          io_ready
);
    reg  [63:0] enable;
    reg  [49:32] edge_, kept, old;
    reg  [63:62] sw;
    wire [63:0] flags = {sw, lines[61:50], (edge_ & kept) | (~edge_ & lines[49:32]), lines[31:0]};

    // ================================================================ the registers
    wire        good = (io_size == 2'd3) & (io_addr[11:6] == 6'd0) & (io_addr[2:0] == 3'd0);
    wire        w    = io_sel & io_we & io_ready & good;
    wire [2:0]  reg_ = io_addr[5:3];
    wire        w_flags = w & (reg_ == 3'd0), w_set = w & (reg_ == 3'd3);
    reg         any;
    reg  [5:0]  low;
    always @(posedge clk) begin
        io_ready <= !reset & io_sel & !io_ready;
        io_rdata <= 64'd0;
        if (good)
            case (reg_)
                3'd0:    io_rdata <= flags;
                3'd1:    io_rdata <= enable;
                3'd2:    io_rdata <= {14'd0, edge_, 32'd0};
                3'd4:    io_rdata <= {57'd0, !any, low & {6{any}}};
                default: ;
            endcase
        old  <= lines[49:32];
        kept <= (kept & ~(io_wdata[49:32] & {18{w_flags}})) | (lines[49:32] & ~old);        // an edge wins
        sw <= (sw & ~(io_wdata[63:62] & {2{w_flags}})) | (io_wdata[63:62] & {2{w_set}});
        if (w)
            case (reg_)
                3'd1:    enable <= io_wdata;
                3'd2:    edge_  <= io_wdata[49:32];
                3'd5:    enable <= enable | io_wdata;
                3'd6:    enable <= enable & ~io_wdata;
                default: ;
            endcase
        if (reset) begin enable <= 64'd0; edge_ <= 18'd0; kept <= 18'd0; sw <= 2'd0; end
    end

    // ================================================================ the most urgent one
    reg  [63:0] asks;
    // the lowest 1 of 8 bits
    function [2:0] first(input [7:0] v);
        first = v[0] ? 3'd0 : v[1] ? 3'd1 : v[2] ? 3'd2 : v[3] ? 3'd3 : v[4] ? 3'd4 : v[5] ? 3'd5 : v[6] ? 3'd6 : 3'd7;
    endfunction
    wire [7:0]  group = {|asks[63:56], |asks[55:48], |asks[47:40], |asks[39:32], |asks[31:24], |asks[23:16], |asks[15:8], |asks[7:0]};
    wire [2:0]  g     = first(group);
    wire [5:0]  k     = {g, first(asks[{g, 3'd0} +: 8])};
    wire [6:0]  sum   = {1'b0, k} + level;                  // 64 - k > LEVEL
    reg         busy;
    always @(posedge clk) begin
        asks     <= flags & enable;
        any      <= |group;
        low      <= k;
        irq      <= |group & !sum[6];
        irq_num  <= k;
        busy     <= io_busy;
        irq_live <= !io_busy & !busy;
        if (reset) begin asks <= 64'd0; any <= 1'b0; irq <= 1'b0; irq_live <= 1'b0; end
    end
endmodule
