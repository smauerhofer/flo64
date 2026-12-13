// iodec.v: the I/O decoder of the flo64 computer. The memory system's I/O port
// (stage4/memsys.v: io_*, the range 0xFFFF_0000 - 0xFFFF_FFFF, io_addr = bits 15..0)
// goes to the device its address picks:
//
// flo64: flo32's iodec.v, unchanged. It sits behind io64.v, which turns the memory
// system's 64-bit I/O port into this 32-bit one (a cell access: two word accesses, low
// word first), so every flo32 device fits as it is. The addresses below are the low 32
// bits: to a flo64 program 0xFFFF_xxxx is 0xFFFF_FFFF_FFFF_xxxx (canonical addresses,
// ../cpu/isa.md). The interrupt controller (irqc.v) and the board's registers (TICKS,
// the buttons) are inside.
//
// The map (2026-12-11, untangled: every memory in one piece, no banks):
//
//   0xFFFF_0000 - 0xFFFF_0FFF   the devices' registers, 256 bytes each
//   0xFFFF_1000 - 0xFFFF_1FFF   Ethernet's two windows
//   0xFFFF_2000 - 0xFFFF_2FFF   the sound's sample memory (4 KB, both banks)
//   0xFFFF_4000 - 0xFFFF_DFFF   the video unit: sprite patterns, fonts 0 .. 7,
//                               registers, mode RAM
//   0xFFFF_3000 - 0xFFFF_3FFF   free
//   0xFFFF_E000 - 0xFFFF_FFFF   free
//
//   0xFFFF_0000 - 0xFFFF_00FF   the serial port (../uart/uart.v): +0 DATA, +4 STATUS,
//                               +8 DIV, +12 CTRL
//   0xFFFF_0100 - 0xFFFF_01FF   the second serial port (../uart/uart.v, uart1: RX pin
//                               20, TX pin 26): +0 DATA, +4 STATUS, +8 DIV, +12 CTRL
//   0xFFFF_0200 - 0xFFFF_02FF   the board, here:
//                               +0          reads 0 (the LEDs' register is gone)
//                               +4 BUTTONS  read: bit 0 S1, bit 1 S2 (1 = pressed)
//                               +8 TICKS    read: the ticks of the processor's clock
//                                           since reset (counts on, 32 bits)
//                               +12 CTRL    what the buttons do (see "the buttons" below)
//   0xFFFF_0300 - 0xFFFF_03FF   the sound (../audio/audio.v): +0 DATA, +4 STATUS,
//                               +8 CTRL, +12 DIV, +16 TONE, +20 LEN, +24 BSTATUS,
//                               +28 BLEN, +32 READY
//   0xFFFF_0400 - 0xFFFF_04FF   the interrupt controller (../cpu/irqc.v): +0 PENDING,
//                               +4 MASK, +8 NUMBER, +12 ISR / EOI. Its lines (line k
//                               is vector 16 + k; the lower, the more urgent):
//                                 0  the display's line interrupt
//                                 1  the display's frame interrupt
//                                 2  the sound
//                                 3  timer 0, the fast one
//                                 4  Ethernet
//                                 5  free (vector 21)
//                                 6  the serial port (USB-C)
//                                 7  interrupt input 0 (pin 15, ../extint/extint.v)
//                                 8  the second serial port (pins 20, 26)
//                                 9  interrupt input 1 (pin 16)
//                                 10 the keyboard and the mouse
//                                 11 interrupt input 2 (pin 17)
//                                 12 timer 1, the slow one
//                                 13 interrupt input 3 (pin 18)
//                                 14 the buttons (made here, see below)
//                                 15 the real-time clock: SQW fell (../rtc/i2c.v)
//                               Ordered by how long a device can wait: the display's
//                               line a few us, the RTC a second.
//   0xFFFF_0500 - 0xFFFF_05FF   the SPI flash (the board's, which also holds the FPGA's
//                               bitstream; ../sdcard/sdcard.v a second time): +0 DATA,
//                               +4 DATA32, +8 CTRL, +12 DATA32LE
//   0xFFFF_0600 - 0xFFFF_06FF   the keyboard and the mouse (../keyboard/keyboard.v):
//                               +0 STATUS, +4 KEYS0, +8 KEYS1, +12 MOUSE, +16 BUTTONS,
//                               +20 LEDS, +24 CTRL
//   0xFFFF_0700 - 0xFFFF_07FF   the two timers (../timer/timer.v): +0 T0CTRL,
//                               +4 T0PERIOD, +8 T0COUNT, +16 T1CTRL, +20 T1PERIOD,
//                               +24 T1COUNT, +32 FREQ
//   0xFFFF_0800 - 0xFFFF_08FF   Ethernet (../net/eth.v): +0 CTRL, +4 STATUS,
//                               +8 RXNEXT, +12 TXGO, +16 MACHI, +20 MACLO, +24 MDIO,
//                               +28 RXDROP, +32 RXBAD
//   0xFFFF_0900 - 0xFFFF_09FF   the real-time clock's I2C bus (../rtc/i2c.v): +0 CMD,
//                               +4 STATUS, +8 DIV, +12 SECS, +16 CTRL (SECIE)
//   0xFFFF_0A00 - 0xFFFF_0AFF   the four interrupt inputs (../extint/extint.v): +0 PINS,
//                               +4 FLAGS, +8 CTRL (per input: EN, LEVEL, POL, FILTER)
//   0xFFFF_0B00 - 0xFFFF_0BFF   the microSD card (../sdcard/sdcard.v): +0 DATA,
//                               +4 DATA32, +8 CTRL, +12 DATA32LE
//   0xFFFF_1000 - 0xFFFF_17FF   Ethernet's receive window: the oldest frame kept
//   0xFFFF_1800 - 0xFFFF_1FFF   Ethernet's send window: the frame to send next
//   0xFFFF_2000 - 0xFFFF_2FFF   the sound's sample memory (../audio/audio.v), write
//                               only, 512 samples a bank: stereo one pair a word,
//                               bank 0 at 0x2000, bank 1 at 0x2800; mono two samples
//                               a word, bank 0 at 0x2000, bank 1 at 0x2400
//   0xFFFF_4000 - 0xFFFF_DFFF   the video unit (../display/video.v), whose own
//                               addresses (18 bits) are mapped so:
//                               0xFFFF_4000 - 0x7FFF  sprite patterns video 0x34000 - 0x37FFF
//                               0xFFFF_8000 - 0xBFFF  fonts 0 .. 7  video 0x20000 - 0x23FFF
//                                   (font f at 0xFFFF_8000 + 2048 f)
//                               0xFFFF_C000 - 0xCFFF  registers     video 0x30000 - 0x30FFF
//                                   (0xC020 text_base, 0xC024 pixel_base,
//                                    0xC040 - 0xC04F the sprites' registers,
//                                    0xC400 - 0xC7FF the palette,
//                                    0xC800 - 0xC8FF the sprite table)
//                               0xFFFF_D000 - 0xDFFF  mode RAM      video 0x31000 - 0x31FFF
//   anything else               reads 0, writes are ignored
//
// The handshake is the cache's (see stage4/membus.v): io_sel and the rest are held
// until io_ready is 1. Each device answers on its own; the decoder routes io_sel to it
// and its answer back. The board's registers and the addresses with nothing there
// answer in the tick after io_sel.
//
// The answer goes back one tick late, through two registers (done, and the read
// data): when a device says ready, done is 1 in the next tick, and that tick ends the
// access for the processor (io_ready, io_rdata). In it the device no longer sees its
// sel, so it does not take the access twice. An access takes one tick more than the
// device needs, but the device's ready no longer runs through the bus and the
// pipeline's stall in the same tick: that path set the processor's clock (35 - 41
// MHz place-and-route, below its 42 MHz).
//
// ---------------------------------------------------------------- the buttons
//   0xFFFF_020C  CTRL
//     bit 0  S1INT  0: S1 is the hardware reset (after reset). Held, it resets the
//                      whole computer (top.v), whatever the other bits say: there is
//                      no way to switch it off but to set S1INT.
//                   1: S1 is a button that can interrupt (S1IE); it resets nothing.
//                      Only a reset of the FPGA (power, a new bitstream) brings
//                      S1 back as the reset then.
//     bit 1  S1IE   S1 interrupts when pressed. Only with S1INT = 1: written with
//                   S1INT = 0 it stays 0 (it is taken from the same write as S1INT).
//     bit 2  S2IE   S2 interrupts when pressed.
//     bit 8  S1F    read: S1 was pressed (with S1INT = 1) since S1F was cleared.
//     bit 9  S2F    read: S2 was pressed since S2F was cleared.
//                   write: a 1 in bit 8 or 9 clears S1F or S2F; a 0 leaves it.
//   After reset: 0. S1 is the reset, no interrupts, no flags.
//
//   A press is counted when the button has been down for 2^DEBOUNCE ticks in a row
//   (12.5 ms at 42 MHz), so a bouncing contact sets its flag once. The flags are set
//   whatever S1IE and S2IE say: clear them before enabling an interrupt, or an old
//   press interrupts at once. BUTTONS (+4) still shows the buttons as they are, not
//   debounced.
//
//   The buttons' irq, line 14 of the interrupt controller (vector 30):
//     (S1F & S1IE) | (S2F & S2IE)
//   The handler reads CTRL, writes back a 1 for each flag it served, then EOI.

module iodec #(
    parameter DEBOUNCE = 19            // a press: 2^DEBOUNCE ticks down (12.5 ms at 42 MHz)
) (
    input  wire        clk,
    input  wire        reset,          // synchronous, active high

    // ---- from the memory system
    input  wire        io_sel,
    input  wire        io_we,
    input  wire [3:0]  io_be,
    input  wire [15:0] io_addr,
    input  wire [31:0] io_wdata,
    output reg  [31:0] io_rdata,       // registered: see "the answer" below
    output reg         io_ready,

    // ---- the serial port
    output wire        uart_sel,
    input  wire [31:0] uart_rdata,
    input  wire        uart_ready,

    // ---- the second serial port
    output wire        uart1_sel,
    input  wire [31:0] uart1_rdata,
    input  wire        uart1_ready,

    // ---- the microSD card
    output wire        sd_sel,
    input  wire [31:0] sd_rdata,
    input  wire        sd_ready,

    // ---- the SPI flash
    output wire        flash_sel,
    input  wire [31:0] flash_rdata,
    input  wire        flash_ready,

    // ---- the keyboard and the mouse
    output wire        kbd_sel,
    input  wire [31:0] kbd_rdata,
    input  wire        kbd_ready,

    // ---- the timers
    output wire        timer_sel,
    input  wire [31:0] timer_rdata,
    input  wire        timer_ready,

    // ---- the real-time clock's I2C bus
    output wire        i2c_sel,
    input  wire [31:0] i2c_rdata,
    input  wire        i2c_ready,

    // ---- the interrupt inputs
    output wire        ext_sel,
    input  wire [31:0] ext_rdata,
    input  wire        ext_ready,

    // ---- the sound
    output wire        audio_sel,
    output wire [13:0] audio_addr,     // bit 13: the sample memory
    input  wire [31:0] audio_rdata,
    input  wire        audio_ready,

    // ---- Ethernet
    output wire        eth_sel,
    output wire [12:0] eth_addr,       // bit 12: the windows
    input  wire [31:0] eth_rdata,
    input  wire        eth_ready,

    // ---- the video unit
    output wire        vid_sel,
    output wire [17:0] vid_addr,
    input  wire [31:0] vid_rdata,
    input  wire        vid_ready,

    // ---- the board
    input  wire [1:0]  buttons,        // 1 = pressed (already on clk)
    output wire        s1_reset,       // 1: S1 is the reset (CTRL.S1INT = 0), to top.v
    // ---- the interrupt controller
    input  wire [15:0] irq_lines,      // the devices' irq (see above); line 14 is ours
    output wire        irq,            // to the processor
    output wire [7:0]  irq_num,
    input  wire        irq_ack,        // from the processor: it takes vector irq_ack_num
    input  wire [7:0]  irq_ack_num
);
    // ================================================================ which device
    // sel: io_sel, but not in the tick that ends the access (done, see the answer)
    reg  done;
    wire sel = io_sel & ~done;
    wire is_uart  = (io_addr[15:8] == 8'h00);
    wire is_uart1 = (io_addr[15:8] == 8'h01);
    wire is_sd    = (io_addr[15:8] == 8'h0B);
    wire is_flash = (io_addr[15:8] == 8'h05);
    wire is_kbd   = (io_addr[15:8] == 8'h06);
    wire is_timer = (io_addr[15:8] == 8'h07);
    wire is_i2c   = (io_addr[15:8] == 8'h09);
    wire is_ext   = (io_addr[15:8] == 8'h0A);
    wire is_irqc  = (io_addr[15:8] == 8'h04);
    wire is_board = (io_addr[15:8] == 8'h02) | is_irqc;   // answered here
    wire is_amem  = (io_addr[15:12] == 4'h2);         // 0x2000 - 0x2FFF
    wire is_audio = (io_addr[15:8] == 8'h03) | is_amem;
    wire is_font  = (io_addr[15:14] == 2'b10);        // 0x8000 - 0xBFFF: fonts 0 .. 7
    wire is_regs  = (io_addr[15:12] == 4'hC);
    wire is_modes = (io_addr[15:12] == 4'hD);
    wire is_spat  = (io_addr[15:14] == 2'b01);        // 0x4000 - 0x7FFF
    wire is_vid   = is_font | is_regs | is_modes | is_spat;
    wire is_ewin  = (io_addr[15:12] == 4'h1);         // 0x1000 - 0x1FFF
    wire is_eth   = (io_addr[15:8] == 8'h08) | is_ewin;
    wire is_none  = !(is_uart | is_uart1 | is_sd | is_flash | is_kbd | is_timer | is_board | is_audio | is_vid | is_eth | is_i2c | is_ext);

    assign uart_sel = sel & is_uart;
    assign uart1_sel = sel & is_uart1;
    assign sd_sel   = sel & is_sd;
    assign flash_sel = sel & is_flash;
    assign kbd_sel  = sel & is_kbd;
    assign timer_sel = sel & is_timer;
    assign i2c_sel  = sel & is_i2c;
    assign ext_sel  = sel & is_ext;
    assign audio_sel = sel & is_audio;
    assign audio_addr = is_amem ? {2'b10, io_addr[11:0]} : {6'b000000, io_addr[7:0]};
    assign eth_sel  = sel & is_eth;
    assign eth_addr = is_ewin ? {1'b1, io_addr[11:0]} : {5'b00000, io_addr[7:0]};
    assign vid_sel  = sel & is_vid;
    assign vid_addr = is_font ? {4'b1000, io_addr[13:0]} :
                      is_regs ? {6'b110000, io_addr[11:0]} :
                      is_spat ? {4'b1101,   io_addr[13:0]} :
                                {6'b110001, io_addr[11:0]};

    // ================================================================ the interrupt controller
    // A write goes to it once: in the first tick of the access (here_ready follows).
    wire [31:0] irqc_rdata;
    wire        here_ready_w;
    wire        btn_irq;
    wire [15:0] lines = {irq_lines[15], btn_irq, irq_lines[13:0]};
    irqc controller (
        .clk(clk), .reset(reset), .lines(lines),
        .irq(irq), .irq_num(irq_num), .ack(irq_ack), .ack_num(irq_ack_num),
        .io_sel(sel & is_irqc & !here_ready_w), .io_we(io_we), .io_be(io_be),
        .io_addr(io_addr[3:2]), .io_wdata(io_wdata), .io_rdata(irqc_rdata)
    );

    // ================================================================ the board
    reg  [31:0] ticks;
    reg         here_ready;            // the board's registers, and nothing: a tick
    assign here_ready_w = here_ready;
    wire        here_sel = sel & (is_board | is_none);
    wire        board_we = here_sel & !here_ready & io_we & (io_addr[15:8] == 8'h02);

    // ---- the buttons: CTRL, and a press of each, debounced
    reg         s1int, s1ie, s2ie;     // CTRL bits 0, 1, 2
    reg  [1:0]  flag;                  // CTRL bits 9, 8: S2F, S1F
    reg  [1:0]  down;                  // the buttons, debounced
    reg  [DEBOUNCE-1:0] stable0, stable1;  // ticks each has differed from down
    wire [1:0]  settle = {&stable1, &stable0};
    wire [1:0]  press  = settle & buttons & ~down;     // down for 2^DEBOUNCE ticks: a press
    wire        ctrl_we = board_we & (io_addr[7:2] == 6'd3);

    assign s1_reset = !s1int;
    assign btn_irq  = (flag[0] & s1ie) | (flag[1] & s2ie);

    always @(posedge clk) begin
        if (reset) begin
            ticks      <= 32'h0;
            here_ready <= 1'b0;
            s1int      <= 1'b0;
            s1ie       <= 1'b0;
            s2ie       <= 1'b0;
            flag       <= 2'b00;
            down       <= 2'b00;
            stable0    <= 0;
            stable1    <= 0;
        end else begin
            ticks      <= ticks + 32'd1;
            here_ready <= here_sel & !here_ready;

            // debounce: count while a button differs from down, take it when it has
            // differed long enough, start again from 0 when it agrees
            stable0 <= (buttons[0] == down[0] || settle[0]) ? 0 : stable0 + 1'b1;
            stable1 <= (buttons[1] == down[1] || settle[1]) ? 0 : stable1 + 1'b1;
            if (settle[0]) down[0] <= buttons[0];
            if (settle[1]) down[1] <= buttons[1];

            // CTRL: the mode and the enables; the flags, cleared by a 1, set by a press
            if (ctrl_we & io_be[0]) begin
                s1int <= io_wdata[0];
                s1ie  <= io_wdata[0] & io_wdata[1];
                s2ie  <= io_wdata[2];
            end
            flag[0] <= (flag[0] & !(ctrl_we & io_be[1] & io_wdata[8])) | (press[0] & s1int);
            flag[1] <= (flag[1] & !(ctrl_we & io_be[1] & io_wdata[9])) |  press[1];
        end
    end

    reg [31:0] here_rdata;
    always @*
        if (!is_board)                 here_rdata = 32'h0;
        else if (is_irqc)              here_rdata = (io_addr[7:4] == 4'h0) ? irqc_rdata : 32'h0;
        else case (io_addr[7:2])
            6'd1:    here_rdata = {30'h0, buttons};
            6'd2:    here_rdata = ticks;
            6'd3:    here_rdata = {22'h0, flag, 5'h0, s2ie, s1ie, s1int};
            default: here_rdata = 32'h0;
        endcase

    // ================================================================ the answer
    // the device's answer, as it gives it
    reg  [31:0] dev_rdata;
    reg         dev_ready;
    always @* begin
        if (is_uart)      begin dev_rdata = uart_rdata; dev_ready = uart_ready; end
        else if (is_uart1) begin dev_rdata = uart1_rdata; dev_ready = uart1_ready; end
        else if (is_sd)   begin dev_rdata = sd_rdata;   dev_ready = sd_ready;   end
        else if (is_flash) begin dev_rdata = flash_rdata; dev_ready = flash_ready; end
        else if (is_kbd)  begin dev_rdata = kbd_rdata;  dev_ready = kbd_ready;  end
        else if (is_timer) begin dev_rdata = timer_rdata; dev_ready = timer_ready; end
        else if (is_i2c)  begin dev_rdata = i2c_rdata;  dev_ready = i2c_ready;  end
        else if (is_ext)  begin dev_rdata = ext_rdata;  dev_ready = ext_ready;  end
        else if (is_audio) begin dev_rdata = audio_rdata; dev_ready = audio_ready; end
        else if (is_vid)  begin dev_rdata = vid_rdata;  dev_ready = vid_ready;  end
        else if (is_eth)  begin dev_rdata = eth_rdata;  dev_ready = eth_ready;  end
        else              begin dev_rdata = here_rdata; dev_ready = here_ready; end
    end

    // ... and to the processor a tick later: done ends the access
    wire answered = sel & dev_ready;
    initial begin done = 1'b0; io_ready = 1'b0; io_rdata = 32'h0; end
    always @(posedge clk) begin
        done     <= ~reset & answered;
        io_ready <= ~reset & answered;
        if (answered) io_rdata <= dev_rdata;
    end
endmodule
