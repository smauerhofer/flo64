// rmii_tx.v: the sending half of the Ethernet MAC, on the PHY's 50 MHz REF_CLK.
//
// ---------------------------------------------------------------- RMII, sending
//   TX_EN and TXD[1:0] to the PHY, which takes them at the rising edge of REF_CLK:
//
//     100 Mbit/s   a new dibit every clock
//      10 Mbit/s   each dibit held for 10 clocks
//
//   On the wire:  preamble 7 x 0x55, SFD 0xD5, the frame as the processor wrote it,
//   zeros up to 60 bytes (the shortest frame), the FCS (4 bytes, crc32.v), then at
//   least 12 bytes of nothing (the inter-frame gap) before the next frame. TX_EN is
//   1 from the first dibit of the preamble to the last of the FCS. Each byte least
//   significant dibit first.
//
//   Full duplex only: there is no collision detection, no back-off. The PHY
//   negotiates full duplex with a switch (its default: it offers everything).
//
// ---------------------------------------------------------------- the slots
//   The send memory (in eth.v) has two slots of 2 KB (512 words), filled by the
//   processor, 4 bytes to a word, the first in bits 7..0. For slot s the processor
//   writes len[s], then changes go[s]; when the frame has gone (the gap included)
//   done[s] changes here. A slot is to send while go[s] != done[s].
//
//   go comes from the processor's clock through two flip-flops (here); len is taken
//   as it is: it was written before go changed and stays until done changes.
//   When both slots wait, they go in turn.
//
// ---------------------------------------------------------------- small
//   The FPGA is nearly full, so: counters count down to 0 (a test for 0 is cheaper
//   than a comparison), the byte of a word is picked by a 4-way case, the CRC takes
//   each dibit as it goes out, and the FCS goes out of the CRC register itself, two
//   bits a tick (~crc[1:0], then crc >> 2): the register has only three sources.

module rmii_tx (
    input  wire        clk,                     // REF_CLK, 50 MHz
    input  wire        reset,                   // synchronous to clk
    input  wire        speed100,                // 1: 100 Mbit/s, 0: 10 Mbit/s

    // ---- the slots
    input  wire [1:0]  go,                      // from the processor's clock
    input  wire [10:0] len0,                    // bytes to send from slot 0 (0 .. 2047)
    input  wire [10:0] len1,
    output reg  [1:0]  done,                    // to the processor's clock

    // ---- the send memory's read port (its answer one clock later)
    output reg  [9:0]  rd_addr,                 // {slot, word}
    input  wire [31:0] rd_data,

    // ---- the PHY
    output reg         tx_en,
    output reg  [1:0]  txd
);
    // done is not reset: eth.v's reset makes go = done (nothing to send)
    initial begin done = 2'b00; tx_en = 1'b0; txd = 2'b00; rd_addr = 10'd0; end

    reg [1:0] go_s1 = 2'b00, go_s2 = 2'b00;
    always @(posedge clk) begin
        go_s1 <= go;
        go_s2 <= go_s1;
    end
    wire [1:0] waits = go_s2 ^ done;

    // ================================================================ the dibit clock
    reg  [3:0] div = 4'd0;
    wire       tick = speed100 | (div == 4'd9);
    always @(posedge clk) div <= tick ? 4'd0 : div + 4'd1;

    // ================================================================ the frame
    localparam IDLE = 3'd0, PRE = 3'd1, DATA = 3'd2, FCS = 3'd3, GAP = 3'd4;
    reg  [2:0]  st    = IDLE;
    reg  [1:0]  dib   = 2'd0;                   // the dibit of the byte going out next
    reg  [7:0]  sh    = 8'd0;                   // the byte going out
    reg  [31:0] crc   = 32'hFFFF_FFFF;          // in FCS: what is left of it (inverted)
    reg         slot  = 1'b0;
    reg         turn  = 1'b0;                   // the slot to try first
    reg  [5:0]  left  = 6'd0;                   // PRE, FCS, GAP: bytes still to load;
                                                // DATA: bytes still to the 60 (the padding)
    reg  [10:0] dleft = 11'd0;                  // bytes still to come from the memory
    reg  [8:0]  rword = 9'd0;                   // the word of the next byte from the memory
    reg  [1:0]  rbyte = 2'd0;                   // and its byte in it

    // the next data byte: from the memory while dleft > 0, then zeros (the padding).
    // Its word has been asked for since the byte before was loaded (4 clocks or more).
    reg  [7:0] mbyte;
    always @* case (rbyte)
        2'd0: mbyte = rd_data[7:0];
        2'd1: mbyte = rd_data[15:8];
        2'd2: mbyte = rd_data[23:16];
        2'd3: mbyte = rd_data[31:24];
    endcase
    wire       more  = (dleft != 11'd0);
    wire [7:0] nbyte = more ? mbyte : 8'h00;
    wire       last  = (left == 6'd0);

    // the CRC with the dibit going out now
    wire [31:0] crc_next;
    crc32 fcs (.crc(crc), .d(sh[1:0]), .next(crc_next));

    wire active = (st == PRE) | (st == DATA) | (st == FCS);

    always @(posedge clk) rd_addr <= {slot, rword};

    wire pick = waits[turn] ? turn : ~turn;

    always @(posedge clk) begin
        if (reset) begin
            st    <= IDLE;
            tx_en <= 1'b0;
            txd   <= 2'b00;
            turn  <= 1'b0;
        end else if (tick) begin
            // ---- out: the dibit, from the part before this tick's step
            tx_en <= active;
            txd   <= (st == FCS) ? ~crc[1:0] : active ? sh[1:0] : 2'b00;
            sh    <= {2'b00, sh[7:2]};
            if (st != IDLE) dib <= dib + 2'd1;
            if (st == DATA) crc <= crc_next;
            if (st == FCS)  crc <= {2'b00, crc[31:2]};

            // ---- a step at the end of each byte
            case (st)
            IDLE: if (waits != 2'b00) begin
                slot  <= pick;
                dleft <= pick ? len1 : len0;
                rword <= 9'd0;
                rbyte <= 2'd0;
                crc   <= 32'hFFFF_FFFF;
                st    <= PRE;
                left  <= 6'd7;                  // 6 x 0x55 and the SFD after this one
                dib   <= 2'd0;
                sh    <= 8'h55;
            end

            PRE, DATA: if (dib == 2'd3) begin
                if (st == PRE && !last) begin
                    left <= left - 6'd1;
                    sh   <= (left == 6'd1) ? 8'hD5 : 8'h55;
                end else if (st == DATA && last && !more) begin
                    // 60 bytes or more, and all of the frame: the FCS (4 bytes, from crc)
                    st   <= FCS;
                    left <= 6'd3;
                end else begin
                    // a data byte (the first one at the end of PRE)
                    if (st == PRE) begin
                        st   <= DATA;
                        left <= 6'd59;          // 60 with this one
                    end else if (!last)
                        left <= left - 6'd1;
                    sh <= nbyte;
                    if (more) begin
                        dleft <= dleft - 11'd1;
                        rbyte <= rbyte + 2'd1;
                        if (rbyte == 2'd3) rword <= rword + 9'd1;
                    end
                end
            end

            FCS: if (dib == 2'd3) begin
                if (last) begin
                    st   <= GAP;
                    left <= 6'd11;
                end else
                    left <= left - 6'd1;
            end

            GAP: if (dib == 2'd3) begin
                if (last) begin
                    st         <= IDLE;
                    done[slot] <= ~done[slot];
                    turn       <= ~slot;
                end else
                    left <= left - 6'd1;
            end

            default: st <= IDLE;
            endcase
        end
    end
endmodule
