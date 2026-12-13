// i2c.v: the I2C master of the flo64 computer, for the real-time clock: a DS3231 module
// (Purecrea, with an AT24C32 EEPROM on the same bus) on three pins of the board:
//
//   pin 48  SDA   the data, both ways (open drain: the module's 4.7 k pull-ups to 3.3 V)
//   pin 49  SCL   the clock, from here (open drain too)
//   pin 19  SQW   the DS3231's 1 Hz square wave (open drain; LED4's pin: the LED lights
//                 while SQW is low, and the module's pull-up holds it at 1): it falls when the
//                 DS3231's second begins (its seconds register changes then); each fall
//                 sets SECF, which interrupts with CTRL.SECIE (line 15 of the interrupt
//                 controller: vector 31)
//
// The DS3231 answers at address $68, the EEPROM at $57.
//
// It does a byte at a time: the program writes a command to CMD and waits while BUSY
// is 1 (a byte at 100 kHz: 90 us). A command may begin with a START (a repeated START
// when the bus is already ours), carries a byte (written, or read), and may end with a
// STOP. A whole transfer is a few commands:
//
//   write:  START + XFER (address, 0)   XFER (register)   XFER (data) ...   + STOP
//   read:   START + XFER (address, 0)   XFER (register)
//           START + XFER (address, 1)   XFER READ ...   XFER READ NACK + STOP
//
// SCL is made here only: no device on this bus holds it low (stretches), so there is no
// wait for it, and nothing can hang.
//
// ---------------------------------------------------------------- the registers
//   io_addr[3:2]  (0xFFFF_0900 + 4 * that)
//     0  CMD     write: a command (ignored while BUSY). Read: as STATUS.
//                  bits 7..0  the byte to write (READ = 0)
//                  bit 8      START  first a START condition
//                  bit 9      XFER   a byte: 8 bits, MSB first, and the acknowledge
//                  bit 10     READ   the byte comes from the device (bits 7..0 ignored)
//                  bit 11     NACK   with READ: the answer is NACK (the last byte), else ACK
//                  bit 12     STOP   last a STOP condition: the bus is free
//     1  STATUS  read:
//                  bit 0      SECF   SQW fell (the DS3231's next second) since SECF was
//                                    cleared. Write: a 1 in bit 0 clears it.
//                  bit 1      SQW    the pin now
//                  bit 2      BUSY   a command is under way
//                  bit 3      NAK    the device did not acknowledge the last byte written
//                  bits 15..8 RX     the last byte read
//     2  DIV     the processor's ticks for a quarter of SCL's period (bits 15..0, the
//                bytes io_be picks). After reset CLK_HZ / 400,000: 100 kHz. 400 kHz:
//                CLK_HZ / 1,600,000 (both chips can).
//     3  SECS    read: the falls of SQW since reset (counts on, 32 bits)
//     4  CTRL    bit 0      SECIE  1: SECF interrupts (irq = SECF & SECIE, a level until
//                                  SECF is cleared). After reset 0. Read: as written.
//
// A bit takes four quarters: SDA is set while SCL is low (quarter 0), SCL goes high
// (1), SDA is read in the middle of the high time (at the end of 1), SCL goes low (3).
// START: SDA high, SCL high, SDA low, SCL low. STOP: SDA low, SCL high, SDA high.
//
// Nine bits with READ and NACK and a STOP, without START, free a bus that a device
// holds (it was interrupted in the middle of a read): the I2C bus's own reset.
//
// The interrupt: irq = SECF & SECIE, line 15 of the interrupt controller (vector 31).
// The handler clears SECF (a 1 in STATUS bit 0) before its EOI. Code that waits for
// SECF itself (FORTH's RTC-LOAD) keeps SECIE 0 meanwhile.
//
// The cache's handshake, as the timers (../timer/timer.v): io_sel and the rest are held
// until io_ready; io_ready is a register, so an access takes two ticks; a write takes
// effect in the first.

// ---------------------------------------------------------------- flo64
// flo64: flo32's i2c.v, unchanged. It keeps the 32-bit I/O port behind the I/O
// decoder and ../computer/io64.v (a cell access is two word accesses, low word first).
// The addresses are flo32's offsets in the I/O range, 0xFFFF_FFFF_FFFF_0000 on.

module i2c #(
    parameter [31:0] CLK_HZ = 32'd42_000_000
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
    output wire        irq,            // SQW fell (SECF) and SECIE: line 15

    output wire        scl_low,        // 1: pull SCL low; 0: let it go (pulled up: 1)
    output wire        sda_low,        // 1: pull SDA low
    input  wire        sda_in,         // SDA as it is on the pin
    input  wire        sqw_in          // the DS3231's SQW
);
    localparam [31:0] DIV_RESET = CLK_HZ / 32'd400_000;

    localparam [1:0] IDLE = 2'd0, START = 2'd1, BITS = 2'd2, STOP = 2'd3;

    // ================================================================ the pins
    // In a simulation without the module the pins float (z): a pull-up makes them 1.
`ifdef FLO32_SIM
    wire sda_pin = (sda_in === 1'b0) ? 1'b0 : 1'b1;
    wire sqw_pin = (sqw_in === 1'b0) ? 1'b0 : 1'b1;
`else
    wire sda_pin = sda_in;
    wire sqw_pin = sqw_in;
`endif

    reg  [1:0] sda_s = 2'b11;          // on clk: two flip-flops
    reg  [2:0] sqw_s = 3'b111;         // three: the last two see the edge
    wire       sqw_fall = sqw_s[2] & ~sqw_s[1];

    always @(posedge clk) begin
        sda_s <= {sda_s[0], sda_pin};
        sqw_s <= {sqw_s[1:0], sqw_pin};
    end

    // ================================================================ the registers
    wire we     = io_sel & io_we & !io_ready;          // once, in the first tick
    reg         busy, nak, secf, secie;
    reg  [7:0]  rx;
    reg  [15:0] div;
    reg  [31:0] secs;

    wire [31:0] status = {16'h0, rx, 4'h0, nak, busy, sqw_s[1], secf};
    wire        cmd_we = we & (io_addr == 3'd0) & !busy;

    assign irq = secf & secie;

    always @(posedge clk)
        if (reset) io_ready <= 1'b0;
        else       io_ready <= io_sel & !io_ready;

    always @*
        case (io_addr)
            3'd0, 3'd1: io_rdata = status;
            3'd2:       io_rdata = {16'h0, div};
            3'd3:       io_rdata = secs;
            3'd4:       io_rdata = {31'h0, secie};
            default:    io_rdata = 32'h0;
        endcase

    // ================================================================ the bus
    reg  [1:0]  state;
    reg  [1:0]  q;                     // the quarter of this bit or condition
    reg  [15:0] cnt;                   // its ticks left, minus 1
    reg  [3:0]  bitn;                  // the bit: 0 .. 7 the byte, 8 the acknowledge
    reg  [8:0]  sh;                    // what goes out: sh[8] now (1: SDA let go)
    reg  [8:0]  in;                    // what came in, a bit at the end of quarter 1
    reg         do_xfer, do_stop, rd;
    reg         scl_l, sda_l;          // 1: the line pulled low

    assign scl_low = scl_l;
    assign sda_low = sda_l;

    // the quarter after this one
    reg  [1:0]  ns;
    reg  [3:0]  nb;
    always @* begin
        ns = state;
        nb = bitn;
        if (q == 2'd3)
            case (state)
                START:   begin ns = do_xfer ? BITS : (do_stop ? STOP : IDLE); nb = 4'd0; end
                BITS:    if (bitn == 4'd8) ns = do_stop ? STOP : IDLE;
                         else nb = bitn + 4'd1;
                default: ns = IDLE;
            endcase
    end
    // the bit that goes out next: shifted at the end of a bit, else the first one
    wire next_bit = (state == BITS && q == 2'd3) ? sh[7] : sh[8];

    always @(posedge clk)
        if (reset) begin
            state <= IDLE; q <= 2'd0; cnt <= 16'd0; bitn <= 4'd0;
            sh <= 9'h1FF; in <= 9'h0;
            do_xfer <= 1'b0; do_stop <= 1'b0; rd <= 1'b0;
            scl_l <= 1'b0; sda_l <= 1'b0;
            busy <= 1'b0; nak <= 1'b0; rx <= 8'h0;
            div <= DIV_RESET[15:0];
            secf <= 1'b0; secs <= 32'h0; secie <= 1'b0;
        end else begin
            // ---- SQW: SECF, SECS; a fall wins over a clear in the same tick
            secf <= (secf & !(we & (io_addr == 3'd1) & io_be[0] & io_wdata[0])) | sqw_fall;
            if (sqw_fall) secs <= secs + 32'd1;
            if (we & (io_addr == 3'd4) & io_be[0]) secie <= io_wdata[0];

            if (we & (io_addr == 3'd2)) begin
                if (io_be[0]) div[7:0]  <= io_wdata[7:0];
                if (io_be[1]) div[15:8] <= io_wdata[15:8];
            end

            if (cmd_we) begin
                // ---- a command: its first quarter begins now
                do_xfer <= io_wdata[9];
                rd      <= io_wdata[10];
                do_stop <= io_wdata[12];
                sh      <= io_wdata[10] ? {8'hFF, io_wdata[11]} : {io_wdata[7:0], 1'b1};
                bitn    <= 4'd0;
                q       <= 2'd0;
                cnt     <= div;
                busy    <= io_wdata[8] | io_wdata[9] | io_wdata[12];
                if (io_wdata[8]) begin                    // START, quarter 0: SDA let go
                    state <= START;
                    sda_l <= 1'b0;
                end else if (io_wdata[9]) begin           // a bit, quarter 0: SDA set
                    state <= BITS;
                    sda_l <= io_wdata[10] ? 1'b0 : !io_wdata[7];
                end else if (io_wdata[12]) begin          // STOP, quarter 0: both low
                    state <= STOP;
                    scl_l <= 1'b1;
                    sda_l <= 1'b1;
                end else
                    state <= IDLE;
            end else if (busy) begin
                if (cnt != 16'd0)
                    cnt <= cnt - 16'd1;
                else begin
                    // ---- the end of a quarter
                    cnt   <= div;
                    q     <= q + 2'd1;
                    state <= ns;
                    bitn  <= nb;
                    if (state == BITS && q == 2'd1) in <= {in[7:0], sda_s[1]};
                    if (state == BITS && q == 2'd3) sh <= {sh[7:0], 1'b1};
                    if (ns == IDLE) begin
                        busy <= 1'b0;
                        if (state == BITS || state == STOP) begin
                            if (rd) rx  <= in[8:1];
                            else    nak <= in[0];
                        end
                    end

                    // ---- the next quarter begins: the lines
                    case (ns)
                        START: case (q + 2'd1)
                                   2'd0: sda_l <= 1'b0;   // SDA high
                                   2'd1: scl_l <= 1'b0;   // SCL high
                                   2'd2: sda_l <= 1'b1;   // SDA falls: START
                                   2'd3: scl_l <= 1'b1;   // SCL low
                               endcase
                        BITS:  case (q + 2'd1)
                                   2'd0: sda_l <= !next_bit;
                                   2'd1: scl_l <= 1'b0;
                                   2'd2: ;                // (SDA read at its start)
                                   2'd3: scl_l <= 1'b1;
                               endcase
                        STOP:  case (q + 2'd1)
                                   2'd0: begin scl_l <= 1'b1; sda_l <= 1'b1; end
                                   2'd1: scl_l <= 1'b0;   // SCL high
                                   2'd2: sda_l <= 1'b0;   // SDA rises: STOP
                                   2'd3: ;                // the bus free a quarter
                               endcase
                        default: ;
                    endcase
                end
            end
        end
endmodule
