// rmii_rx.v: receiving, on the PHY's REF_CLK (net.md). After flo32's net/rmii_rx.v.
//
//   100 Mbit/s: two bits every tick; 10 Mbit/s: each pair stands for 10 ticks, and is taken in the middle.
//   A frame: 7 x 55, D5, then from the destination on, each byte with its lowest bits first. The preamble is 01 01 01 .., and D5 ends with 11.
//   CRS_DV is "carrier" and "data valid" in one: near the end it goes 0, 1, 0, 1 while the data is still good, and only after the last pair it
//   is 0 twice. So a pair is taken one later: it counts if CRS_DV was 1 with it or with the next one.
//
//   The frame goes into the free buffer at head, from byte 2 on, 4 bytes at a time. (The last 1 to 3 bytes may be missing: they are the FCS's.)
//   It is kept, that is, head goes on, if it is for us, whole, with a good FCS, and there was a free buffer as it began.
//   head and tail count buffers, with one bit more; they cross as Gray codes.
module rmii_rx (
    input  wire        clk,                 // REF_CLK
    input  wire        reset,               // head stays where it is
    input  wire        enable,              // on clk. The next four change only while it is 0
    input  wire        speed100, promisc, allmulti,
    input  wire [47:0] mac,                 // the first byte on the wire is 47..40
    input  wire        crs_dv,
    input  wire [1:0]  rxd,
    // ---- the buffers
    output reg         we,
    output reg  [12:0] wa,                  // buffer, word
    output reg  [31:0] wd,
    output reg         info_we,             // the frame is kept: what RXSTAT shows of buffer info_at
    output reg  [3:0]  info_at,
    output reg  [12:0] info,                // multicast, broadcast, length
    output reg  [4:0]  head_gray,
    input  wire [4:0]  tail_gray,           // from the processor's clock
    output reg         dropped, bad         // each change: one frame
);
    initial begin we = 0; info_we = 0; head_gray = 0; dropped = 0; bad = 0; end
    reg         dv = 0;
    reg  [1:0]  d = 0;
    reg  [2:0]  last = 0;
    // The pins are taken at the falling edge. The module's data changes 1.5 to 10 ns after the rising one, and our clock comes 2 to 5 ns late in here:
    // at the rising edge the next pair could already be there (net.md, "The pins' timing").
    reg         dv0 = 0;
    reg  [1:0]  d0 = 0;
    always @(negedge clk) begin dv0 <= crs_dv; d0 <= rxd; end
    always @(posedge clk) begin dv <= dv0; d <= d0; last <= {dv, d}; end

    reg  [4:0]  tail1 = 0, tail2 = 0, tail = 0, head = 0;
    always @(posedge clk) begin
        tail1 <= tail_gray;
        tail2 <= tail1;
        tail  <= {tail2[4], ^tail2[4:3], ^tail2[4:2], ^tail2[4:1], ^tail2[4:0]};
        head_gray <= head ^ (head >> 1);
    end
    wire        full = (head == {!tail[4], tail[3:0]});

    localparam [2:0] BUSY = 0, IDLE = 1, PRE = 2, DATA = 3, DONE = 4;     // BUSY: until the line is quiet
    reg  [2:0]  st = BUSY;
    reg  [3:0]  phase = 0;                  // 10 Mbit/s: where we are in the pair's 10 ticks, counted from the preamble's first change
    wire        take = speed100 | (phase == 4'd5);
    always @(posedge clk)
        if ((st == IDLE) & ({dv, d} != last)) phase <= 4'd1;
        else phase <= (phase == 4'd9) ? 4'd0 : phase + 1'b1;

    reg         held_v = 0, have = 0;       // the pair before
    reg  [1:0]  held = 0;
    reg  [5:0]  shift = 0;
    reg  [1:0]  pair = 0;                   // of the byte
    reg  [11:0] pos = 0;                    // where the next byte goes: 2 .. 2047; 2048: the buffer is full
    reg         over = 0, drop = 0, ours = 0, bcast = 0, mcast = 0;
    reg  [2:0]  n = 0;                      // bytes of the destination so far
    reg  [39:0] dest = 0;
    reg  [31:0] word = 0, crc = 0;
    wire [31:0] crc_next;
    crc32 check (.crc(crc), .d(held), .next(crc_next));
    wire [7:0]  byte_ = {held, shift};
    wire [47:0] to    = {dest, byte_};
    wire        all   = (to == 48'hFFFF_FFFF_FFFF);
    wire        good  = (crc == 32'hDEBB_20E3) & (pos >= 12'd66) & !over & (pair == 2'd0);
    wire [11:0] len   = pos - 12'd6;        // without the 2 free bytes and the FCS
    always @(posedge clk) begin
        we      <= 1'b0;
        info_we <= 1'b0;
        if (info_we) head <= head + 1'b1;   // a tick behind the writing
        if (take) begin held_v <= dv; held <= d; end
        case (st)
            BUSY: if (take & !dv & !held_v) st <= IDLE;
            IDLE: if (take & dv & (d == 2'b01)) st <= PRE;
            PRE:  if (take) begin
                if (!dv | !d[0]) st <= BUSY;
                else if (d == 2'b11) begin
                    st <= DATA; have <= 1'b0; pair <= 2'd0; pos <= 12'd2; over <= 1'b0; n <= 3'd0; crc <= 32'hFFFF_FFFF; ours <= 1'b0; drop <= full;
                end
            end
            DATA: if (take) begin
                have <= 1'b1;
                if (have & !held_v & !dv) st <= DONE;
                else if (have) begin
                    pair  <= pair + 1'b1;
                    shift <= {held, shift[5:2]};
                    crc   <= crc_next;
                    if (pair == 2'd3) begin
                        word <= {byte_, word[31:8]};
                        if (pos[11]) over <= 1'b1; else pos <= pos + 1'b1;
                        if (n != 3'd6) begin n <= n + 1'b1; dest <= {dest[31:0], byte_}; end
                        if (n == 3'd5) begin bcast <= all; mcast <= to[40]; ours <= promisc | all | (allmulti & to[40]) | (to == mac); end
                        if ((pos[1:0] == 2'd3) & !pos[11] & !drop) begin we <= 1'b1; wa <= {head[3:0], pos[10:2]}; wd <= {byte_, word[31:8]}; end
                    end
                end
            end
            DONE: begin
                st <= IDLE;
                if (ours & !good) bad <= !bad;
                if (ours & good & drop) dropped <= !dropped;
                if (ours & good & !drop) begin info_we <= 1'b1; info_at <= head[3:0]; info <= {mcast, bcast, len[10:0]}; end
            end
            default: st <= BUSY;
        endcase
        if (reset | !enable) begin st <= BUSY; held_v <= 1'b1; info_we <= 1'b0; end
        if (reset) head <= head;            // (the processor's side copies it meanwhile)
    end
endmodule
