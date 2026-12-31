// sound_tb.v: sound.v and speaker.v against a model written in whole numbers. After each tick the sample is compared, then come accesses at random:
// samples into the queue, stores into the banks, the registers. The speaker's three wires are read as an I2S chip and as a right-justified one do it.
//   vvp build/sound_tb.vvp +seed=1 +frames=6000        +full: whole banks, one after the other, by DONE's interrupt
`timescale 1ns/1ps
module sound_tb;
    reg         clk = 0, snd = 0, reset = 1;
    always #10 clk = !clk;
    always #8  snd = !snd;                  // a frame is 205 ticks of clk, not 1,042
    reg         io_sel = 0, io_bank = 0, io_we = 0;
    reg  [1:0]  io_size = 2;
    reg  [14:0] io_addr = 0;
    reg  [63:0] io_wdata = 0;
    wire [31:0] io_rdata, sample;
    wire        io_ready, io_full, irq, tick, pa_en, hdmi_on, sample_new, bck, ws, din;
    wire [15:0] mono;
    // the third source: another sample as soon as one is taken, or none
    reg         m_ready = 0;
    reg  [31:0] m_d = 0, m_r;
    wire        m_take;
    integer     m_mode = 0, m_takes = 0, m_wanted = 0, thirds = 0;
    always @(posedge clk) if (m_take) begin
        m_takes = m_takes + 1; #1 m_r = $urandom; m_ready = (m_mode != 0) & (m_r[2:0] != 0); m_d = (m_mode == 2) ? {2{16'h7FFF ^ {16{m_r[3]}}}} : $urandom;
    end
    sound dut (.clk(clk), .reset(reset), .io_sel(io_sel), .io_bank(io_bank), .io_we(io_we), .io_size(io_size), .io_addr(io_addr), .io_wdata(io_wdata),
        .io_rdata(io_rdata), .io_ready(io_ready), .io_full(io_full), .irq(irq), .tick(tick), .mp3_ready(m_ready), .mp3(m_d), .mp3_take(m_take), .pa_en(pa_en), .hdmi_on(hdmi_on), .sample(sample), .sample_new(sample_new), .mono(mono));
    speaker out (.snd(snd), .mono(mono), .tick(tick), .bck(bck), .ws(ws), .din(din));
    integer     wrong = 0, seed = 1, frames = 6000, whole = 0, f, i, k, op;
    task bad(input [8*30-1:0] what); begin wrong = wrong + 1; if (wrong < 20) $display("frame %0d: %0s   WRONG", f, what); end endtask
    // ================================================================ the model
    integer     qv [0:63];                  // the queue, first at 0
    integer     qn = 0, from_q = 0, under = 0, bunder = 0, bank = 0, pos = 0, frac = 0, rate = 65536, half = 0, height = 0, len = 0, phase = 0, high = 1, blen = 0;
    integer     full = 0, done = 0, ctrl = 0, end_, size, src, was_l = 0, was_r = 0, now_l = 0, now_r = 0, l, r, t, unders = 0, bunders = 0, banks = 0, loud = 0, fulls = 0, irqs = 0;
    reg  [31:0] vol = 32'h8000_8000, qh, bh, mh;
    reg  [15:0] mem [0:16383];              // both banks in halves of a word
    reg  [15:0] m_now = 0, m_was = 0;
    function integer s16(input [15:0] x); s16 = (x > 32767) ? x - 65536 : x; endfunction
    function integer hold(input integer x); hold = (x > 32767) ? 32767 : (x < -32768) ? -32768 : x; endfunction
    function integer hold17(input integer x); hold17 = (x > 65535) ? 65535 : (x < -65536) ? -65536 : x; endfunction
    function integer down(input integer x, input integer n); down = x >>> n; endfunction                  // towards minus infinity
    function integer scale(input integer x, input integer v); reg signed [63:0] p; begin p = x; p = p * v; p = p >>> 15; scale = p; end endfunction
    function integer line(input integer a, input integer b, input integer fr); reg signed [63:0] p; begin p = b - a; p = p * fr; p = p >>> 16; line = a + p; end endfunction
    task model;                             // one tick
        begin
            frac = frac + rate;
            if (frac >= 65536) begin
                frac = frac - 65536; was_l = now_l; was_r = now_r; qh = 0; bh = 0; mh = m_ready ? m_d : 0; m_wanted = m_wanted + 1; thirds = thirds + m_ready;
                if (qn > 0) begin qh = qv[0]; for (k = 1; k < qn; k = k + 1) qv[k-1] = qv[k]; qn = qn - 1; from_q = 1; end
                else begin if (from_q) begin under = 1; unders = unders + 1; end from_q = 0; end
                if (ctrl[2] & full[bank]) begin
                    bh = ctrl[5] ? {mem[8192*bank + 2*pos + 1], mem[8192*bank + 2*pos]} : {2{mem[8192*bank + pos]}};
                    size = ctrl[5] ? 4096 : 8192; end_ = (blen == 0 | blen > size) ? size : blen;
                    pos = pos + 1;
                    if (pos >= end_) begin
                        pos = 0; full[bank] = 0; done[bank] = 1; bank = 1 - bank; banks = banks + 1;
                        if (!full[bank]) begin bunder = 1; bunders = bunders + 1; end
                    end
                end
                now_l = hold17(s16(qh[15:0]) + s16(bh[15:0]) + s16(mh[15:0])); now_r = hold17(s16(qh[31:16]) + s16(bh[31:16]) + s16(mh[31:16]));
            end
            t = (len != 0 & half != 0) ? (high ? height : -height) : 0;
            l = line(was_l, now_l, frac) + t; r = line(was_r, now_r, frac) + t;
            if (hold(l) != l | hold(r) != r) loud = loud + 1;
            l = hold(scale(hold(l), vol[15:0])); r = hold(scale(hold(r), vol[31:16]));
            if (len != 0 & half != 0) begin
                if (phase + 1 >= half) begin phase = 0; high = !high; end else phase = phase + 1;
                if (len != 24'hFFFFFF) len = len - 1;
            end
        end
    endtask
    // ================================================================ an access; stores go into the model
    reg  [31:0] got, must;
    reg         was_full;
    task access(input to_bank, input we, input [1:0] sz, input [14:0] a, input [63:0] d);
        begin
            @(posedge clk); #1 {io_sel, io_bank, io_we, io_size, io_addr, io_wdata} = {!to_bank, to_bank, we, sz, a, d};
            @(posedge clk); #1; while (!io_ready) begin @(posedge clk); #1; end
            got = io_rdata; was_full = io_full;
            @(posedge clk); #1 {io_sel, io_bank} = 2'b00; io_addr = $random; io_wdata = {$random, $random};
        end
    endtask
    task store(input [3:0] n, input [31:0] d);
        begin
            access(0, 1, 2, {9'd0, n, 2'b00}, {$random, d});
            if (was_full !== (n == 0 & qn == 64)) bad("exception 7"); fulls = fulls + was_full;
            case (n)
                0: if (qn < 64) begin qv[qn] = ctrl[5] ? d : {2{d[15:0]}}; qn = qn + 1; end
                1: if (d[3]) under = 0;
                2: begin ctrl = d[5:0]; if (!ctrl[2]) begin bank = 0; pos = 0; end end
                3: rate = d[16] ? 65536 : d[15:0];
                4: begin half = d[15:0]; height = d[30:16]; end
                5: begin len = d[23:0]; phase = 0; high = 1; end
                6: begin if (d[3]) bunder = 0; done = done & ~d[6:5]; end
                7: blen = d[13:0];
                8: full = full | d[1:0];
                9: vol = d;
            endcase
        end
    endtask
    task cell_(input [14:0] a, input [1:0] sz, input [63:0] d);
        begin
            access(1, 1, sz, a, d);
            if (sz == 3) for (k = 0; k < 4; k = k + 1) mem[{a[14:3], 2'd0} + k] = d[16*k +: 16];
            if (sz == 2) for (k = 0; k < 2; k = k + 1) mem[{a[14:2], 1'd0} + k] = d[16*k +: 16];
        end
    endtask
    task look(input [3:0] n);
        begin
            case (n)
                1: must = {16'd0, qn[7:0], 3'd0, len != 0 & half != 0, under[0], qn <= 32, qn == 64, qn == 0};
                2: must = ctrl;
                3: must = rate;
                4: must = {height[15:0], half[15:0]};
                5: must = len;
                6: must = {3'd0, pos[12:0], 9'd0, done[1:0], ctrl[2] & full[bank], bunder[0], bank[0], full[1:0]};
                7: must = blen;
                9: must = vol;
                default: must = 0;
            endcase
            access(0, 0, 2, {9'd0, n, 2'b00}, 64'd0);
            if (got !== must) begin bad("a register"); if (wrong < 20) $display("%0d: %h, not %h", n, got, must); end
        end
    endtask
    // ================================================================ the speaker: what it took at BCK's rising edges, over a whole frame
    reg  [63:0] wire_ = 0;
    reg         ws1 = 1, ws2 = 1;
    integer     bits = 0, heard = 0, listen = 1;
    reg  [31:0] slot;
    always @(posedge bck) begin
        ws2 = ws1; ws1 = ws; wire_ = {wire_[62:0], din}; bits = bits + 1;
        if (ws1 != ws2) begin                                   // WS has changed with this bit: the 32 before it are a slot
            slot = wire_[32:1];
            if (bits > 40 & heard > 1 & listen) begin
                if (slot[30:16] !== m_was[15:1] | slot[15:0] !== m_was) bad("the speaker");      // I2S one bit behind WS; and the last 16
            end
            if (!ws1) heard = heard + 1;
        end
    end
    // what the frame that begins now plays is the sample from before this tick
    always @(tick) begin #200 m_was = m_now; if (ws !== 0) bad("left first"); end
    // ================================================================
    reg  [31:0] rnd;
    reg         news;
    integer     m_before;
    initial begin
        if ($value$plusargs("seed=%d", seed)) ; if ($value$plusargs("frames=%d", frames)) ; whole = $test$plusargs("full");
        for (i = 0; i < 16384; i = i + 1) mem[i] = 0;
        for (i = 0; i < seed; i = i + 1) rnd = $random + $urandom;
        repeat (4) @(posedge clk); #1 reset = 0;
        f = -1; for (i = 0; i < 4096; i = i + 1) cell_({i[11:0], 3'd0}, 3, whole ? {$random, $random} : 64'd0);
        for (i = 0; i < 16; i = i + 1) look(i);
        @(tick);
        repeat (60) @(posedge clk);
        while (qn != 0 | now_l != 0) @(posedge clk);
        if (whole) begin store(3, 65536); store(2, 6'b111100); store(8, 3); store(7, seed[0] ? 0 : 5000); end
        for (f = 0; f < frames; f = f + 1) begin
            if (f % 200 == 0) m_mode = f / 200 % 4;            // 0 silent, 2 as loud as can be
            @(tick); news = sample_new; m_before = m_takes; op = m_wanted; model; op = m_wanted - op;
            i = 0; while (sample_new === news & i < 40) begin @(posedge clk); #1 i = i + 1; end
            if (i < 10 | i > 20) bad("the time that a sample takes");
            if (sample !== {r[15:0], l[15:0]}) begin bad("the sample"); if (wrong < 20) $display("%h, not %h", sample, {r[15:0], l[15:0]}); end
            if (m_takes - m_before != op) bad("the MP3 decoder's sample");
            m_now = down(l + r, 1); if (mono !== m_now) bad("the speaker's sample");
            repeat (4) @(posedge clk); #1;
            if (irq !== ((ctrl[1] & qn <= 32) | (ctrl[3] & done != 0))) bad("the interrupt"); irqs = irqs + irq;
            if (pa_en !== ctrl[0] | hdmi_on !== ctrl[4]) bad("the amplifier, HDMI");
            if (whole) begin
                if (irq) begin look(6);                                 // DONE: some new cells, READY, and the bit away
                    k = done[0] ? 0 : 1; op = k;
                    for (i = 0; i < 6; i = i + 1) begin rnd = $random; cell_({op[0], rnd[10:0], 3'd0}, 3, {$random, $random}); end
                    store(8, 1 << op); store(6, 32 << op);
                    if (banks == 5) store(2, 6'b001100);                // mono from here on
                end
            end else for (i = $urandom % 7; i > 0; i = i - 1) begin
                rnd = $random; op = $urandom % 64;
                if (op < 14 + 20 * (f / 500 % 2)) store(0, $random);
                else if (op < 38) cell_({rnd[14], rnd[13:3] & (rnd[20] ? 11'h7FF : 11'h00F), rnd[2] & (rnd[31:30] != 0), 2'd0}, (rnd[31:30] == 0) ? 2'd3 : (rnd[31:29] == 3'b111) ? 2'd1 : 2'd2, {$random, $random});
                else if (op < 44) store(8, rnd[1:0]);
                else if (op < 46) store(7, rnd[8] ? rnd[15:0] : rnd[5:0]);
                else if (op < 48) store(3, rnd[31] ? 65536 : rnd[30] ? rnd[16:0] : rnd[15:0]);
                else if (op < 50) store(4, {rnd[31:16], rnd[8] ? 16'd0 : 16'd1 + rnd[3:0]});
                else if (op < 52) store(5, (rnd[31:30] == 0) ? 24'hFFFFFF : rnd[7:0]);
                else if (op < 53) store(2, rnd[5:0] | {rnd[6], rnd[7] | rnd[8], 2'b00});
                else if (op < 54) store(9, rnd[8] ? 32'h8000_8000 : $random);
                else if (op < 56) store(1, rnd);
                else if (op < 58) store(6, rnd);
                else if (op < 59) begin access(1, 0, 3, {rnd[14:3], 3'd0}, 64'd0); if (got !== 0 | was_full !== 0) bad("reading a bank"); end
                else look(rnd[3:0]);
            end
        end
        // a store into the full queue around the very tick in which a sample is taken: either there was no room, or it is in
        listen = 0; store(3, 65536); store(2, 0);           // (the model does not play these samples)
        for (i = 0; i < 80; i = i + 1) access(0, 1, 2, 15'd0, 64'd0);
        for (k = 0; k < 12; k = k + 1) begin
            @(tick); repeat (k) @(posedge clk); access(0, 1, 2, 15'd0, 64'd0); op = was_full; fulls = fulls + op;
            repeat (20) @(posedge clk); access(0, 0, 2, 15'd4, 64'd0);
            if (got[15:8] !== 8'd64 - op[0]) bad("a store as a sample goes");
            access(0, 1, 2, 15'd0, 64'd0);
        end
        if (!whole & frames > 3000 & (unders < 5 | bunders < 5 | fulls < 5 | loud < 100 | banks < 20 | thirds < 1000)) bad("too little happened");
        if (whole & banks < 6) bad("too few banks");
        $display("sound: %0d frames, %0d banks played, %0d and %0d times too late, %0d times full, %0d samples too loud, %0d interrupts; %0d wrong",
            frames, banks, unders, bunders, fulls, loud, irqs, wrong);
        $finish;
    end
endmodule
