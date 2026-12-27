// eth_tb.v: the Ethernet unit with a model of the LAN8720 behind it, written from the standard: it sends frames, good and broken ones, reads what
// the unit sends, and answers on MDIO. Both sides run at the same time, each on its own clock.
//   vvp build/eth_tb.vvp +seed=1 +frames=60 +ten=0        ten: 10 Mbit/s
`timescale 1ns/1ps
module eth_tb;
    reg         clk = 0, ref_ = 0, reset = 1, runs = 1;
    integer     wrong = 0, seed = 1, frames = 60, ten = 0;
    real        half = 9.93;                // REF_CLK is never exactly our 50 MHz
    always #10 clk = !clk;
    always begin #(half); if (runs) ref_ = !ref_; end
    task bad(input [8*40-1:0] what); begin wrong = wrong + 1; if (wrong < 25) $display("%0t: %0s   WRONG", $time, what); end endtask
    reg         sel_r = 0, sel_rx = 0, sel_tx = 0, io_we = 0;
    reg  [1:0]  io_size = 0;
    reg  [11:0] io_addr = 0;
    reg  [63:0] io_wdata = 0;
    wire [63:0] io_rdata;
    wire        io_ready, io_full, irq, tx_en, mdc, mdo, mdo_on;
    wire [1:0]  txd;
    reg         crs_dv = 0;
    reg  [1:0]  rxd = 0;
    tri1        mdio;
    reg         phy_drives = 0, phy_bit = 1;
    assign      mdio = mdo_on ? mdo : 1'bz;
    assign      mdio = phy_drives ? phy_bit : 1'bz;
    eth dut (.clk(clk), .reset(reset), .io_sel(sel_r), .io_rx(sel_rx), .io_tx(sel_tx), .io_we(io_we), .io_size(io_size), .io_addr(io_addr), .io_wdata(io_wdata),
        .io_rdata(io_rdata), .io_ready(io_ready), .io_full(io_full), .irq(irq), .eth_ref_clk(ref_), .eth_crs_dv(crs_dv), .eth_rxd(rxd), .eth_tx_en(tx_en), .eth_txd(txd),
        .eth_mdc(mdc), .eth_mdo(mdo), .eth_mdo_on(mdo_on), .eth_mdi(mdio));
    // ================================================================ the processor's side
    reg  [63:0] got;
    reg         was_full;
    task access(input [1:0] what, input we, input [1:0] sz, input [11:0] a, input [63:0] d);       // 0 registers, 1 receive, 2 send window
        begin
            @(posedge clk); #1 {sel_r, sel_rx, sel_tx} = 3'b100 >> what; io_we = we; io_size = sz; io_addr = a; io_wdata = d;
            @(posedge clk); #1; while (!io_ready) begin @(posedge clk); #1; end
            got = io_rdata; was_full = io_full;
            @(posedge clk); #1 {sel_r, sel_rx, sel_tx} = 3'b000; io_wdata = {$random, $random}; io_addr = $random; io_we = $random;
        end
    endtask
    task put(input [11:0] a, input [31:0] d); access(0, 1, 2, a, {$random, d}); endtask
    task get(input [11:0] a); access(0, 0, 2, a, 64'd0); endtask
    // ================================================================ the wire, a bit-serial checksum of our own
    reg  [7:0]  f [0:4095];                 // the frame that goes to the unit
    function [31:0] sum(input [31:0] c, input [7:0] b);
        integer z; reg [31:0] y; begin y = c; for (z = 0; z < 8; z = z + 1) y = (y[0] ^ b[z]) ? (y >> 1) ^ 32'hEDB88320 : y >> 1; sum = y; end
    endfunction
    task two(input v, input [1:0] d);       // the PHY's outputs change up to 10 ns after the edge
        integer z; for (z = 0; z < (ten ? 10 : 1); z = z + 1) begin @(posedge ref_); #1.5 {crs_dv, rxd} = $random; #8 {crs_dv, rxd} = {v, d}; end
    endtask
    // kinds: 0 good, 1 a wrong bit, 2 bits left over, 3 good, too, 4 the PHY takes back its carrier (a frame that is none)
    task wire_(input integer len, input integer kind, input integer gap);
        integer z, y, total, late; reg [31:0] c;
        begin
            c = 32'hFFFFFFFF; for (z = 0; z < len; z = z + 1) c = sum(c, f[z]);
            {f[len+3], f[len+2], f[len+1], f[len]} = ~c;
            if (kind == 1) begin z = 6 + $urandom % (len - 2); f[z] = f[z] ^ (1 << ($urandom % 8)); end
            two(1, 0); if ($urandom & 1) two(1, 0);                                    // the carrier is there before the bits
            for (z = 0; z < 20 + $urandom % 10; z = z + 1) two(1, 2'b01);
            if (kind == 4) begin two(1, 2'b10); two(1, 2'b11); end
            else begin
                two(1, 2'b11);
                late = (kind == 2) ? 0 : $urandom % 4 * 2;                                              // so many pairs of the end come with CRS_DV 0, 1, 0, 1
                total = 4 * (len + 4) + (kind == 2 ? 1 + $urandom % 3 : 0);
                for (z = 0; z < total; z = z + 1) two((z < total - 2 * late) | z[0], f[z / 4] >> (2 * (z % 4)));
            end
            for (z = 0; z < gap; z = z + 1) two(0, 0);
        end
    endtask
    // ---- what must be in the receive window, one after the other
    reg  [15:0] store [0:1048575];          // {kind of byte: 0, byte}
    integer     ex_at [0:4095];
    integer     ex_len [0:4095];
    reg  [1:0]  ex_cast [0:4095];
    integer     n_ex = 0, n_seen = 0, top = 0, n_bad = 0, n_drop = 0, others = 0;
    reg         promisc = 0, allmulti = 0, flood = 0;
    reg  [47:0] mac = 48'h0200_1234_5678;
    task frame(input integer len, input integer kind, input integer dest, input integer gap);       // dest: 0 us, 1 all, 2 multicast, 3 another, 4 nearly us
        integer z; reg ours; reg [47:0] to; reg fits;
        begin
            to = (dest == 1) ? 48'hFFFFFFFFFFFF : (dest == 2) ? {$random, $random} | 48'h0100_0000_0000 : (dest == 3) ? {$random, $random} & ~48'h0100_0000_0000 : mac;
            if (dest == 4) to = to ^ (48'd1 << ($urandom % 40));
            for (z = 0; z < 6; z = z + 1) f[z] = to >> (40 - 8 * z);
            for (z = 6; z < len; z = z + 1) f[z] = $random;
            ours = (dest <= 1) | promisc | (allmulti & to[40]) | (to == mac);
            fits = (n_ex - n_seen) < 16;
            wire_(len, kind, 0);
            if (!ours | kind == 4) others = others + 1;
            else if (kind == 1 | kind == 2 | len < 60 | len > 2042) n_bad = n_bad + 1;
            else if (!fits) n_drop = n_drop + 1;
            else begin
                ex_at[n_ex] = top; ex_len[n_ex] = len; ex_cast[n_ex] = {to[40], to == 48'hFFFFFFFFFFFF};
                for (z = 0; z < len; z = z + 1) store[top + z] = f[z];
                top = top + len; n_ex = n_ex + 1;
            end
            for (z = 0; z < gap; z = z + 1) two(0, 0);
        end
    endtask
    integer     r, r_len;
    reg         rx_done = 0;
    task some(input integer count);
        for (r = 0; r < count; r = r + 1) begin
            while (n_ex - n_seen > 12) @(posedge ref_);
            r_len = ($urandom % 4 == 0) ? 60 + $urandom % (ten ? 200 : 1983) : 60 + $urandom % 70;
            if ($urandom % 12 == 0) r_len = 12 + $urandom % 48;
            if (!ten & $urandom % 16 == 0) r_len = 2041 + $urandom % 10;
            if (r < 4 & r < count) begin            // the shortest and the longest
                r_len = (r == 0) ? 59 : (r == 1) ? 60 : (r == 2) ? 2042 : 2043; if (ten & r > 1) r_len = 61;
                frame(r_len, 0, 0, 60);
            end else frame(r_len, ($urandom % 4 == 0) ? $urandom % 5 : 0, ($urandom % 3) ? $urandom % 2 : $urandom % 5, 40 + $urandom % 100);
        end
    endtask
    // ---- the program: takes the frames, each with loads of all widths
    reg  [31:0] stat;
    integer     a, w, z1, len_, base;
    task take;
        begin
            get(12'h008); stat = got;
            if (stat[31]) begin
                len_ = stat[10:0]; base = ex_at[n_seen];
                if (n_seen >= n_ex) bad("a frame too many");
                else begin
                    if (len_ != ex_len[n_seen] | stat[17:16] != ex_cast[n_seen] | stat[30:18] != 0 | stat[15:11] != 0) begin bad("RXSTAT"); $display("%h, %0d", stat, ex_len[n_seen]); end
                    w = $urandom % 5;
                    a = (w == 0) ? 0 : 2;
                    while (a < len_ + 2) begin
                        z1 = (w == 4) ? $urandom % 4 : w ? w - 1 : 3; while (a & ((1 << z1) - 1)) z1 = z1 - 1;
                        access(1, 0, z1, a, 0);
                        for (base = 0; base < (1 << z1); base = base + 1)
                            if (a + base >= 2 & a + base < len_ + 2) if (got[8 * base +: 8] !== store[ex_at[n_seen] + a + base - 2][7:0]) begin bad("a byte received"); a = 5000; end
                        a = a + (1 << io_size);
                    end
                    n_seen = n_seen + 1;
                end
                put(12'h00C, $random);
            end else if (got !== 0) bad("RXSTAT without a frame");
        end
    endtask
    // ================================================================ sending: what the program wrote, in order; the monitor on the wire
    reg  [7:0]  tstore [0:1048575];
    integer     t_at [0:4095];
    integer     t_len [0:4095];
    integer     n_tx = 0, n_out = 0, ttop = 0, fulls = 0, ta, tz, tl, tw;
    reg  [63:0] tv;
    task send(input integer len);
        begin
            t_at[n_tx] = ttop; t_len[n_tx] = len; tw = $urandom % 5;
            ta = (tw == 0) ? 0 : 2;
            while (ta < len + 2) begin
                tz = (tw == 4) ? $urandom % 4 : tw ? tw - 1 : 3; while (ta & ((1 << tz) - 1)) tz = tz - 1;
                tv = {$random, $random};
                access(2, 1, tz, ta, tv);
                while (was_full) begin fulls = fulls + 1; repeat (50) @(posedge clk); access(2, 1, tz, ta, tv); end           // as RTI does it
                for (tl = 0; tl < (1 << tz); tl = tl + 1) if (ta + tl >= 2) tstore[ttop + ta + tl - 2] = tv[8 * tl +: 8];
                ta = ta + (1 << tz);
            end
            ttop = ttop + len + 8; n_tx = n_tx + 1;
            put(12'h018, len);
            while (was_full) begin fulls = fulls + 1; repeat (50) @(posedge clk); put(12'h018, len); end
        end
    endtask
    integer     m = 0, held = 0, quiet = 1000, mbits = 0, mlen, mk;
    reg  [7:0]  got_ [0:4095];
    reg  [7:0]  mb;
    reg  [1:0]  was;
    reg  [31:0] mc;
    reg         judge = 1;
    always @(posedge ref_) if (!reset & judge) begin
        if (!tx_en) begin
            if (mbits > 0) begin                                      // the end of a frame
                if (mbits % 4 != 0 | held != 0) bad("half a byte sent");
                mlen = mbits / 4 - 12;
                for (mk = 0; mk < 8; mk = mk + 1) if (got_[mk] !== ((mk == 7) ? 8'hD5 : 8'h55)) bad("the preamble");
                mc = 32'hFFFFFFFF; for (mk = 8; mk < mlen + 8; mk = mk + 1) mc = sum(mc, got_[mk]);
                if ({got_[mlen+11], got_[mlen+10], got_[mlen+9], got_[mlen+8]} !== ~mc) bad("the checksum sent");
                if (n_out >= n_tx) bad("a frame that nobody wrote");
                else begin
                    if (mlen != ((t_len[n_out] < 60) ? 60 : t_len[n_out])) begin bad("the length sent"); $display("%0d, not %0d", mlen, t_len[n_out]); end
                    for (mk = 0; mk < mlen; mk = mk + 1) if (got_[mk+8] !== ((mk < t_len[n_out]) ? tstore[t_at[n_out] + mk] : 8'd0)) begin bad("a byte sent"); mk = 5000; end
                end
                n_out = n_out + 1; mbits = 0; quiet = 0;
            end
            if (txd !== 0) bad("TXD between frames");
            quiet = quiet + 1; held = 0;
        end else begin
            if (mbits == 0 & held == 0 & quiet < (ten ? 480 : 48)) bad("the gap");
            if (held == 0) begin was = txd; mb = {txd, mb[7:2]}; mbits = mbits + 1; if (mbits % 4 == 0) got_[mbits / 4 - 1] = mb; end
            else if (txd !== was) bad("10 Mbit/s: 10 ticks each");
            held = (held == (ten ? 9 : 0)) ? 0 : held + 1;
        end
    end
    // ================================================================ MDIO: the PHY at address 1, 32 registers
    reg  [15:0] phy [0:31];
    reg  [63:0] m_in = 0;
    integer     m_n = 0, k;
    reg         m_ours = 0, m_read = 0;
    real        rise = 0;
    initial for (k = 0; k < 32; k = k + 1) phy[k] = 16'h1111 * k + 7;
    always @(posedge mdc) begin
        if ($realtime - rise < 399.9 & !reset) bad("MDC too fast");
        rise = $realtime;
        m_in = {m_in[62:0], mdio};
        if (m_n == 0) begin if (m_in[33:0] == {32'hFFFF_FFFF, 2'b01}) m_n = 1; end
        else m_n = m_n + 1;                                             // bits behind the start: 1 is its last one
        if (m_n == 13) begin m_ours = (m_in[9:5] == 1); m_read = (m_in[11:10] == 2'b10); if (m_in[11:10] != 2'b01 & m_in[11:10] != 2'b10) bad("MDIO: the operation"); end
        // the PHY's bits come up to 300 ns after the rise
        if (m_n >= 14 & m_n < 31 & m_ours & m_read) begin
            if (m_n == 14) begin #290 phy_drives = 1; phy_bit = 0; k = m_in[5:1]; end
            else begin #290 phy_bit = phy[k][30 - m_n]; end
        end
        if (m_n == 31) begin
            if (m_ours & !m_read) begin if (m_in[17:16] != 2'b10) bad("MDIO: the turn"); phy[m_in[22:18]] = m_in[15:0]; end
            #200 phy_drives = 0; phy_bit = 1; m_n = 0; m_in = 0;
        end
    end
    always @* if (mdo_on & phy_drives) bad("MDIO: both drive");
    // ================================================================
    integer     i, j, n_irq = 0, spin;
    reg  [15:0] v;
    initial begin
        if ($value$plusargs("seed=%d", seed)) ; if ($value$plusargs("frames=%d", frames)) ; if ($value$plusargs("ten=%d", ten)) ;
        for (i = 0; i < seed; i = i + 1) j = $random; j = $urandom(seed);
        runs = 0;
        repeat (20) @(posedge clk); #1 reset = 0; repeat (100) @(posedge clk);
        get(4); if (got !== 64'h0A) bad("STATUS without a clock");
        runs = 1; repeat (100) @(posedge clk);
        get(4); if (got !== 64'h1A) bad("STATUS with it");
        get(0); if (got !== 64'h4) bad("CTRL after reset");
        // ---- registers, and widths that do nothing
        access(0, 1, 3, 12'h010, {16'hABCD, mac}); access(0, 1, 2, 12'h010, 64'd0); access(0, 0, 3, 12'h010, 0); if (got !== {16'd0, mac}) bad("MAC");
        get(12'h010); if (got !== 0) bad("MAC, 32 bits"); access(0, 1, 1, 12'h000, 64'h3FF); access(0, 1, 3, 12'h018, 64'd60); get(0); if (got !== 4) bad("CTRL, 16 bits");
        // ---- MDIO
        for (i = 0; i < 6; i = i + 1) begin
            j = $urandom % 32; v = $random;
            put(12'h01C, {5'd0, i[0], 5'd1, j[4:0], v}); if (was_full) bad("MDIO was free");
            put(12'h01C, $random); if (!was_full) bad("MDIO was busy");
            spin = 0; get(12'h01C); while (got[31]) begin get(12'h01C); spin = spin + 1; end
            if (spin < 200) bad("MDIO's time");
            repeat (15) @(posedge clk);
            if (i[0]) begin if (phy[j] !== v) bad("MDIO, writing"); end else if (got !== {48'd0, phy[j]}) begin bad("MDIO, reading"); $display("%h, not %h", got, phy[j]); end
        end
        put(12'h01C, {6'd0, 5'd2, 21'd0}); get(12'h01C); while (got[31]) get(12'h01C); if (got[15:0] !== 16'hFFFF) bad("MDIO, nobody there");
        // ---- off: nothing comes in, and a frame that has begun before RXEN does not either
        put(0, ten ? 0 : 4);
        fork begin f[0] = 0; frame(100, 0, 1, 20); end begin repeat (ten ? 2500 : 250) @(posedge clk); put(0, ten ? 1 : 5); end join
        n_ex = 0; top = 0; repeat (20) @(posedge clk);
        get(8); if (got !== 0) bad("a frame that began too early");
        // ---- both ways at once
        for (m = 0; m < 3; m = m + 1) begin
            rx_done = 0; promisc = (m == 1); allmulti = (m == 2);
            put(0, {4'd0, allmulti, promisc, !ten, 2'b00}); put(0, {txie_(m), 1'b1, 3'd0, allmulti, promisc, ten == 0, 1'b0, 1'b1}); repeat (60) @(posedge clk);
            fork
                begin some(frames / 3); rx_done = 1; end
                begin
                    while (!rx_done | n_out < n_tx | n_seen < n_ex) begin
                        if (irq & !rx_done) n_irq = n_irq + 1;
                        if (n_tx < (frames / 3) * (m + 1)) send(($urandom % 3 == 0) ? $urandom % (ten ? 200 : 2046) : $urandom % 80);
                        take; if ($urandom % 3 == 0) take;
                        repeat ($urandom % 300) @(posedge clk);
                    end
                end
            join
            repeat (3000) @(posedge clk);
            get(4); if (got !== 64'h1E) begin bad("STATUS at the end"); $display("%h", got); end
            if (irq !== txie_(m)) bad("TXDONE's interrupt");
            put(4, 4); repeat (3) @(posedge clk); if (irq !== 0) bad("the interrupt goes"); get(4); if (got !== 64'h1A) bad("TXDONE away");
        end
        // ---- 20 frames and nobody takes them; the four send buffers full
        fork
            for (r = 0; r < 20; r = r + 1) frame(60 + $urandom % 10, 0, r % 2, 50);
            begin for (i = 0; i < 7; i = i + 1) send(60); end
        join
        repeat (50) @(posedge clk);
        get(4); if (got[12:8] !== 16 | !irq) bad("16 frames");
        while (n_seen < n_ex) take;
        get(12'h020); if (got !== n_drop | n_drop < 4) bad("RXDROP"); get(12'h024); if (got !== n_bad) begin bad("RXBAD"); $display("%0d, not %0d", got, n_bad); end
        put(12'h020, 1); put(12'h024, 1); get(12'h020); if (got !== 0) bad("RXDROP away"); get(12'h024); if (got !== 0) bad("RXBAD away");
        put(12'h00C, 0); get(4); if (got[12:8] !== 0) bad("RXNEXT without a frame");
        while (n_out < n_tx) @(posedge clk);
        // ---- a reset while frames wait and while one goes out, with REF_CLK standing still; then all is as after the first one
        frame(60, 0, 0, 50); n_ex = n_seen; send(100); send(100); repeat (300) @(posedge clk); runs = 0; @(posedge clk); #1 reset = 1; repeat (30) @(posedge clk); #1 reset = 0;
        repeat (100) @(posedge clk); get(4); if (got !== 64'h0A) begin bad("STATUS after the reset"); $display("%h", got); end
        judge = 0; runs = 1; repeat (10) @(posedge clk);         // the frame that was cut off ends now
        n_out = n_tx; mbits = 0; held = 0; judge = 1; repeat (3000) @(posedge clk); get(4); if (got !== 64'h1A) begin bad("REF_CLK again"); $display("%h", got); end
        access(0, 1, 3, 12'h010, mac); put(0, ten ? 1 : 5); repeat (60) @(posedge clk); quiet = 1000; frame(77, 0, 0, 60); send(77); repeat (200) @(posedge clk); take; if (n_seen != n_ex) bad("after the reset");
        while (n_out < n_tx) @(posedge clk); repeat (3000) @(posedge clk); get(4); if (got !== 64'h1E) bad("STATUS after all");
        if (n_bad < 3 | others < 2 | fulls < 3 | n_irq < 3) bad("too little happened");
        $display("Ethernet, %0d Mbit/s: %0d frames received, %0d broken, %0d for others, %0d dropped; %0d sent, %0d times no room; %0d wrong",
            ten ? 10 : 100, n_seen, n_bad, others, n_drop, n_out, fulls, wrong);
        $finish;
    end
    function txie_(input integer x); txie_ = (x == 1); endfunction
    initial begin #60_000_000 $display("Ethernet: no end (%0d of %0d seen, %0d of %0d sent); 1 wrong", n_seen, n_ex, n_out, n_tx); $finish; end
endmodule
