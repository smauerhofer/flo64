// rmii_rx.v: the receiving half of the Ethernet MAC, on the PHY's 50 MHz REF_CLK.
//
// ---------------------------------------------------------------- RMII, receiving
//   The PHY (a LAN8720) gives 2 bits at a time on RXD[1:0], with CRS_DV, at each
//   rising edge of the 50 MHz reference clock:
//
//     100 Mbit/s   a new dibit every clock
//      10 Mbit/s   each dibit held for 10 clocks (taken here in the middle of them)
//
//   A frame on the wire:  preamble 7 x 0x55, SFD 0xD5, then the frame (destination,
//   source, type, data, FCS), each byte least significant dibit first. The preamble
//   comes as dibits 01 01 01 ..., the SFD's last dibit is 11: the frame starts after
//   it. (The PHY may lose some of the preamble; it does not matter here.)
//
//   CRS_DV is "carrier sense" and "data valid" in one wire. At the end of a frame
//   the carrier goes before the PHY's buffer is empty: then CRS_DV toggles, 0 on the
//   first dibit of each nibble, 1 on the second, while the data is still good. It is
//   0 on two dibits in a row only after the last one. So a dibit is taken one
//   dibit late: it is data if CRS_DV was 1 with it or with the dibit after it.
//
// ---------------------------------------------------------------- the ring
//   The frames go into the receive memory (in eth.v): SLOTS slots of 2 KB, 512 words.
//   A slot:  word 0     the status word, written last
//            word 1 ..  the frame, from the destination address on, 4 bytes to a
//                       word, the first in bits 7..0; the FCS too (the last 4 bytes)
//
//   The status word:  bit 31     1 (a frame)
//                     bit 17     multicast (bit 0 of the first byte of the destination)
//                     bit 16     broadcast (FF:FF:FF:FF:FF:FF)
//                     bits 10..0 the length in bytes, without the FCS: 60 .. 2040
//
//   head (here) and tail (the processor's, in eth.v) count slots, with one bit more
//   than a slot number, so all SLOTS slots can be full: full = (head - tail == SLOTS).
//   They cross between the clocks as Gray codes, through two flip-flops.
//
//   A frame is kept (the status written, then head + 1) only if
//     - its destination is ours (MAC), the broadcast address, any multicast address
//       with ALLMULTI, or anything with PROMISC
//     - the CRC is good, it has at least 64 bytes (FCS included), a whole number of
//       bytes, and it fits its slot (at most 2044 bytes with the FCS)
//     - there was a free slot when it began (else: drop_toggle changes)
//   A frame for us that fails the second test changes bad_toggle. Other frames are
//   just not kept: a slot is written, but head does not move.
//
//   enable, speed100, promisc, allmulti and mac come from the processor's clock:
//   enable through two flip-flops (in eth.v), the others are taken as they are and
//   should only change while receiving is off (CTRL.RXEN = 0).

module rmii_rx #(
    parameter SLOT_BITS = 1                     // SLOTS = 2 ** SLOT_BITS (flo64; flo32: 3)
) (
    input  wire        clk,                     // REF_CLK, 50 MHz
    input  wire        reset,                   // synchronous to clk

    // ---- settings (from eth.v)
    input  wire        enable,                  // already on clk
    input  wire        speed100,                // 1: 100 Mbit/s, 0: 10 Mbit/s
    input  wire        promisc,
    input  wire        allmulti,
    input  wire [47:0] mac,                     // first byte on the wire in bits 47..40

    // ---- the PHY
    input  wire        crs_dv,
    input  wire [1:0]  rxd,

    // ---- the receive memory's write port
    output reg                   wr_en,
    output reg  [SLOT_BITS+8:0]  wr_addr,       // {slot, word}
    output reg  [31:0]           wr_data,

    // ---- the ring
    output reg  [SLOT_BITS:0]    head_gray,     // to the processor's clock
    input  wire [SLOT_BITS:0]    tail_gray,     // from it (not yet synchronized)

    // ---- events, for the counters (each change = one frame)
    output reg         drop_toggle,             // a frame for us, and no free slot
    output reg         bad_toggle               // a frame for us, broken
);
    localparam SLOTS = 1 << SLOT_BITS;

    initial begin
        wr_en = 1'b0; wr_addr = 0; wr_data = 32'd0;
        head_gray = 0; drop_toggle = 1'b0; bad_toggle = 1'b0;
    end

    // ================================================================ the pins
    // Into flip-flops first (in the I/O cells, where the tools put them).
    reg        dv_q = 1'b0;
    reg  [1:0] d_q  = 2'b00;
    reg  [2:0] last = 3'b000;
    always @(posedge clk) begin
        dv_q <= crs_dv;
        d_q  <= rxd;
        last <= {dv_q, d_q};
    end

    // ================================================================ the tail
    reg  [SLOT_BITS:0] tail_s1 = 0, tail_s2 = 0;
    always @(posedge clk) begin
        tail_s1 <= tail_gray;
        tail_s2 <= tail_s1;
    end

    function [SLOT_BITS:0] gray2bin(input [SLOT_BITS:0] g);
        integer i;
        begin
            gray2bin[SLOT_BITS] = g[SLOT_BITS];
            for (i = SLOT_BITS - 1; i >= 0; i = i - 1)
                gray2bin[i] = gray2bin[i+1] ^ g[i];
        end
    endfunction

    reg  [SLOT_BITS:0] head = 0;
    wire [SLOT_BITS:0] tail = gray2bin(tail_s2);
    wire               full = ((head - tail) == SLOTS);

    // ================================================================ when to take a dibit
    // 100 Mbit/s: every clock. 10 Mbit/s: in the 6th of the 10 clocks of a dibit; the
    // 10 are found from the first change of the pins while no frame comes (the start
    // of the preamble), then counted on.
    localparam IDLE = 3'd0, PRE = 3'd1, DATA = 3'd2, DONE = 3'd3;
    reg  [2:0] st = IDLE;
    reg  [3:0] phase = 4'd0;
    wire       take  = speed100 | (phase == 4'd5);

    always @(posedge clk)
        if (speed100)                                  phase <= 4'd0;
        else if (st == IDLE && {dv_q, d_q} != last)    phase <= 4'd1;
        else                                           phase <= (phase == 4'd9) ? 4'd0 : phase + 4'd1;

    // ================================================================ the frame
    // Small (the FPGA is nearly full): no comparisons on the byte count, only flags.
    reg        held_v = 1'b0;                   // the dibit before, not yet taken
    reg  [1:0] held_d = 2'b00;
    reg        have   = 1'b0;                   // there is one
    reg  [5:0] shift  = 6'd0;                   // the dibits of the byte so far
    reg  [1:0] dib    = 2'd0;                   // which dibit of the byte comes now
    reg [10:0] len    = 11'd0;                  // bytes so far less 4 (the FCS): the length
    reg  [2:0] hdr    = 3'd0;                   // bytes of the destination so far (to 6)
    reg        big    = 1'b0;                   // 64 bytes or more
    reg        over   = 1'b0;                   // more than the slot holds (2044 bytes)
    reg [31:0] word   = 32'd0;
    reg  [8:0] widx   = 9'd1;                   // the word written next (0: the slot is full)
    reg [47:0] dest   = 48'd0;                  // the destination, first byte in 7..0
    reg [31:0] crc    = 32'hFFFF_FFFF;
    reg        ours   = 1'b0;                   // the destination is one we take
    reg        drop   = 1'b0;                   // no free slot when it began
    reg        bcast  = 1'b0, mcast = 1'b0;
    reg [SLOT_BITS-1:0] slot = 0;

    wire [7:0]  byte_in = {held_d, shift};      // the byte the held dibit ends
    wire [31:0] crc_next;                       // with the held dibit
    crc32 check (.crc(crc), .d(held_d), .next(crc_next));

    // the destination with the 6th byte, in wire order: w0 in bits 47..40
    wire [47:0] d6 = {dest[15:8], dest[23:16], dest[31:24], dest[39:32], dest[47:40], byte_in};

    wire is_bcast = (d6 == 48'hFFFF_FFFF_FFFF);
    wire is_mcast = d6[40];
    wire takes    = promisc | is_bcast | (allmulti & is_mcast) | (d6 == mac);

    wire good = (crc == 32'hDEBB_20E3) && big && !over && (dib == 2'd0);

    always @(posedge clk) begin
        wr_en <= 1'b0;
        if (reset) begin
            st          <= IDLE;
            head        <= 0;
            head_gray   <= 0;
            drop_toggle <= 1'b0;
            bad_toggle  <= 1'b0;
            have        <= 1'b0;
        end else begin
            head_gray <= head ^ (head >> 1);

            case (st)
            // ---- wait for a frame: CRS_DV and the first dibit of the preamble
            IDLE: if (take && enable && dv_q && d_q == 2'b01) st <= PRE;

            // ---- the preamble, up to the SFD's last dibit
            PRE: if (take) begin
                if (!dv_q || (d_q != 2'b01 && d_q != 2'b11)) st <= IDLE;
                else if (d_q == 2'b11) begin
                    st     <= DATA;
                    have   <= 1'b0;
                    dib    <= 2'd0;
                    len    <= 11'h7FC;          // -4
                    hdr    <= 3'd0;
                    big    <= 1'b0;
                    over   <= 1'b0;
                    widx   <= 9'd1;
                    crc    <= 32'hFFFF_FFFF;
                    ours   <= 1'b0;
                    drop   <= full;
                    slot   <= head[SLOT_BITS-1:0];
                end
            end

            // ---- the frame: each dibit taken one dibit late (see CRS_DV above)
            DATA: if (take) begin
                held_v <= dv_q;
                held_d <= d_q;
                have   <= 1'b1;
                if (have) begin
                    if (held_v | dv_q) begin
                        // the held dibit is data
                        dib   <= dib + 2'd1;
                        shift <= {held_d, shift[5:2]};
                        crc   <= crc_next;
                        if (dib == 2'd3) begin
                            // a byte
                            word <= {byte_in, word[31:8]};
                            if (widx == 9'd0) over <= 1'b1;
                            if (!over) len <= len + 11'd1;
                            if (len == 11'd59) big <= 1'b1;     // the 64th byte
                            if (hdr != 3'd6) begin
                                hdr  <= hdr + 3'd1;
                                dest <= {byte_in, dest[47:8]};
                            end
                            if (hdr == 3'd5) begin
                                ours  <= takes;
                                bcast <= is_bcast;
                                mcast <= is_mcast;
                            end
                            // a whole word (len counts from -4: its low bits are the bytes')
                            if (len[1:0] == 2'd3 && widx != 9'd0 && !drop) begin
                                wr_en   <= 1'b1;
                                wr_addr <= {slot, widx};
                                wr_data <= {byte_in, word[31:8]};
                                widx    <= widx + 9'd1;
                            end
                        end
                    end else
                        st <= DONE;     // two dibits without CRS_DV: the end
                end
            end

            // ---- the end: keep it, or not
            DONE: begin
                st <= IDLE;
                if (ours) begin
                    if (drop)
                        drop_toggle <= ~drop_toggle;
                    else if (!good)
                        bad_toggle <= ~bad_toggle;
                    else begin
                        wr_en   <= 1'b1;
                        wr_addr <= {slot, 9'd0};
                        wr_data <= {1'b1, 13'd0, mcast, bcast, 5'd0, len};
                        head    <= head + 1'b1;     // the next clock: after the write
                    end
                end
            end

            default: st <= IDLE;
            endcase
        end
    end
endmodule
