// eth.v: Ethernet for the flo64 computer, as an I/O device: a MAC of our own for a
// LAN8720 PHY module on RMII, 10 or 100 Mbit/s, full duplex.
//
// flo64: flo32's eth.v with 2 receive slots instead of 8 (SLOT_BITS = 1): the
// receive and send memories take 4 block RAMs, the last 4 of the chip's 46 (the
// rest: register file 4, memory system 17, video 19, sound 2). Otherwise unchanged:
// it keeps the 32-bit I/O port behind ../computer/io64.v, so a cell load (LDR) reads
// 8 bytes of the receive window in one instruction, and a cell store writes 8 bytes
// of the send window. The addresses are flo32's offsets in the I/O range,
// 0xFFFF_FFFF_FFFF_0800 and 0xFFFF_FFFF_FFFF_1000 on.
//
//   rmii_rx.v   receiving, on the PHY's REF_CLK
//   rmii_tx.v   sending, on the PHY's REF_CLK
//   crc32.v     the frame check sequence
//   eth.v       here: the registers, the receive and send memories, MDIO, and the
//               crossings between the processor's clock and REF_CLK
//
// ---------------------------------------------------------------- the module
//   A "LAN8720 ETH board": the PHY, its 50 MHz oscillator, the RJ45 jack with its
//   transformer. The oscillator clocks the PHY and comes out on the pin marked
//   nINT/RETCLK (or REFCLK): that is REF_CLK, the clock of the whole RMII side.
//   Nine wires and power (3.3 V, see ../computer/top.cst for the pins):
//
//     eth_ref_clk   in    nINT/RETCLK  50 MHz from the module (pin 77, a GCLK pin)
//     eth_crs_dv    in    CRS          carrier sense / receive data valid
//     eth_rxd[1:0]  in    RX0, RX1
//     eth_tx_en     out   TX_EN
//     eth_txd[1:0]  out   TX0, TX1
//     eth_mdc       out   MDC          the management clock (made by the program)
//     eth_mdio      inout MDIO         the management data (pulled up on the module)
//
// ---------------------------------------------------------------- the memories
//   The receive memory: SLOTS slots of 2 KB (flo64: 2 x 2 KB = 2 block RAMs). The PHY's
//   side writes the frames into it (rmii_rx.v: the slot's layout, which frames are
//   kept); the processor reads the oldest frame through a window of 2 KB:
//
//     $FFFF_1000            the status word: bit 31 1, bit 17 multicast,
//                           bit 16 broadcast, bits 10..0 the length (no FCS)
//     $FFFF_1004 ..         the frame: destination, source, type, data, FCS;
//                           4 bytes to a word, the first byte in bits 7..0
//
//   Read only, any width (flo64: a cell load is two word reads through io64.v; a
//   byte load gives its byte lane). Valid
//   while STATUS.RXAVAIL = 1; RXNEXT then gives the slot back and shows the next
//   frame in the window.
//
//   The send memory: two slots of 2 KB (2 block RAMs). The processor writes the
//   frame into the one the window shows, then TXGO sends it and the window moves
//   to the other slot, which the processor may fill while the first one goes:
//
//     $FFFF_1800 - $FFFF_1FFF   the frame from its destination on, without the FCS
//                               (made here) and without padding (made here, up to 60
//                               bytes); 4 bytes to a word, the first in bits 7..0
//
//   Write only (reads give 0); any width, by io_be. Write it only while
//   STATUS.TXREADY = 1: else the window's slot is still being sent.
//
// ---------------------------------------------------------------- the registers
//   At $FFFF_0800, picked by io_addr[5:2]:
//
//     +0   CTRL    bit 0  RXEN      receive (frames are kept only while 1)
//                  bit 2  SPEED100  1: 100 Mbit/s, 0: 10 Mbit/s. Set it to the
//                                   speed the PHY negotiated (its register 31,
//                                   bits 4..2: 001/101 10 Mbit/s, 010/110 100)
//                  bit 3  PROMISC   keep every frame
//                  bit 4  ALLMULTI  keep every multicast frame
//                  bit 8  RXIE      interrupt while a frame waits (RXAVAIL)
//                  bit 9  TXIE      interrupt while TXDONE is 1
//                  After reset: SPEED100 only. Change SPEED100, PROMISC, ALLMULTI
//                  and the MAC address only while RXEN = 0 and nothing is sent.
//
//     +4   STATUS  read:  bit 0     RXAVAIL  a frame in the receive window
//                         bit 1     TXREADY  the send window's slot is free
//                         bit 2     TXDONE   a frame has gone (since cleared)
//                         bit 3     TXIDLE   both send slots free: all has gone
//                         bit 4     CLKOK    REF_CLK runs (the module is there)
//                         bits 11..8  RXCOUNT  frames waiting (0 .. SLOTS)
//                  write: a 1 in bit 2 clears TXDONE
//
//     +8   RXNEXT  write (any value): give the frame in the window back; the next
//                  one (if any) shows. With no frame waiting: nothing.
//
//     +12  TXGO    write: bits 10..0 the length in bytes (at most 2047; less than 60
//                  is padded) of the frame in the send window: send it, move the
//                  window to the other slot. Only while TXREADY = 1, else ignored.
//
//     +16  MACHI   bits 15..0: the first two bytes of our address (02:00:.. = $0200..)
//     +20  MACLO   bits 31..0: the last four (..:12:34:56:78 = $12345678)
//                  The frames kept: to this address, to FF:FF:FF:FF:FF:FF, and
//                  (ALLMULTI) multicast, or (PROMISC) all. After reset 0.
//
//     +24  MDIO    the management pins, driven by the program bit by bit (it is
//                  only needed at the start, so no hardware is spent on it):
//                         bit 0  MDC (written)
//                         bit 1  MDIO, the value put out (written)
//                         bit 2  MDIO driven (1) or let go (0) (written)
//                         bit 3  MDIO, the pin (read only)
//                  After reset 0: MDC low, MDIO let go (pulled up).
//
//     +28  RXDROP  read: frames for us lost because every slot was full
//     +32  RXBAD   read: frames for us with a bad CRC, too short or too long
//                  Each counts on (16 bits); a write clears it.
//
//   The interrupt, line 4 of the interrupt controller (vector 20), a level:
//     irq = (RXIE & RXAVAIL) | (TXIE & TXDONE)
//   The handler takes the frames (each: read the window, RXNEXT) until RXAVAIL is
//   0, writes a 1 to TXDONE if it is set, then EOI.
//
// ---------------------------------------------------------------- the PHY
//   MDIO reaches its registers (IEEE 802.3 clause 22). An access is 64 bits, MSB
//   first, each put on MDIO while MDC is low and taken as MDC rises (MDC at most
//   2.5 MHz): 32 ones, 01, the operation (10 read, 01 write), the PHY's address
//   (5 bits; the module: 0 or 1), the register (5 bits), then
//     write: 10 and the 16 bits of the value
//     read:  let MDIO go for 2 bits (the PHY drives the second 0), then 16 bits
//            from the PHY: read each while MDC is high.
//   The LAN8720's registers:
//     0  BMCR    bit 15 reset, bit 12 auto-negotiation on, bit 9 restart it
//     1  BMSR    bit 2 link up (read it twice: it latches a loss), bit 5 done
//     2, 3       its ID: $0007, $C0Fx
//     31         bits 4..2: the speed and duplex it negotiated
//   From power-on it negotiates by itself; a program waits for BMSR bit 2, reads
//   register 31, sets CTRL.SPEED100, and then CTRL.RXEN.
//
// ---------------------------------------------------------------- handshake
//   The cache's handshake (see membus.v), as in audio.v: io_sel and the rest are
//   held until io_ready is 1; that tick ends the access, and io_rdata is valid in
//   it. io_ready is a register: a register access takes two ticks, a read of the
//   receive window three (the block RAM's read is a tick more).

module eth #(
    parameter SLOT_BITS = 1                     // receive slots: 2 ** SLOT_BITS (flo32: 3)
) (
    input  wire        clk,                     // the processor's
    input  wire        reset,                   // synchronous, active high

    // ---- the I/O bus
    input  wire        io_sel,
    input  wire        io_we,
    input  wire [3:0]  io_be,
    input  wire [12:2] io_addr,                 // bit 12: the windows (bit 11: send), else the registers
    input  wire [31:0] io_wdata,
    output reg  [31:0] io_rdata,
    output reg         io_ready,
    output wire        irq,

    // ---- the PHY
    input  wire        eth_ref_clk,
    input  wire        eth_crs_dv,
    input  wire [1:0]  eth_rxd,
    output wire        eth_tx_en,
    output wire [1:0]  eth_txd,
    output reg         eth_mdc,
    inout  wire        eth_mdio
);
    initial eth_mdc = 1'b0;
    localparam SLOTS = 1 << SLOT_BITS;

    // ================================================================ the settings
    reg         rxen = 1'b0, speed100 = 1'b1, promisc = 1'b0, allmulti = 1'b0;
    reg         rxie = 1'b0, txie = 1'b0;
    reg  [15:0] machi = 16'd0;
    reg  [31:0] maclo = 32'd0;

    // ================================================================ REF_CLK's side
    // Its reset and RXEN through two flip-flops; the rest of the settings are steady.
    reg  [1:0] rst_e = 2'b11, en_e = 2'b00;
    always @(posedge eth_ref_clk) begin
        rst_e <= {rst_e[0], reset};
        en_e  <= {en_e[0], rxen};
    end

    wire                 rx_we;
    wire [SLOT_BITS+8:0] rx_wa;
    wire [31:0]          rx_wd;
    wire [SLOT_BITS:0]   head_gray;
    reg  [SLOT_BITS:0]   tail = 0;
    reg  [SLOT_BITS:0]   tail_gray = 0;
    wire                 drop_t, bad_t;

    rmii_rx #(.SLOT_BITS(SLOT_BITS)) rx (
        .clk(eth_ref_clk), .reset(rst_e[1]),
        .enable(en_e[1]), .speed100(speed100), .promisc(promisc), .allmulti(allmulti),
        .mac({machi, maclo}),
        .crs_dv(eth_crs_dv), .rxd(eth_rxd),
        .wr_en(rx_we), .wr_addr(rx_wa), .wr_data(rx_wd),
        .head_gray(head_gray), .tail_gray(tail_gray),
        .drop_toggle(drop_t), .bad_toggle(bad_t)
    );

    reg  [1:0]  go = 2'b00;
    reg  [10:0] len0 = 11'd0, len1 = 11'd0;
    wire [1:0]  done;
    wire [9:0]  tx_ra;
    reg  [31:0] tx_q;                   // no initial value: else it is no block RAM

    rmii_tx tx (
        .clk(eth_ref_clk), .reset(rst_e[1]), .speed100(speed100),
        .go(go), .len0(len0), .len1(len1), .done(done),
        .rd_addr(tx_ra), .rd_data(tx_q),
        .tx_en(eth_tx_en), .txd(eth_txd)
    );

    // a slow toggle, to see that REF_CLK runs (CLKOK)
    reg [4:0] alive = 5'd0;
    always @(posedge eth_ref_clk) alive <= alive + 5'd1;

    // ================================================================ the memories
    reg [31:0] rxmem [0:SLOTS*512-1];
    reg [31:0] txmem [0:1023];

    always @(posedge eth_ref_clk)
        if (rx_we) rxmem[rx_wa] <= rx_wd;

    always @(posedge eth_ref_clk)
        tx_q <= txmem[tx_ra];

    // ================================================================ the crossings
    reg  [SLOT_BITS:0] head_s1 = 0, head_s2 = 0;
    reg  [1:0]  done_s1 = 2'b00, done_s2 = 2'b00, done_s3 = 2'b00;
    reg  [2:0]  drop_s = 3'b000, bad_s = 3'b000, alive_s = 3'b000;

    always @(posedge clk) begin
        head_s1 <= head_gray;  head_s2 <= head_s1;
        done_s1 <= done;       done_s2 <= done_s1;  done_s3 <= done_s2;
        drop_s  <= {drop_s[1:0], drop_t};
        bad_s   <= {bad_s[1:0], bad_t};
        alive_s <= {alive_s[1:0], alive[4]};
    end

    function [SLOT_BITS:0] gray2bin(input [SLOT_BITS:0] g);
        integer i;
        begin
            gray2bin[SLOT_BITS] = g[SLOT_BITS];
            for (i = SLOT_BITS - 1; i >= 0; i = i - 1)
                gray2bin[i] = gray2bin[i+1] ^ g[i];
        end
    endfunction

    wire [SLOT_BITS:0] head    = gray2bin(head_s2);
    wire [SLOT_BITS:0] waiting = head - tail;
    wire               rxavail = (waiting != 0);

    // ================================================================ the bus
    localparam R_CTRL = 4'd0, R_STATUS = 4'd1, R_RXNEXT = 4'd2, R_TXGO = 4'd3,
               R_MACHI = 4'd4, R_MACLO = 4'd5, R_MDIO = 4'd6, R_RXDROP = 4'd7,
               R_RXBAD = 4'd8;

    wire       is_win = io_addr[12];
    wire       is_tx  = io_addr[11];
    wire [3:0] reg_no = io_addr[5:2];
    reg        primed = 1'b0;           // a window read: the block RAM has been asked
    wire       commit = io_sel & io_ready;
    wire       wr_reg = commit & io_we & !is_win;

    reg  [31:0] rx_q;                   // no initial value: else it is no block RAM
    always @(posedge clk)
        rx_q <= rxmem[{tail[SLOT_BITS-1:0], io_addr[10:2]}];

    // ---- sending: which slot the window shows, which are still going
    reg        fill = 1'b0;
    wire [1:0] busy = go ^ done_s2;
    wire       txready = !busy[fill];
    reg        txdone = 1'b0;

    always @(posedge clk) begin : w_tx
        integer i;
        for (i = 0; i < 4; i = i + 1)
            if (commit & io_we & is_win & is_tx & io_be[i])
                txmem[{fill, io_addr[10:2]}][8*i +: 8] <= io_wdata[8*i +: 8];
    end

    // ---- the counters
    reg [15:0] rxdrop = 16'd0, rxbad = 16'd0;

    // ---- MDIO: the program's pins (see +24 above)
    reg        md_out = 1'b1, md_oe = 1'b0;
    reg  [1:0] md_in  = 2'b11;

    assign eth_mdio = md_oe ? md_out : 1'bz;

    always @(posedge clk) begin
        md_in <= {md_in[0], eth_mdio};
        if (reset) begin
            eth_mdc <= 1'b0;
            md_out  <= 1'b1;
            md_oe   <= 1'b0;
        end else if (wr_reg && reg_no == R_MDIO && io_be[0]) begin
            eth_mdc <= io_wdata[0];
            md_out  <= io_wdata[1];
            md_oe   <= io_wdata[2];
        end
    end

    // ---- CLKOK: REF_CLK's slow toggle seen in the last 64 ticks
    reg [6:0] quiet = 7'd127;
    always @(posedge clk)
        quiet <= (alive_s[2] != alive_s[1]) ? 7'd0 : (quiet == 7'd127 ? quiet : quiet + 7'd1);
    wire clkok = (quiet < 7'd64);

    // ---- the registers, the handshake
    wire [3:0] rxcount = waiting;
    always @(posedge clk) begin
        if (reset) begin
            io_ready <= 1'b0;
            io_rdata <= 32'd0;
            primed   <= 1'b0;
            rxen     <= 1'b0;
            speed100 <= 1'b1;
            promisc  <= 1'b0;
            allmulti <= 1'b0;
            rxie     <= 1'b0;
            txie     <= 1'b0;
            machi    <= 16'd0;
            maclo    <= 32'd0;
            tail     <= 0;
            tail_gray <= 0;
            go       <= done_s2;            // nothing to send
            fill     <= 1'b0;
            txdone   <= 1'b0;
            rxdrop   <= 16'd0;
            rxbad    <= 16'd0;
        end else begin
            // a window read waits one tick more for the block RAM
            primed   <= io_sel & ~io_ready & is_win & ~primed;
            io_ready <= io_sel & ~io_ready & (!is_win | is_tx | primed);

            if (is_win)
                io_rdata <= is_tx ? 32'd0 : rx_q;
            else case (reg_no)
                R_CTRL:   io_rdata <= {22'd0, txie, rxie, 3'd0, allmulti, promisc, speed100, 1'b0, rxen};
                R_STATUS: io_rdata <= {20'd0, rxcount, 3'd0, clkok, !busy[0] & !busy[1], txdone, txready, rxavail};
                R_MACHI:  io_rdata <= {16'd0, machi};
                R_MACLO:  io_rdata <= maclo;
                R_MDIO:   io_rdata <= {28'd0, md_in[1], md_oe, md_out, eth_mdc};
                R_RXDROP: io_rdata <= {16'd0, rxdrop};
                R_RXBAD:  io_rdata <= {16'd0, rxbad};
                default:  io_rdata <= 32'd0;
            endcase

            tail_gray <= tail ^ (tail >> 1);

            // TXDONE: set when a slot's frame has gone, cleared by a 1
            txdone <= (txdone & !(wr_reg && reg_no == R_STATUS && io_be[0] && io_wdata[2]))
                    | (done_s3 != done_s2);

            rxdrop <= (wr_reg && reg_no == R_RXDROP) ? 16'd0 : rxdrop + {15'd0, drop_s[2] != drop_s[1]};
            rxbad  <= (wr_reg && reg_no == R_RXBAD)  ? 16'd0 : rxbad  + {15'd0, bad_s[2]  != bad_s[1]};

            if (wr_reg) case (reg_no)
                R_CTRL: begin
                    if (io_be[0]) begin
                        rxen     <= io_wdata[0];
                        speed100 <= io_wdata[2];
                        promisc  <= io_wdata[3];
                        allmulti <= io_wdata[4];
                    end
                    if (io_be[1]) begin
                        rxie <= io_wdata[8];
                        txie <= io_wdata[9];
                    end
                end
                R_RXNEXT: if (rxavail) tail <= tail + 1'b1;
                R_TXGO: if (txready) begin
                    if (fill) len1 <= io_wdata[10:0];
                    else      len0 <= io_wdata[10:0];
                    go[fill] <= ~go[fill];
                    fill     <= ~fill;
                end
                R_MACHI: machi <= io_wdata[15:0];
                R_MACLO: maclo <= io_wdata;
                default: ;
            endcase
        end
    end

    assign irq = (rxie & rxavail) | (txie & txdone);
endmodule
