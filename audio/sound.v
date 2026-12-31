// sound.v: the sound of the flo64 computer, page 7000_5000, its two banks at 7003_0000 .. 7003_7FFF (audio.md). After flo32's audio.v.
//
//   48,000 times a second speaker.v asks for a sample (tick changes). Then, step by step, with one multiplier for all:
//     1        the position between two samples goes on by RATE / 65,536; is it past the next sample?
//     2        if so, a new one: the queue's, the bank's and the MP3 decoder's, added
//     3 .. 6   the straight line between the last two, left and right
//     7, 8     the tone comes to it; held at 16 bits
//     9 .. 12  times the volume, held at 16 bits
//     13       out: to HDMI, and (left + right) / 2 to the speaker
//
//   An access: its first tick puts it into registers (one), in the next it is done, and io_ready comes behind that.
module sound (
    input  wire         clk,
    input  wire         reset,
    input  wire         io_sel,             // the registers
    input  wire         io_bank,            // the banks: write only
    input  wire         io_we,
    input  wire [1:0]   io_size,
    input  wire [14:0]  io_addr,
    input  wire [63:0]  io_wdata,
    output reg  [31:0]  io_rdata,
    output reg          io_ready,
    output reg          io_full,            // DATA had no room: exception 7
    output reg          irq,
    input  wire         tick,               // changes 48,000 times a second, on another clock
    input  wire         mp3_ready,          // the third source: the MP3 decoder (mp3.v)
    input  wire [31:0]  mp3,
    output wire         mp3_take,
    output wire         pa_en,              // the speaker's amplifier
    output wire         hdmi_on,
    output reg  [31:0]  sample,             // right 31..16, left 15..0: stands until the next one
    output reg          sample_new,         // changes with each of them
    output reg  [15:0]  mono
);
    // ================================================================ the access
    reg         one, one_bank, we;
    reg  [1:0]  size;
    reg  [14:0] addr;
    reg  [63:0] wdata;
    always @(posedge clk) begin
        one      <= !reset & io_sel  & !one & !one_bank & !io_ready;
        one_bank <= !reset & io_bank & !one & !one_bank & !io_ready;
        io_ready <= !reset & (one | one_bank);
        {we, size, addr, wdata} <= {io_we, io_size, io_addr, io_wdata};
    end
    wire        ok = one & (size == 2'd2) & (addr[11:6] == 6'd0) & (addr[1:0] == 2'd0);
    wire [3:0]  n  = addr[5:2];
    wire        w  = ok & we;
    localparam [3:0] DATA = 0, STATUS = 1, CTRL = 2, RATE = 3, TONE = 4, LEN = 5, BSTATUS = 6, BLEN = 7, READY = 8, VOL = 9;

    reg         on, ie, play, bie, hdmi, stereo, under, bunder;
    reg  [16:0] rate;
    reg  [15:0] half, vol_l, vol_r;
    reg  [14:0] height;
    reg  [23:0] len;
    reg  [13:0] blen;
    reg  [1:0]  full, done;
    assign      pa_en = on, hdmi_on = hdmi;

    // ================================================================ the steps
    reg  [2:0]  t = 0;
    reg  [13:1] s = 0;                      // s[k]: this is step k
    wire        due = t[2] ^ t[1];
    always @(posedge clk) begin
        t <= {t[1:0], tick};
        s <= reset ? 13'd0 : {s[12:1], due};
    end
    reg  [15:0] between;
    reg         past;
    wire        next = s[2] & past;

    // ================================================================ the queue: 64 samples, right and left
    wire [31:0] head;
    reg  [31:0] q;
    wire        q_ready, q_full;
    wire [6:0]  used;
    fifo #(.BITS(6), .WIDTH(32)) queue (.clk(clk), .reset(reset), .put(w & (n == DATA)), .data(stereo ? wdata[31:0] : {2{wdata[15:0]}}),
        .take(next), .head(head), .ready(q_ready), .full(q_full), .used(used));
    wire        q_half = (used <= 7'd32);
    reg         from_queue;                 // the last sample came from there
    always @(posedge clk) q <= q_ready ? head : 32'd0;

    // ================================================================ the banks: cells of 64 bits, in two halves
    reg  [31:0] low  [0:4095] /* synthesis syn_ramstyle = "block_ram" */;
    reg  [31:0] high [0:4095] /* synthesis syn_ramstyle = "block_ram" */;
    reg         bank;                       // the one that plays, or is waited for
    reg  [12:0] pos;                        // its next sample
    wire [11:0] cell_ = {bank, stereo ? pos[11:1] : pos[12:2]};
    wire        odd   = stereo ? pos[0] : pos[1];
    reg  [31:0] low_q, high_q, b;
    wire        b_we  = one_bank & we & size[1];
    wire [31:0] word  = odd ? high_q : low_q;
    wire        plays = play & full[bank];
    always @(posedge clk) begin
        if (b_we & (size[0] | !addr[2])) low [addr[14:3]] <= wdata[31:0];
        if (b_we & (size[0] |  addr[2])) high[addr[14:3]] <= size[0] ? wdata[63:32] : wdata[31:0];
        low_q  <= low [cell_];
        high_q <= high[cell_];
        b      <= !plays ? 32'd0 : stereo ? word : {2{pos[0] ? word[31:16] : word[15:0]}};
    end
    // the last sample of a bank. (pos stands for hundreds of ticks)
    wire [13:0] most = stereo ? 14'd4096 : 14'd8192;
    reg  [13:0] count;
    reg         last;
    always @(posedge clk) begin
        count <= ((blen == 14'd0) | (blen > most)) ? most : blen;
        last  <= ({1'b0, pos} + 14'd1 >= count);
    end
    wire        ends  = next & plays & last;

    // ================================================================ the multiplier and what it is for
    reg  [31:0] d;                          // the MP3 decoder's
    always @(posedge clk) d <= mp3_ready ? mp3 : 32'd0;
    assign      mp3_take = next;
    reg  signed [17:0] ma, mb;
    reg  signed [35:0] mp;
    reg  signed [16:0] was_l, was_r, now_l, now_r;      // the last two samples, sums of three, held at 17 bits
    reg  signed [16:0] line_l, line_r;
    reg  signed [15:0] sum_l, sum_r, out_l;
    reg  [15:0] phase;
    reg         high_;                      // the tone's half
    reg         sounds;
    wire signed [17:0] wave = !sounds ? 18'sd0 : high_ ? {3'b000, height} : -$signed({3'b000, height});
    function [16:0] add(input signed [15:0] x, input signed [15:0] y, input signed [15:0] z);
        reg signed [17:0] a;
        begin a = x + y + z; add = (a[17] == a[16]) ? a[16:0] : {a[17], {16{!a[17]}}}; end
    endfunction
    function [15:0] hold(input signed [17:0] x);        // 16 bits hold it if the top 3 are the same
        hold = (x[17:15] == 3'b000 | x[17:15] == 3'b111) ? x[15:0] : {x[17], {15{!x[17]}}};
    endfunction
    wire [15:0] loud = (mp[33:30] == 4'b0000 | mp[33:30] == 4'b1111) ? mp[30:15] : {mp[33], {15{!mp[33]}}};
    wire signed [16:0] both = {out_l[15], out_l} + {loud[15], loud};
    wire signed [17:0] diff_l = now_l - was_l, diff_r = now_r - was_r;
    always @(posedge clk) begin
        if (s[1])  {past, between} <= {1'b0, between} + rate;
        if (next)  begin
            {was_l, was_r} <= {now_l, now_r};
            now_l <= add(q[15:0],  b[15:0],  d[15:0]);
            now_r <= add(q[31:16], b[31:16], d[31:16]);
        end
        mp <= ma * mb;
        if (s[3])  begin ma <= diff_l; mb <= {2'b00, between}; end
        if (s[4])  ma <= diff_r;
        if (s[5])  line_l <= was_l + $signed(mp[32:16]);
        if (s[6])  line_r <= was_r + $signed(mp[32:16]);
        if (s[7])  sum_l  <= hold(line_l + wave);
        if (s[8])  sum_r  <= hold(line_r + wave);
        if (s[9])  begin ma <= {{2{sum_l[15]}}, sum_l}; mb <= {2'b00, vol_l}; end
        if (s[10]) begin ma <= {{2{sum_r[15]}}, sum_r}; mb <= {2'b00, vol_r}; end
        if (s[11]) out_l <= loud;
        if (s[12]) begin sample <= {loud, out_l}; mono <= both[16:1]; end
        if (s[13]) sample_new <= !sample_new;           // (sample stands already)
        if (reset) begin
            {past, between} <= 17'd0; {was_l, was_r, now_l, now_r} <= 68'd0; sample <= 32'd0; mono <= 16'd0; sample_new <= 1'b0;
        end
    end

    // ================================================================ the registers
    always @(posedge clk) begin
        io_full  <= w & (n == DATA) & q_full & !next;
        io_rdata <= 32'd0;
        if (ok & !we)
            case (n)
                STATUS:  io_rdata <= {16'd0, 1'b0, used, 3'd0, sounds, under, q_half, q_full, !q_ready};
                CTRL:    io_rdata <= {26'd0, stereo, hdmi, bie, play, ie, on};
                RATE:    io_rdata <= {15'd0, rate};
                TONE:    io_rdata <= {1'b0, height, half};
                LEN:     io_rdata <= {8'd0, len};
                BSTATUS: io_rdata <= {3'd0, pos, 9'd0, done, plays, bunder, bank, full};
                BLEN:    io_rdata <= {18'd0, blen};
                VOL:     io_rdata <= {vol_r, vol_l};
                default: ;
            endcase
        irq    <= (ie & q_half) | (bie & (done != 2'd0));
        sounds <= (len != 24'd0) & (half != 16'd0);
        if (next) begin
            from_queue <= q_ready;
            if (from_queue & !q_ready) under <= 1'b1;
            if (plays) begin
                pos <= last ? 13'd0 : pos + 1'b1;
                if (last) begin
                    bank <= !bank;
                    if (!full[!bank] & !(w & (n == READY) & wdata[!bank])) bunder <= 1'b1;
                end
            end
        end
        if (!play) begin bank <= 1'b0; pos <= 13'd0; end
        if (s[13] & sounds) begin
            if (phase >= half - 16'd1) begin phase <= 16'd0; high_ <= !high_; end else phase <= phase + 1'b1;
            if (len != 24'hFF_FFFF) len <= len - 1'b1;
        end
        // a bank that ends is empty and DONE; READY and the end win over the program's clear
        full <= (full & ~({1'b0, ends} << bank)) | ((w & (n == READY)) ? wdata[1:0] : 2'd0);
        done <= (done & ~((w & (n == BSTATUS)) ? wdata[6:5] : 2'd0)) | ({1'b0, ends} << bank);
        if (w)
            case (n)
                STATUS:  if (wdata[3] & !(next & from_queue & !q_ready)) under <= 1'b0;
                CTRL:    {stereo, hdmi, bie, play, ie, on} <= wdata[5:0];
                RATE:    rate <= wdata[16] ? 17'h1_0000 : wdata[16:0];
                TONE:    {height, half} <= wdata[30:0];
                LEN:     begin len <= wdata[23:0]; phase <= 16'd0; high_ <= 1'b1; end
                BSTATUS: if (wdata[3] & !(ends & !full[!bank])) bunder <= 1'b0;
                BLEN:    blen <= wdata[13:0];
                VOL:     {vol_r, vol_l} <= wdata[31:0];
                default: ;
            endcase
        if (reset) begin
            {stereo, hdmi, bie, play, ie, on, under, bunder, from_queue, bank, irq, sounds, io_full} <= 13'd0;
            rate <= 17'h1_0000; {height, half} <= 31'd0; len <= 24'd0; blen <= 14'd0; {vol_r, vol_l} <= 32'h8000_8000;
            full <= 2'd0; done <= 2'd0; pos <= 13'd0; phase <= 16'd0; high_ <= 1'b1;
        end
    end
endmodule
