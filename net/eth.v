// eth.v: Ethernet for the flo64 computer (net.md): page 7000_E000, the receive window at 7002_0000, the send window at 7002_1000.
//   After flo32's net/eth.v. Here are the registers, the buffers, MDIO and what crosses between the processor's clock and REF_CLK;
//   rmii_rx.v and rmii_tx.v are on REF_CLK.
//
//   REF_CLK comes from the module. Without a module it stands still, and may begin at any time: so the counters of the other side are never
//   set to 0. A reset makes this side's counters the same as theirs: no frame waits.
//
//   An access: its first tick puts it into registers (one), in the next it is done, and io_ready comes behind that; a load from the receive
//   window takes a tick more.
module eth (
    input  wire        clk,
    input  wire        reset,
    input  wire        io_sel,              // the registers
    input  wire        io_rx,               // the receive window
    input  wire        io_tx,               // the send window
    input  wire        io_we,
    input  wire [1:0]  io_size,
    input  wire [11:0] io_addr,
    input  wire [63:0] io_wdata,
    output reg  [63:0] io_rdata,
    output reg         io_ready,
    output reg         io_full,             // no free send buffer, MDIO busy: exception 7
    output reg         irq,
    // ---- the module
    input  wire        eth_ref_clk,
    input  wire        eth_crs_dv,
    input  wire [1:0]  eth_rxd,
    output wire        eth_tx_en,
    output wire [1:0]  eth_txd,
    output reg         eth_mdc,
    output reg         eth_mdo,
    output reg         eth_mdo_on,          // 0: MDIO is let go
    input  wire        eth_mdi
);
    // ================================================================ the access
    reg         one, one_rx, one_tx, two_rx, we;
    reg  [1:0]  size;
    reg  [11:0] addr;
    reg  [63:0] wdata;
    wire        idle = !one & !one_rx & !one_tx & !two_rx & !io_ready;
    always @(posedge clk) begin
        one      <= !reset & io_sel & idle;
        one_rx   <= !reset & io_rx  & idle;
        one_tx   <= !reset & io_tx  & idle;
        two_rx   <= !reset & one_rx;
        io_ready <= !reset & (one | one_tx | two_rx);
        {we, size, addr, wdata} <= {io_we, io_size, io_addr, io_wdata};
    end
    localparam [3:0] CTRL = 0, STATUS = 1, RXSTAT = 2, RXNEXT = 3, MAC = 4, TXGO = 6, MDIO = 7, RXDROP = 8, RXBAD = 9;
    wire [3:0]  n   = addr[5:2];
    wire        ok  = one & (addr[11:6] == 6'd0) & (addr[1:0] == 2'd0) & (size == ((n == MAC) ? 2'd3 : 2'd2));
    wire        w   = ok & we;

    reg         rxen, speed100, promisc, allmulti, rxie, txie, txdone;
    reg  [47:0] mac;

    // ================================================================ REF_CLK's side
    reg  [1:0]  e_reset = 2'b11, e_en = 2'b00;
    always @(posedge eth_ref_clk or posedge reset)       // it stays until REF_CLK runs
        if (reset) e_reset <= 2'b11; else e_reset <= {e_reset[0], 1'b0};
    always @(posedge eth_ref_clk) e_en <= {e_en[0], rxen};
    reg  [4:0]  beat = 0;
    always @(posedge eth_ref_clk) beat <= beat + 1'b1;

    wire        rx_we, info_we, drop_t, bad_t;
    wire [12:0] rx_wa, rx_info;
    wire [31:0] rx_wd;
    wire [3:0]  info_at;
    wire [4:0]  head_gray;
    reg  [4:0]  tail, tail_gray;
    rmii_rx rx (.clk(eth_ref_clk), .reset(e_reset[1]), .enable(e_en[1]), .speed100(speed100), .promisc(promisc), .allmulti(allmulti), .mac(mac),
        .crs_dv(eth_crs_dv), .rxd(eth_rxd), .we(rx_we), .wa(rx_wa), .wd(rx_wd), .info_we(info_we), .info_at(info_at), .info(rx_info),
        .head_gray(head_gray), .tail_gray(tail_gray), .dropped(drop_t), .bad(bad_t));

    reg  [2:0]  go, go_gray;
    wire [2:0]  done_gray;
    wire [1:0]  tx_buf;
    wire [7:0]  tx_at;
    reg  [63:0] tx_q;
    reg  [10:0] len [0:3];
    rmii_tx tx (.clk(eth_ref_clk), .reset(e_reset[1]), .speed100(speed100), .go_gray(go_gray), .done_gray(done_gray), .buffer(tx_buf),
        .length(len[tx_buf]), .at(tx_at), .cell_(tx_q), .tx_en(eth_tx_en), .txd(eth_txd));

    // ================================================================ the crossings
    reg  [4:0]  head1, head2, head;
    reg  [2:0]  done1, done2, done;
    reg  [2:0]  drop_, bad_, beat_;
    always @(posedge clk) begin
        head1 <= head_gray; head2 <= head1; head <= {head2[4], ^head2[4:3], ^head2[4:2], ^head2[4:1], ^head2[4:0]};
        done1 <= done_gray; done2 <= done1; done <= {done2[2], ^done2[2:1], ^done2[2:0]};
        drop_ <= {drop_[1:0], drop_t};
        bad_  <= {bad_[1:0], bad_t};
        beat_ <= {beat_[1:0], beat[4]};
        tail_gray <= tail ^ (tail >> 1);
        go_gray   <= go ^ (go >> 1);
    end
    wire [4:0]  waiting = head - tail;
    wire        avail   = (head != tail);
    wire [2:0]  going   = go - done;
    wire        room    = !going[2];
    // CLKOK: the slow bit changed in the last 64 ticks
    reg  [6:0]  quiet;
    always @(posedge clk) quiet <= reset ? 7'd64 : (beat_[2] != beat_[1]) ? 7'd0 : quiet[6] ? quiet : quiet + 1'b1;

    // ================================================================ the receive buffers: 16 of 256 cells
    reg  [31:0] rx_low  [0:4095] /* synthesis syn_ramstyle = "block_ram" */;
    reg  [31:0] rx_high [0:4095] /* synthesis syn_ramstyle = "block_ram" */;
    reg  [12:0] infos [0:15] /* synthesis syn_ramstyle = "distributed_ram" */;
    reg  [63:0] rx_q;
    always @(posedge eth_ref_clk) if (rx_we & !rx_wa[0]) rx_low [rx_wa[12:1]] <= rx_wd;
    always @(posedge eth_ref_clk) if (rx_we &  rx_wa[0]) rx_high[rx_wa[12:1]] <= rx_wd;
    always @(posedge eth_ref_clk) if (info_we) infos[info_at] <= rx_info;
    always @(posedge clk) rx_q[31:0]  <= rx_low [{tail[3:0], addr[10:3]}];
    always @(posedge clk) rx_q[63:32] <= rx_high[{tail[3:0], addr[10:3]}];
    wire [12:0] info = infos[tail[3:0]];
    // right-aligned
    wire [31:0] half = addr[2] ? rx_q[63:32] : rx_q[31:0];
    wire [15:0] quarter = addr[1] ? half[31:16] : half[15:0];
    wire [63:0] seen = (size == 2'd3) ? rx_q : (size == 2'd2) ? {32'd0, half} : (size == 2'd1) ? {48'd0, quarter}
                     : {56'd0, addr[0] ? quarter[15:8] : quarter[7:0]};

    // ================================================================ the send buffers: 4 of 256 cells
    wire        tx_w  = one_tx & we & room;
    wire [7:0]  lanes = (size == 2'd3) ? 8'hFF : (size == 2'd2) ? (8'h0F << {addr[2], 2'b00}) : (size == 2'd1) ? (8'h03 << {addr[2:1], 1'b0}) : (8'h01 << addr[2:0]);
    wire [63:0] put   = (size == 2'd3) ? wdata : (size == 2'd2) ? {2{wdata[31:0]}} : (size == 2'd1) ? {4{wdata[15:0]}} : {8{wdata[7:0]}};
    genvar g;
    generate for (g = 0; g < 4; g = g + 1) begin : lane
        reg  [7:0] low  [0:1023] /* synthesis syn_ramstyle = "block_ram" */;
        reg  [7:0] high [0:1023] /* synthesis syn_ramstyle = "block_ram" */;
        always @(posedge clk) if (tx_w & lanes[g])     low [{go[1:0], addr[10:3]}] <= put[8*g +: 8];
        always @(posedge clk) if (tx_w & lanes[g + 4]) high[{go[1:0], addr[10:3]}] <= put[8*g+32 +: 8];
        always @(posedge eth_ref_clk) tx_q[8*g +: 8]    <= low [{tx_buf, tx_at}];
        always @(posedge eth_ref_clk) tx_q[8*g+32 +: 8] <= high[{tx_buf, tx_at}];
    end endgenerate

    // ================================================================ the registers
    reg  [15:0] rxdrop, rxbad;
    reg         md_busy;
    reg  [15:0] md_got;
    wire        md_go = w & (n == MDIO) & !md_busy;
    always @(posedge clk) begin
        io_full  <= (one_tx & we & !room) | (w & (n == TXGO) & !room) | (w & (n == MDIO) & md_busy);
        io_rdata <= 64'd0;
        if (two_rx & !we & avail) io_rdata <= seen;
        if (ok & !we)
            case (n)
                CTRL:    io_rdata <= {54'd0, txie, rxie, 3'd0, allmulti, promisc, speed100, 1'b0, rxen};
                STATUS:  io_rdata <= {51'd0, waiting, 3'd0, !quiet[6], (go == done), txdone, room, avail};
                RXSTAT:  io_rdata <= !avail ? 64'd0 : {32'd0, 1'b1, 13'd0, info[12:11], 5'd0, info[10:0]};
                MAC:     io_rdata <= {16'd0, mac};
                MDIO:    io_rdata <= {32'd0, md_busy, 15'd0, md_got};
                RXDROP:  io_rdata <= {48'd0, rxdrop};
                RXBAD:   io_rdata <= {48'd0, rxbad};
                default: ;
            endcase
        irq    <= (rxie & avail) | (txie & txdone);
        txdone <= (txdone & !(w & (n == STATUS) & wdata[2])) | (done != {done2[2], ^done2[2:1], ^done2[2:0]});
        if ((drop_[2] != drop_[1]) & !(&rxdrop)) rxdrop <= rxdrop + 1'b1;
        if ((bad_[2]  != bad_[1])  & !(&rxbad))  rxbad  <= rxbad  + 1'b1;
        if (w)
            case (n)
                CTRL:    {txie, rxie, allmulti, promisc, speed100, rxen} <= {wdata[9:8], wdata[4:2], wdata[0]};
                RXNEXT:  if (avail) tail <= tail + 1'b1;
                MAC:     mac <= wdata[47:0];
                TXGO:    if (room) begin len[go[1:0]] <= wdata[10:0]; go <= go + 1'b1; end
                RXDROP:  rxdrop <= 16'd0;
                RXBAD:   rxbad  <= 16'd0;
                default: ;
            endcase
        if (reset) begin
            {txie, rxie, allmulti, promisc, speed100, rxen} <= 6'b000010;
            {io_full, irq, txdone} <= 3'd0; mac <= 48'd0; rxdrop <= 16'd0; rxbad <= 16'd0;
            tail <= head; go <= done;
        end
    end

    // ================================================================ MDIO: 64 bits of 20 ticks, 2.5 MHz. A bit changes as MDC falls; the PHY's are taken just
    // before it rises (they may come up to 300 ns after the rise before)
    reg  [4:0]  md_t;
    reg  [6:0]  md_n;                       // bits still to come
    reg  [31:0] md_bits;                    // what goes out behind the 32 ones
    reg         md_read;
    reg  [1:0]  mdi_;
    always @(posedge clk) begin
        mdi_ <= {mdi_[0], eth_mdi};
        md_t <= (md_t == 5'd19) ? 5'd0 : md_t + 1'b1;
        if (md_go) begin
            md_busy <= 1'b1; md_t <= 5'd0; md_n <= 7'd64; md_read <= !wdata[26];
            md_bits <= {2'b01, wdata[26] ? 2'b01 : 2'b10, wdata[25:21], wdata[20:16], 2'b10, wdata[15:0]};
        end else if (md_busy) begin
            if (md_t == 5'd0) begin
                eth_mdc    <= 1'b0;
                eth_mdo    <= (md_n > 7'd32) | md_bits[31];
                eth_mdo_on <= (md_n != 7'd0) & !(md_read & (md_n <= 7'd18));
                if (md_n <= 7'd32) md_bits <= {md_bits[30:0], 1'b1};
                if (md_n == 7'd0) md_busy <= 1'b0;
            end
            if ((md_t == 5'd9) & md_read & (md_n <= 7'd16)) md_got <= {md_got[14:0], mdi_[1]};
            if (md_t == 5'd10) begin eth_mdc <= 1'b1; md_n <= md_n - 1'b1; end
        end
        if (reset) begin md_busy <= 1'b0; eth_mdc <= 1'b0; eth_mdo <= 1'b1; eth_mdo_on <= 1'b0; md_t <= 5'd0; md_n <= 7'd0; md_got <= 16'd0; end
    end
endmodule
