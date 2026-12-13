// extint.v: four interrupt inputs of the flo64 computer, on the pins of the board's
// LED0 .. LED3 (15 .. 18), given up for them:
//
//   input 0  pin 15 (LED0's)   line 7 of the interrupt controller, vector 23
//   input 1  pin 16 (LED1's)   line 9, vector 25
//   input 2  pin 17 (LED2's)   line 11, vector 27
//   input 3  pin 18 (LED3's)   line 13, vector 29
//
// The pins: 3.3 V only (LVCMOS33, the bank of the SDRAM). The board's LED and its
// resistor still go from 3V3 to the pin: alone they hold it at about 1.5 V, so an
// input needs a source that drives it both ways, or a pull-up (top.cst turns the
// chip's weak one on; add 4.7 k to 3V3 for an open-drain source). The LED lights while
// the input is low: the source sinks its few mA.
//
// Each input goes through two flip-flops (the pins are not on clk), and, with its
// FILTER bit in CTRL, through a debounce for switches and buttons: it is sampled every
// 2^DEBOUNCE ticks (12.5 ms at 42 MHz, one counter for all four), and a change counts
// when two samples in a row agree (after 12.5 .. 25 ms). A bounce shorter than 12.5 ms
// is not seen.
//
// ---------------------------------------------------------------- the registers
//   io_addr[4:2]  (0xFFFF_0A00 + 4 * that)
//     0  PINS    read: bits 3..0 the inputs now (after the filter): 1 high, 0 low
//     1  FLAGS   read: bits 3..0 F: input k's event since F was cleared.
//                write: a 1 in bit k clears F k; a 0 leaves it. An event in the same
//                tick wins over the clear.
//     2  CTRL    4 bits for each input, input k in bits 4k+3 .. 4k:
//                  bit 4k     EN      1: F k interrupts (irq k = F k & EN k, a level).
//                                     F k records the events with EN 0 too (polling)
//                  bit 4k+1   LEVEL   0: an edge sets F k (it stays until cleared)
//                                     1: a level: F k is 1 while the input is at it
//                                        (a clear does nothing then)
//                  bit 4k+2   POL     with LEVEL 0: 0 a falling edge, 1 a rising edge
//                                     with LEVEL 1: 0 while low,      1 while high
//                  bit 4k+3   FILTER  1: debounced (two samples 2^DEBOUNCE ticks apart)
//                bits 31..16 read 0
//   the others read 0; CTRL takes io_be[1:0], FLAGS io_be[0]
//
//   After reset: CTRL 0 (no irq, falling edges, no filter); F starts 0.
//
// A handler: write a 1 to its bit of FLAGS (after the cause is served; in mode 3 the
// source must let go first), then EOI, RTI.
//
// The cache's handshake, as the timers (../timer/timer.v): io_sel and the rest are
// held until io_ready; io_ready is a register, so an access takes two ticks; a write
// takes effect in the first.

// ---------------------------------------------------------------- flo64
// flo64: flo32's extint.v, unchanged. It keeps the 32-bit I/O port behind the I/O
// decoder and ../computer/io64.v (a cell access is two word accesses, low word first).
// The addresses are flo32's offsets in the I/O range, 0xFFFF_FFFF_FFFF_0000 on.

module extint #(
    parameter DEBOUNCE = 19            // 2^DEBOUNCE ticks: 12.5 ms at 42 MHz
) (
    input  wire        clk,
    input  wire        reset,          // synchronous, active high

    input  wire        io_sel,
    input  wire        io_we,
    input  wire [3:0]  io_be,
    input  wire [4:2]  io_addr,
    input  wire [31:0] io_wdata,
    output reg  [31:0] io_rdata,
    output reg         io_ready,

    input  wire [3:0]  pins,           // the four inputs, as they are on the pins
    output wire [3:0]  irq             // irq k: F k & IE k (lines 7, 9, 11, 13)
);
    // ================================================================ the pins
    // In a simulation without anything on them they float (z): the pull-up makes 1.
`ifdef FLO32_SIM
    wire [3:0] pin = {pins[3] !== 1'b0, pins[2] !== 1'b0, pins[1] !== 1'b0, pins[0] !== 1'b0};
`else
    wire [3:0] pin = pins;
`endif

    reg  [3:0] s0 = 4'hF, s1 = 4'hF;   // two flip-flops on clk
    always @(posedge clk) begin
        s0 <= pin;
        s1 <= s0;
    end

    // ================================================================ the registers
    wire       we = io_sel & io_we & !io_ready;   // once, in the first tick
    reg  [15:0] ctrl;                  // per input k: bits 4k+3 .. 4k FILTER POL LEVEL EN
    reg  [DEBOUNCE-1:0] pre = 0;       // the debounce's sampling: tick every 2^DEBOUNCE
    wire       tick = &pre;
    wire [3:0] val;                    // the inputs after the filter
    wire [3:0] f;                      // the flags

    always @(posedge clk)
        if (reset) io_ready <= 1'b0;
        else       io_ready <= io_sel & !io_ready;

    always @*
        case (io_addr)
            3'd0:    io_rdata = {28'h0, val};
            3'd1:    io_rdata = {28'h0, f};
            3'd2:    io_rdata = {16'h0, ctrl};
            default: io_rdata = 32'h0;
        endcase

    assign irq = f & {ctrl[12], ctrl[8], ctrl[4], ctrl[0]};

    always @(posedge clk)
        if (reset) pre <= 0;
        else       pre <= pre + 1'b1;

    // ================================================================ each input
    genvar k;
    generate
        for (k = 0; k < 4; k = k + 1) begin : input_k
            reg  smp = 1'b1;               // the last sample (FILTER)
            reg  v = 1'b1;                 // the input after the filter
            reg  last = 1'b1;              // v a tick ago: the edges
            reg  fk = 1'b0;                // its flag
            wire level  = ctrl[4*k+1];
            wire pol    = ctrl[4*k+2];
            wire filt   = ctrl[4*k+3];
            wire edge_k = pol ? (!last & v) : (last & !v);    // rising : falling
            wire at     = pol ? v : !v;                       // high : low
            wire clr    = we & io_be[0] & (io_addr == 3'd1) & io_wdata[k];

            assign val[k] = v;
            assign f[k]   = fk;

            always @(posedge clk)
                if (reset) begin
                    smp    <= s1[k];
                    v      <= s1[k];
                    last   <= s1[k];
                    fk     <= 1'b0;
                end else begin
                    // the filter: at each tick a sample; two in a row the same, v
                    // takes it. Without it v follows s1
                    if (!filt)
                        v <= s1[k];
                    else if (tick) begin
                        smp <= s1[k];
                        if (s1[k] == smp) v <= s1[k];
                    end
                    last <= v;
                    fk   <= level ? at : ((fk & !clr) | edge_k);
                end
        end
    endgenerate

    always @(posedge clk)
        if (reset) ctrl <= 16'h0000;
        else if (we && io_addr == 3'd2) begin
            if (io_be[0]) ctrl[7:0]  <= io_wdata[7:0];
            if (io_be[1]) ctrl[15:8] <= io_wdata[15:8];
        end
endmodule
