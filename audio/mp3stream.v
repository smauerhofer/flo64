// mp3stream.v: the stream's part of the MP3 decoder (mp3.md): from the file's bytes to the 576 values of a channel, which mp3filter.v takes on.
//   As mp3model.c, bit for bit. One thing after the other; a granule of a channel takes 5,000 to 25,000 ticks of the 300,000.
//
//   input 4 KB -> a header that fits -> side data -> the frame's main data into the reservoir (2 KB) -> scale factors -> Huffman, x^(4/3), scaling
//   -> stereo -> the filters, channel by channel
//
//   The values are written where they belong for the filters (a walker for each channel knows the order of short blocks), so nothing is moved.
module mp3stream (
    input  wire        clk,
    input  wire        reset,               // also: everything empty. The filters need it at the same time
    // the bytes; only while room != 0
    input  wire        in_we,
    input  wire [7:0]  in_d,
    output wire [12:0] room,
    input  wire        ended,               // no more bytes come
    output reg         done,                // and all of them are used up
    // for the program
    output reg         synced,
    output reg  [31:0] header,              // of the last frame
    output reg         good, bad,           // one tick: a frame decoded, left out
    // the filters
    input  wire        out_ready,           // there is room for a granule's samples, 576 of each channel
    output reg         f_clear,
    output reg         f_start,
    output reg  [6:0]  f_go,
    input  wire        f_busy,
    output reg         x_we,
    output reg  [10:0] x_at,
    output reg  [31:0] x_d,
    input  wire [31:0] x_q
);
    localparam [11:0] FREE = 12'd1537;      // a frame of free format is shorter. The reservoir's 511 and a frame must fit into 2 KB
    localparam [9:0]  ROOT = 10'd257, PAN = 10'd269, PAN2 = 10'd276;            // in the table of numbers

    localparam [5:0] LOOK = 0, HDR = 1, HEAD = 2, FREE1 = 3, FREE2 = 4, SIZE = 5, FIT = 6, NEXT = 7, CLR = 8, SIDE = 9, SEEK = 10, BITS = 11,
        FIELD = 12, STORE = 13, CHECK = 14, COPY = 15, COPIED = 16, GRAN = 17, GRAN1 = 18, SPLIT = 19, DIGIT = 20, PART = 21, SF = 22, SFW = 23,
        HUF = 24, PAIR = 25, TREE1 = 26, TREE2 = 27, LEAF = 28, LIN = 29, SIGN = 30, VALUES = 31, PUT = 32, CALC = 33, HEND = 34,
        ST = 35, ST1 = 36, FILT = 37, FILT1 = 38, FILT2 = 39, FRAME = 40, WALK = 41, NEXTV = 42, SIGN4 = 43;
    reg  [5:0]  st, ret, ret2;              // where HDR, BITS go on; where SEEK, WALK go on
    reg  [4:0]  c;                          // counts ticks within a state

    // ================================================================ the input and the reservoir
    reg  [7:0]  in_ram [0:4095]   /* synthesis syn_ramstyle = "block_ram" */;
    reg  [7:0]  main_ram [0:2047] /* synthesis syn_ramstyle = "block_ram" */;
    reg  [12:0] wr, rd;                     // the next byte to write; where the search or the frame stands
    wire [12:0] avail = wr - rd;
    assign      room  = 13'd4096 - avail;
    reg  [11:0] ba;                         // the byte that is read
    reg  [7:0]  in_q, main_q;
    reg         m_we;
    reg  [10:0] mw, m_at;                   // the reservoir's end
    reg  [8:0]  kept;                       // how many bytes before it may be used: up to 511
    always @(posedge clk) begin
        if (in_we) in_ram[wr[11:0]] <= in_d;
        in_q   <= in_ram[ba];
        if (m_we) main_ram[m_at] <= in_q;
        main_q <= main_ram[ba[10:0]];
        if (reset) wr <= 13'd0; else if (in_we) wr <= wr + 1'b1;
    end

    // ================================================================ the reader: a bit a tick
    reg         from_main;
    reg  [14:0] bp;                         // the next bit
    reg  [7:0]  cur;
    reg  signed [13:0] left;                // the granule's bits that are left; behind them only zeros come
    reg  [3:0]  need;                       // BITS: so many bits into acc
    reg  [12:0] acc;
    wire        more = !left[13] & (left != 14'd0);
    wire        a_bit = cur[~bp[2:0]] & more;
    wire        take = ((st == BITS) & (need != 4'd0)) | (st == TREE1);
    wire [7:0]  byte_q = from_main ? main_q : in_q;

    // ================================================================ the header
    reg  [31:0] cand, h;                    // the four bytes that were read; this frame's
    reg  [11:0] k, free_len, len;
    reg  [11:0] size_rom [0:127] /* synthesis syn_romstyle = "distributed_rom" */;
    initial $readmemh("build/mp3_size.hex", size_rom);
    function valid(input [31:0] x);
        valid = (x[31:24] == 8'hFF) & ((x[23:16] & 8'hF6) == 8'hF2) & (x[15:12] != 4'd15) & (x[11:10] != 2'd3);
    endfunction
    function like(input [31:0] a, input [31:0] x);
        like = valid(x) & (a[23:17] == x[23:17]) & (a[11:10] == x[11:10]) & ((a[15:12] == 4'd0) == (x[15:12] == 4'd0));
    endfunction
    wire        v1    = h[19];
    wire [2:0]  rate  = v1 ? 3'd3 + h[11:10] : {1'b0, h[11:10]};
    wire        two   = (h[7:6] != 2'd3);
    wire        joint = (h[7:6] == 2'd1);
    wire        ms    = joint & h[5];
    wire        is    = joint & h[4];
    wire [5:0]  have  = 6'd4 + (h[16] ? 6'd0 : 6'd2) + (v1 ? (two ? 6'd32 : 6'd17) : (two ? 6'd17 : 6'd9));      // header, CRC and side data

    // ================================================================ the side data
    localparam [4:0] BEGIN_ = 0, PRIVATE = 1, SCFSI0 = 2, SCFSI1 = 3, LENGTH = 4, BIG = 5, GAIN = 6, COMPRESS = 7, SWITCH = 8, TYPE = 9, MIXED = 10,
        TAB0 = 11, TAB1 = 12, TAB2 = 13, REG0 = 14, REG1 = 15, SUB0 = 16, SUB1 = 17, SUB2 = 18, PRE = 19, SCALE = 20, COUNT1 = 21;
    reg  [4:0]  field;
    reg  [8:0]  begin_;
    reg  [3:0]  scfsi0, scfsi1;
    reg         gr, ch, wrong;
    reg  [13:0] sum;
    // one granule of a channel
    reg  [11:0] g_length;
    reg  [8:0]  g_big, g_compress;
    reg  [7:0]  g_gain;
    reg         g_switch, g_mixed, g_pre, g_scale, g_count1;
    reg  [1:0]  g_type;
    reg  [14:0] g_tab;                      // 14..10 region 0
    reg  [3:0]  g_reg0;
    reg  [2:0]  g_reg1;
    reg  [8:0]  g_sub;                      // 8..6 window 0
    wire [75:0] g_all = {g_length, g_big, g_compress, g_gain, g_switch, g_mixed, g_pre, g_scale, g_count1, g_type, g_tab, g_reg0, g_reg1, g_sub};
    reg  [75:0] g_ram [0:3] /* synthesis syn_ramstyle = "distributed_ram" */;
    wire [75:0] g_q = g_ram[{gr, ch}];
    always @(posedge clk) if ((st == STORE) & (field == COUNT1)) g_ram[{gr, ch}] <= {g_all[75:34], acc[0], g_all[32:0]};
    wire [1:0]  g_kind = (g_type != 2'd2) ? 2'd0 : g_mixed ? 2'd1 : 2'd2;                 // long, mixed, short
    reg  [3:0]  f_need;
    always @(*)
        case (field)
            BEGIN_: f_need = v1 ? 4'd9 : 4'd8;
            PRIVATE: f_need = v1 ? (two ? 4'd3 : 4'd5) : (two ? 4'd2 : 4'd1);
            SCFSI0, SCFSI1, REG0: f_need = 4'd4;
            LENGTH: f_need = 4'd12;
            BIG: f_need = 4'd9;
            GAIN: f_need = 4'd8;
            COMPRESS: f_need = v1 ? 4'd4 : 4'd9;
            TYPE: f_need = 4'd2;
            TAB0, TAB1, TAB2: f_need = 4'd5;
            REG1, SUB0, SUB1, SUB2: f_need = 4'd3;
            default: f_need = 4'd1;
        endcase
    reg  signed [12:0] fresh;               // the frame's bytes behind the side data
    reg  [12:0] copy;
    wire        enough = (kept >= begin_);
    wire [8:0]  old    = enough ? begin_ : kept;
    wire [13:0] now    = old + {1'b0, fresh};
    wire signed [16:0] offered = $signed({fresh + $signed({4'd0, begin_}), 3'b000});

    // ================================================================ the walkers: where a value belongs, one for each channel
    reg         w_load;                     // of channel ch, with its granule's kind
    reg         w_back;                     // both, to the beginning
    reg  [1:0]  w_step;
    reg         w_turn, w_turn1;
    wire [5:0]  fetch0, fetch1, band0, band1;
    wire [9:0]  at0, at1;
    wire [1:0]  win0, win1, kind0, kind1;
    wire        last0, last1;
    reg  [7:0]  band_rom [0:1023] /* synthesis syn_romstyle = "block_rom" */;
    initial $readmemh("build/mp3_band.hex", band_rom);
    reg  [7:0]  band_q;
    wire [1:0]  f_kind = w_turn ? kind1 : kind0;
    wire [4:0]  f_row  = {f_kind, 2'b00} + {f_kind, 1'b0} + rate;                         // 6 * kind + rate
    always @(posedge clk) begin
        w_turn <= !w_turn & !reset; w_turn1 <= w_turn;
        band_q <= band_rom[{f_row, 5'd0} + {f_row, 3'd0} + (w_turn ? fetch1 : fetch0)];
    end
    mp3walker walk0 (.clk(clk), .load(w_load & !ch), .back(w_back), .kind_in(g_kind), .longs(v1 ? 6'd8 : 6'd6), .next_we(!w_turn1), .next_d(band_q),
        .step(w_step[0]), .fetch(fetch0), .kind(kind0), .band(band0), .at(at0), .win(win0), .last(last0));
    mp3walker walk1 (.clk(clk), .load(w_load &  ch), .back(w_back), .kind_in(g_kind), .longs(v1 ? 6'd8 : 6'd6), .next_we( w_turn1), .next_d(band_q),
        .step(w_step[1]), .fetch(fetch1), .kind(kind1), .band(band1), .at(at1), .win(win1), .last(last1));
    wire [5:0]  band = ch ? band1 : band0;
    wire [9:0]  at   = ch ? at1 : at0;
    wire [1:0]  win  = ch ? win1 : win0;
    wire        last = ch ? last1 : last0;
    wire [5:0]  longs = (g_kind == 2'd0) ? 6'd22 : (g_kind == 2'd2) ? 6'd0 : v1 ? 6'd8 : 6'd6;
    wire [5:0]  bands = (g_kind == 2'd0) ? 6'd22 : (g_kind == 2'd2) ? 6'd39 : v1 ? 6'd38 : 6'd36;
    reg  [9:0]  num;                        // values written
    wire        full = num[9] & num[6];     // 576

    // ================================================================ the scale factors; for the right channel also the positions for intensity
    reg  [5:0]  sf_ram [0:127] /* synthesis syn_ramstyle = "distributed_ram" */;          // {channel, band}: 5 not a position, 4..0
    reg  [4:0]  part_rom [0:127] /* synthesis syn_romstyle = "distributed_rom" */;        // {kind, case, i}
    initial $readmemh("build/mp3_part.hex", part_rom);
    reg  [2:0]  sz [0:3];
    reg  [5:0]  sf_n;                       // how many there are
    reg  [4:0]  sf_c;
    reg  [1:0]  sf_i;
    reg  [2:0]  mod_k;                      // the case of MPEG-2
    reg  [8:0]  rem, quo;
    wire        right_is = is & ch;
    wire [3:0]  scfsi = (gr & (g_type != 2'd2)) ? (ch ? scfsi1 : scfsi0) : 4'd0;
    reg  [2:0]  mod;
    reg  [8:0]  mods;
    always @(*) begin
        case (mod_k)
            3'd0: mods = 9'd400;  3'd1: mods = 9'd100;  3'd3: mods = 9'd180;  3'd4: mods = 9'd64;  default: mods = 9'd12;
        endcase
        case ({mod_k, sf_i})
            {3'd0, 2'd0}, {3'd0, 2'd1}, {3'd1, 2'd0}, {3'd1, 2'd1}, {3'd3, 2'd0}: mod = 3'd5;
            {3'd3, 2'd1}, {3'd3, 2'd2}: mod = 3'd6;
            {3'd2, 2'd1}, {3'd5, 2'd1}: mod = 3'd3;
            {3'd1, 2'd3}, {3'd2, 2'd2}, {3'd2, 2'd3}, {3'd3, 2'd3}, {3'd4, 2'd3}, {3'd5, 2'd2}, {3'd5, 2'd3}: mod = 3'd1;
            default: mod = 3'd4;
        endcase
    end
    reg  [3:0]  slen;                       // {the first two, the last two} of MPEG-1
    always @(*)
        case (g_compress[3:0])
            4'd0: slen = 4'd0;   4'd1: slen = 4'd1;   4'd2: slen = 4'd2;   4'd3: slen = 4'd3;   4'd4: slen = 4'd12;  4'd5: slen = 4'd5;
            4'd6: slen = 4'd6;   4'd7: slen = 4'd7;   4'd8: slen = 4'd9;   4'd9: slen = 4'd10;  4'd10: slen = 4'd11; 4'd11: slen = 4'd13;
            4'd12: slen = 4'd14; 4'd13: slen = 4'd15; default: slen = 4'd0;
        endcase
    wire        big_slen = (g_compress[3:0] >= 4'd14);      // 4 2, 4 3
    wire [4:0]  all_ones = (5'd1 << sz[sf_i]) - 1'b1;
    wire        illegal  = !v1 & (sz[sf_i] != 3'd0) & (acc[4:0] == all_ones);
    always @(posedge clk) if (st == SFW) sf_ram[{ch, sf_n}] <= {illegal, acc[4:0]};

    // the exponent of the band in quarters: two ticks after the band
    wire        stereo_ = (st == ST) | (st == ST1);
    wire [1:0]  blocks  = (g_kind == 2'd0) ? 2'd1 : 2'd3;
    wire        lastb   = (band + blocks >= bands);
    reg  [5:0]  sf_q;
    reg         sf_there;
    reg  [1:0]  pre_q;
    reg  signed [10:0] quarter;
    wire [5:0]  sfv = (sf_there ? {1'b0, sf_q[4:0]} : 6'd0) + pre_q;
    wire [2:0]  sub = (win == 2'd0) ? g_sub[8:6] : (win == 2'd1) ? g_sub[5:3] : g_sub[2:0];
    always @(posedge clk) begin
        sf_q     <= sf_ram[{ch, (stereo_ & lastb) ? band - blocks : band}];
        sf_there <= (band < sf_n);
        pre_q    <= (g_pre & (g_kind == 2'd0) & (band >= 6'd11) & (band <= 6'd20)) ? ((band < 6'd15) ? 2'd1 : ((band < 6'd17) | (band == 6'd20)) ? 2'd2 : 2'd3) : 2'd0;
        quarter  <= $signed({3'd0, g_gain}) - (ms ? 11'sd212 : 11'sd210) - $signed({3'd0, g_scale ? {sfv, 2'b00} : {1'b0, sfv, 1'b0}})
                    - ((band >= longs) ? $signed({5'd0, sub, 3'b000}) : 11'sd0);
    end

    // ================================================================ Huffman
    reg  [8:0]  tree_rom [0:4095] /* synthesis syn_romstyle = "block_rom" */;
    reg  [15:0] start_rom [0:63]  /* synthesis syn_romstyle = "distributed_rom" */;
    initial $readmemh("build/mp3_tree.hex", tree_rom);
    initial $readmemh("build/mp3_start.hex", start_rom);
    reg  [8:0]  tree_q;
    reg  [10:0] node;
    reg  [15:0] head;                       // of the table: 15 none, 14..11 linbits, 10..0 its first node
    reg  [8:0]  pairs;
    reg         quad;
    reg  [1:0]  region;
    reg  [7:0]  in_region;
    reg  [6:0]  top0, top1, top2;           // behind the last band that is not all 0, for each window
    wire [1:0]  topx = (g_kind == 2'd2) ? win : 2'd0;
    wire [6:0]  top  = (topx == 2'd0) ? top0 : (topx == 2'd1) ? top1 : top2;
    reg  [13:0] v0, v1_, v2, v3;            // the values to be written, v0 first
    reg  [3:0]  neg;                        // 3: v0's sign
    reg  [2:0]  vals;                       // how many
    reg  [1:0]  vi;
    always @(posedge clk) if (st == TREE1) tree_q <= tree_rom[{node, a_bit}];

    // ================================================================ the multiplier and its numbers
    reg  [26:0] num_rom [0:511] /* synthesis syn_romstyle = "block_rom" */;
    initial $readmemh("build/mp3_num.hex", num_rom);
    reg  [8:0]  na;
    reg  [26:0] nq;
    reg  signed [35:0] ma;
    reg  signed [26:0] mb;
    reg  signed [62:0] m1, m2;             // 36 x 27 bits: one multiplier
    always @(posedge clk) begin
        nq <= num_rom[na];
        m1 <= ma * mb;
        m2 <= m1;
    end
    // CALC: v0^(4/3) * 2^(quarter / 4)
    reg  [13:0] nx;                         // brought to 256 .. 511
    reg  signed [3:0] ns;                   // by so many places
    reg  [4:0]  nrest;
    reg  [26:0] p;
    reg  [3:0]  s3;                         // 16 * ns / 12: 4 * the rest of ns / 3
    reg  signed [4:0] s12;                  // and the whole part
    wire signed [10:0] s_whole = {{6{s12[4]}}, s12};
    always @(*)
        case (ns)
            -4'sd8: {s12, s3} = {-5'sd11, 4'd4};    // -128 = -11 * 12 + 4
            -4'sd7: {s12, s3} = {-5'sd10, 4'd8};
            -4'sd6: {s12, s3} = {-5'sd8, 4'd0};
            -4'sd5: {s12, s3} = {-5'sd7, 4'd4};
            -4'sd4: {s12, s3} = {-5'sd6, 4'd8};
            -4'sd3: {s12, s3} = {-5'sd4, 4'd0};
            -4'sd2: {s12, s3} = {-5'sd3, 4'd4};
            -4'sd1: {s12, s3} = {-5'sd2, 4'd8};
            4'sd1:  {s12, s3} = {5'sd1, 4'd4};
            4'sd2:  {s12, s3} = {5'sd2, 4'd8};
            4'sd3:  {s12, s3} = {5'sd4, 4'd0};
            4'sd4:  {s12, s3} = {5'sd5, 4'd4};
            4'sd5:  {s12, s3} = {5'sd6, 4'd8};
            default: {s12, s3} = 9'd0;
        endcase
    wire [4:0]  tw   = {quarter[1:0], 1'b0} + quarter[1:0] + s3;                          // twelfths
    wire        over = (tw >= 5'd12);
    reg  [3:0]  root;
    reg  signed [10:0] places;              // to the right
    reg  [53:0] sh;

    function [31:0] hold(input signed [40:0] v);
        hold = (&v[40:31] | ~|v[40:31]) ? v[31:0] : {v[40], {31{!v[40]}}};
    endfunction
    wire signed [40:0] m24 = (m2 + 63'sd8388608) >>> 24;

    // ================================================================ stereo
    reg  signed [31:0] l, r;
    reg  signed [26:0] c1, c2;
    wire        dflt = lastb & (top + blocks > band);                                     // the last band: the one before it was not empty
    wire [4:0]  pos_ = dflt ? (v1 ? 5'd3 : 5'd0) : sf_q[4:0];
    reg  [4:0]  pos;
    reg         by_is;
    wire [4:0]  half = (pos + 1'b1) >> 1;
    wire signed [7:0] f = (ms ? 8'sd2 : 8'sd0) - $signed({2'b00, g_compress[0] ? {half, 1'b0} : {1'b0, half}});    // the right one's exponent in quarters
    wire [3:0]  f3   = {1'b0, f[1:0], 1'b0} + f[1:0];
    wire [3:0]  fdn  = -(f >>> 2);
    wire signed [32:0] plus = l + r, less = l - r;

    // ================================================================ the work
    wire [2:0]  next_vals = vals - 1'b1;
    always @(posedge clk) begin
        x_we <= 1'b0; good <= 1'b0; bad <= 1'b0; f_clear <= 1'b0; f_start <= 1'b0; w_load <= 1'b0; w_back <= 1'b0; w_step <= 2'b00; m_we <= 1'b0;
        c <= c + 1'b1;
        if (take) begin
            acc <= {acc[11:0], a_bit}; bp <= bp + 1'b1; left <= left - 1'b1;
            if (&bp[2:0]) begin cur <= byte_q; ba <= ba + 1'b1; end
        end
        case (st)
            // ------------------------------------------------ a header that fits
            LOOK: begin
                c <= 5'd0; ba <= rd[11:0]; ret <= HEAD;
                if (avail >= 13'd4) begin st <= HDR; done <= 1'b0; end
                else done <= ended;
            end
            HDR: begin                      // four bytes from ba on
                ba <= ba + 1'b1;
                if (c != 5'd0) cand <= {cand[23:0], in_q};
                if (c == 5'd4) st <= ret;
            end
            HEAD: if (!valid(cand) | (synced & !like(header, cand))) begin synced <= 1'b0; rd <= rd + 1'b1; st <= LOOK; end
                  else begin
                      h <= cand; k <= 12'd24;
                      st <= (!synced & (cand[15:12] == 4'd0)) ? FREE1 : SIZE;
                  end
            FREE1: begin                    // free format: the next header like this one says how long a frame is
                c <= 5'd0; ba <= rd[11:0] + k; ret <= FREE2;
                if (k == FREE) begin rd <= rd + 1'b1; st <= LOOK; end
                else if (avail >= k + 13'd4) st <= HDR;
                else if (ended) begin rd <= rd + 1'b1; st <= LOOK; end
            end
            FREE2: if (like(h, cand)) begin free_len <= k - h[9]; st <= SIZE; end
                   else begin k <= k + 1'b1; st <= FREE1; end
            SIZE: begin len <= ((h[15:12] == 4'd0) ? free_len : size_rom[{v1, h[11:10], h[15:12]}]) + h[9]; st <= FIT; end
            FIT: begin
                c <= 5'd0; ba <= rd[11:0] + len; ret <= NEXT;
                if (avail >= len + (synced ? 13'd0 : 13'd4)) st <= synced ? SIDE : HDR;
                else if (ended) begin
                    if (avail >= {1'b0, len}) st <= CLR;
                    else begin synced <= 1'b0; rd <= rd + 1'b1; st <= LOOK; end
                end
            end
            NEXT: begin
                c <= 5'd0;
                if (like(h, cand)) st <= CLR; else begin rd <= rd + 1'b1; st <= LOOK; end
            end
            CLR: begin                      // the first one: the filters forget what was
                f_clear <= (c == 5'd0); kept <= 9'd0; synced <= 1'b1;
                if (c == 5'd4) c <= 5'd4;
                if ((c == 5'd4) & !f_busy) st <= SIDE;
            end
            // ------------------------------------------------ the side data
            SIDE: begin
                header <= h; from_main <= 1'b0; bp <= {rd[11:0], 3'b000} + (h[16] ? 15'd32 : 15'd48); left <= 14'sd4095;
                {gr, ch, wrong} <= 3'b000; sum <= 14'd0; field <= BEGIN_; scfsi0 <= 4'd0; scfsi1 <= 4'd0;
                fresh <= $signed({1'b0, len}) - $signed({7'd0, have});
                c <= 5'd0; st <= SEEK; ret2 <= FIELD;
            end
            SEEK: begin                     // the reader to bp
                if (c == 5'd0) ba <= bp[14:3];
                if (c == 5'd2) begin cur <= byte_q; ba <= ba + 1'b1; end
                if (c == 5'd4) st <= ret2;
            end
            FIELD: begin need <= f_need; acc <= 13'd0; st <= BITS; ret <= STORE; end
            BITS: if (need != 4'd0) need <= need - 1'b1; else st <= ret;
            STORE: begin
                st <= FIELD; field <= field + 1'b1;
                case (field)
                    BEGIN_: begin_ <= acc[8:0];
                    PRIVATE: if (!v1) field <= LENGTH;
                    SCFSI0: begin scfsi0 <= acc[3:0]; if (!two) field <= LENGTH; end
                    SCFSI1: scfsi1 <= acc[3:0];
                    LENGTH: begin g_length <= acc[11:0]; sum <= sum + acc[11:0]; end
                    BIG: begin g_big <= acc[8:0]; if (acc[8:0] > 9'd288) wrong <= 1'b1; end
                    GAIN: g_gain <= acc[7:0];
                    COMPRESS: g_compress <= acc[8:0];
                    SWITCH: begin
                        g_switch <= acc[0]; g_type <= 2'd0; g_mixed <= 1'b0; g_sub <= 9'd0; g_tab <= 15'd0; g_reg0 <= 4'd7; g_reg1 <= 3'd7;
                        g_pre <= !v1 & (g_compress >= 9'd500);
                        if (!acc[0]) field <= TAB0;
                    end
                    TYPE: begin g_type <= acc[1:0]; if (acc[1:0] == 2'd0) wrong <= 1'b1; end
                    MIXED: begin g_mixed <= acc[0]; if ((g_type == 2'd2) & !acc[0]) g_reg0 <= 4'd8; end
                    TAB0: g_tab[14:10] <= acc[4:0];
                    TAB1: begin g_tab[9:5] <= acc[4:0]; if (g_switch) field <= SUB0; end
                    TAB2: g_tab[4:0] <= acc[4:0];
                    REG0: g_reg0 <= acc[3:0];
                    REG1: begin g_reg1 <= acc[2:0]; field <= v1 ? PRE : SCALE; end
                    SUB0: g_sub[8:6] <= acc[2:0];
                    SUB1: g_sub[5:3] <= acc[2:0];
                    SUB2: begin g_sub[2:0] <= acc[2:0]; field <= v1 ? PRE : SCALE; end
                    PRE: g_pre <= acc[0];
                    SCALE: g_scale <= acc[0];
                    default: begin          // COUNT1: the granule is whole
                        field <= LENGTH;
                        if (two & !ch) ch <= 1'b1;
                        else begin ch <= 1'b0; if (v1 & !gr) gr <= 1'b1; else st <= CHECK; end
                    end
                endcase
            end
            CHECK: begin
                gr <= 1'b0; ch <= 1'b0; c <= 5'd0;
                ba <= rd[11:0] + have; copy <= fresh;
                if (wrong | fresh[12] | ($signed({3'b000, sum}) > offered)) begin bad <= 1'b1; synced <= 1'b0; rd <= rd + 1'b1; st <= LOOK; end
                else begin
                    st <= COPY; from_main <= 1'b1;
                    bp <= {1'b0, mw - {2'b00, begin_}, 3'b000};
                end
            end
            COPY: begin                     // a byte a tick into the reservoir; the first is there after one
                ba <= ba + 1'b1;
                if (copy != 13'd0) begin m_we <= 1'b1; m_at <= mw; mw <= mw + 1'b1; copy <= copy - 1'b1; end
                else st <= COPIED;
            end
            COPIED: begin
                rd <= rd + len; kept <= (now > 14'd511) ? 9'd511 : now[8:0];
                c <= 5'd0; ret2 <= GRAN; st <= enough ? SEEK : LOOK; bad <= !enough;
            end
            // ------------------------------------------------ a granule of a channel: the scale factors' sizes
            GRAN: begin
                {g_length, g_big, g_compress, g_gain, g_switch, g_mixed, g_pre, g_scale, g_count1, g_type, g_tab, g_reg0, g_reg1, g_sub} <= g_q;
                st <= GRAN1;
            end
            GRAN1: begin
                left <= {2'b00, g_length}; w_load <= 1'b1; num <= 10'd0; {top0, top1, top2} <= 21'd0;
                pairs <= g_big; region <= 2'd0; in_region <= {4'd0, g_reg0} + 1'b1;
                sf_n <= 6'd0; sf_i <= v1 ? 2'd0 : 2'd3; mod_k <= right_is ? 3'd3 : 3'd0; rem <= right_is ? {1'b0, g_compress[8:1]} : g_compress; quo <= 9'd0;
                sz[0] <= big_slen ? 3'd4 : {1'b0, slen[3:2]}; sz[1] <= big_slen ? 3'd4 : {1'b0, slen[3:2]};
                sz[2] <= big_slen ? {2'b01, g_compress[0]} : {1'b0, slen[1:0]}; sz[3] <= big_slen ? {2'b01, g_compress[0]} : {1'b0, slen[1:0]};
                st <= v1 ? PART : SPLIT;
            end
            SPLIT: if (rem >= mods) begin rem <= rem - mods; mod_k <= mod_k + 1'b1; end else st <= DIGIT;
            DIGIT: if (rem >= mod) begin rem <= rem - mod; quo <= quo + 1'b1; end
                   else begin
                       sz[sf_i] <= rem[2:0]; rem <= quo; quo <= 9'd0; sf_i <= sf_i - 1'b1;
                       if (sf_i == 2'd0) begin sf_i <= 2'd0; st <= PART; end
                   end
            PART: begin sf_c <= part_rom[{g_kind, v1 ? 3'd0 : mod_k + 3'd1, sf_i}]; st <= SF; end
            SF: begin
                need <= {1'b0, sz[sf_i]}; acc <= 13'd0; ret <= SFW;
                if (sf_c == 5'd0) begin sf_i <= sf_i + 1'b1; st <= (sf_i == 2'd3) ? HUF : PART; end
                else if (scfsi[~sf_i]) begin sf_n <= sf_n + sf_c; sf_c <= 5'd0; end      // those of the first granule
                else st <= BITS;
            end
            SFW: begin sf_n <= sf_n + 1'b1; sf_c <= sf_c - 1'b1; st <= SF; end
            // ------------------------------------------------ the values, two or four at a time
            HUF: begin
                quad  <= (pairs == 9'd0);
                head  <= start_rom[(pairs == 9'd0) ? {5'b10000, g_count1} : {1'b0, (region == 2'd0) ? g_tab[14:10] : (region == 2'd1) ? g_tab[9:5] : g_tab[4:0]}];
                {v0, v1_, v2, v3} <= 56'd0; neg <= 4'd0;
                if (full) st <= HEND;
                else if (!more) begin vals <= 3'd1; st <= PUT; end          // only zeros now
                else begin if (pairs != 9'd0) pairs <= pairs - 1'b1; st <= PAIR; end
            end
            PAIR: begin node <= head[10:0]; vals <= quad ? 3'd4 : 3'd2; st <= head[15] ? PUT : TREE1; end
            TREE1: st <= TREE2;
            TREE2: begin
                node <= node + tree_q[7:0];
                st   <= tree_q[8] ? LEAF : TREE1;
            end
            LEAF: begin
                vi <= 2'd0; acc <= 13'd0;
                if (quad) begin v0 <= {13'd0, tree_q[3]}; v1_ <= {13'd0, tree_q[2]}; v2 <= {13'd0, tree_q[1]}; v3 <= {13'd0, tree_q[0]}; end
                else begin v0 <= {10'd0, tree_q[7:4]}; v1_ <= {10'd0, tree_q[3:0]}; end
                st <= LIN;
            end
            LIN: begin                      // the value vi: its further bits
                acc <= 13'd0; need <= head[14:11]; ret <= SIGN;
                st  <= (!quad & (v0 == 14'd15)) ? BITS : SIGN;
            end
            SIGN: begin                     // its sign; the values go round meanwhile
                v0  <= v0 + acc; acc <= 13'd0; need <= 4'd1; ret <= SIGN4;
                st  <= (v0 != 14'd0) ? BITS : SIGN4;
            end
            SIGN4: begin
                neg <= {neg[2:0], acc[0]};
                if (quad) {v0, v1_, v2, v3} <= {v1_, v2, v3, v0}; else {v0, v1_} <= {v1_, v0};
                vi  <= vi + 1'b1;
                st  <= (vi == (quad ? 2'd3 : 2'd1)) ? VALUES : LIN;
            end
            VALUES: begin
                if (!quad) neg <= {neg[1:0], 2'b00};
                st <= left[13] ? NEXTV : PUT;                               // read behind the end: they do not count
                if (left[13]) vals <= 3'd1;
            end
            PUT: begin
                c <= 5'd0; nx <= v0; ns <= 4'sd0; nrest <= 5'd0;
                x_at <= {ch, at}; x_d <= 32'd0;
                if (full) st <= HUF;
                else if (v0 != 14'd0) st <= CALC;
                else begin x_we <= 1'b1; st <= NEXTV; w_step[ch] <= 1'b1; end
            end
            CALC: begin
                case (c)
                    5'd0: if (nx < 14'd256) begin nx <= nx << 1; ns <= ns - 1'b1; c <= 5'd0; end
                          else if (nx >= 14'd512) begin nx <= nx >> 1; nrest[ns[2:0]] <= nx[0]; ns <= ns + 1'b1; c <= 5'd0; end
                    5'd1: na <= {1'b0, nx[7:0]};
                    5'd2: na <= na + 1'b1;
                    5'd3: p  <= nq;
                    5'd4: begin ma <= {9'd0, nq - p}; mb <= {22'd0, nrest}; end
                    5'd5: begin
                        root   <= over ? tw - 5'd12 : tw[3:0];
                        places <= 11'sd12 - (quarter >>> 2) - s_whole - (over ? 11'sd1 : 11'sd0);
                    end
                    5'd6: na <= ROOT[8:0] + root;
                    5'd7: p  <= p + ((ns > 4'sd0) ? m2[31:0] >> ns[2:0] : 27'd0);
                    5'd8: begin ma <= {9'd0, p}; mb <= {1'b0, nq[25:0]}; places <= places - 1'b1; end
                    5'd11: sh <= m2[53:0] >> {places[5:3], 3'b000};
                    5'd12: sh <= (|places[10:6]) ? 54'd0 : sh >> places[2:0];
                    5'd13: sh <= (sh + 1'b1) >> 1;
                    5'd14: x_d <= (places[10] | (|sh[53:31])) ? 32'h7FFF_FFFF : sh[31:0];
                    5'd15: begin
                        x_d <= neg[3] ? -x_d : x_d; x_we <= 1'b1; w_step[ch] <= 1'b1; st <= NEXTV;
                        case (topx) 2'd0: top0 <= band + 1'b1; 2'd1: top1 <= band + 1'b1; default: top2 <= band + 1'b1; endcase
                    end
                    default: ;
                endcase
            end
            NEXTV: begin                    // the walker goes on (w_step); a new band?
                if (|w_step) begin
                    num <= num + 1'b1;
                    if (last) begin
                        in_region <= in_region - 1'b1;
                        if ((in_region == 8'd1) & !region[1]) begin
                            region <= region + 1'b1; in_region <= (region == 2'd0) ? (g_switch ? 8'd255 : {5'd0, g_reg1} + 1'b1) : 8'd0;
                        end
                    end
                end
                {v0, v1_, v2, v3} <= {v1_, v2, v3, 14'd0}; neg <= {neg[2:0], 1'b0}; vals <= next_vals;
                st <= (next_vals == 3'd0) ? HUF : PUT;
            end
            HEND: begin                     // to the next one's first bit
                bp <= bp + {left[13], left}; c <= 5'd0; ret2 <= ch | !two ? (is | ms ? WALK : FILT) : GRAN;
                st <= SEEK;
                if (two & !ch) ch <= 1'b1;
                w_back <= 1'b1;
            end
            // ------------------------------------------------ stereo: value by value, in the order they came
            WALK: begin                     // the walkers begin again; the band's numbers settle
                num <= 10'd0;
                if (c == 5'd16) begin c <= 5'd0; st <= ST; end
            end
            ST: begin                       // the position
                pos   <= pos_;
                by_is <= is & (band >= top) & (dflt | (!sf_q[5] & !(v1 & (sf_q[4:0] >= 5'd7))));
                if (c == 5'd3) begin c <= 5'd0; st <= ST1; end
            end
            ST1: case (c)
                    5'd0: begin x_at <= {1'b0, at0}; na <= v1 ? (ms ? PAN2[8:0] : PAN[8:0]) + pos : (ms ? PAN2[8:0] : PAN[8:0]) + 9'd6; end
                    5'd1: begin x_at <= {1'b1, at1}; na <= v1 ? (ms ? PAN2[8:0] : PAN[8:0]) + 9'd6 - pos : ROOT[8:0] + f3; end
                    5'd2: begin l <= x_q; c1 <= {1'b0, nq[25:0]}; end
                    5'd3: begin r <= x_q; c2 <= {1'b0, v1 ? nq[25:0] : nq[25:0] >> fdn}; end
                    5'd4: begin
                        ma <= {{4{l[31]}}, l}; mb <= (!v1 & pos[0]) ? c2 : c1;
                        if (!by_is) begin
                            x_at <= {1'b0, at0}; x_d <= hold({{8{plus[32]}}, plus}); x_we <= ms;
                            if (!ms) c <= 5'd9;
                        end
                    end
                    5'd5: begin
                        mb <= (!v1 & pos[0]) ? c1 : c2;
                        if (!by_is) begin x_at <= {1'b1, at1}; x_d <= hold({{8{less[32]}}, less}); x_we <= 1'b1; c <= 5'd9; end
                    end
                    5'd7: begin x_at <= {1'b0, at0}; x_d <= hold(m24); x_we <= 1'b1; end
                    5'd8: begin x_at <= {1'b1, at1}; x_d <= hold(m24); x_we <= 1'b1; end
                    5'd9: begin w_step <= 2'b11; num <= num + 1'b1; end
                    5'd10: begin c <= 5'd0; st <= full ? FILT : ST; end
                    default: ;
                 endcase
            // ------------------------------------------------ the filters
            FILT: begin ch <= 1'b0; c <= 5'd0; if (out_ready) st <= FILT1; end
            FILT1: begin
                f_go <= {3'b111, g_q[36], g_q[32:31], ch}         /* mixed, the window */;
                f_start <= (c == 5'd2);
                if (c == 5'd5) st <= FILT2;
            end
            FILT2: begin
                c <= 5'd0;
                if (!f_busy) begin
                    if (two & !ch) begin ch <= 1'b1; st <= FILT1; end
                    else begin
                        ch <= 1'b0;
                        if (v1 & !gr) begin gr <= 1'b1; st <= GRAN; end else st <= FRAME;
                    end
                end
            end
            FRAME: begin good <= 1'b1; st <= LOOK; end
            default: st <= LOOK;
        endcase
        if (reset) begin st <= LOOK; rd <= 13'd0; mw <= 11'd0; kept <= 9'd0; {synced, done, x_we, good, bad} <= 5'd0; header <= 32'd0; end
    end
endmodule

// The order in which a channel's values come: band by band; in short blocks each band's three windows one behind the other, which
// belong into every third place. load: the kind (0 long, 1 mixed, 2 short), from the beginning; ready 12 ticks later
module mp3walker (
    input  wire        clk,
    input  wire        load, back,
    input  wire [1:0]  kind_in,
    input  wire [5:0]  longs,               // the long bands of a mixed block
    output wire [5:0]  fetch,               // the band whose width is wanted
    input  wire        next_we,
    input  wire [7:0]  next_d,
    input  wire        step,                // not in two ticks in a row
    output reg  [1:0]  kind,
    output reg  [5:0]  band,
    output reg  [9:0]  at,
    output reg  [1:0]  win,
    output wire        last                 // the band's last value
);
    reg  [3:0]  init;
    reg  [7:0]  rem, next;
    reg  [9:0]  base;
    wire        short  = (kind == 2'd2) | ((kind == 2'd1) & (band >= longs));
    assign      fetch  = (init != 4'd0) ? 6'd0 : band + 1'b1;
    assign      last   = (rem == 8'd1);
    always @(posedge clk) begin
        if (next_we) next <= next_d;
        if (load) kind <= kind_in;
        if (load | back) begin init <= 4'd8; band <= 6'd0; at <= 10'd0; base <= 10'd0; win <= 2'd0; end
        else if (init != 4'd0) begin init <= init - 1'b1; rem <= next; end
        else if (step) begin
            rem <= last ? next : rem - 1'b1;
            at  <= at + (short ? 10'd3 : 10'd1);
            if (last) begin
                band <= band + 1'b1;
                if (short & (win != 2'd2)) begin win <= win + 1'b1; at <= base + win + 1'b1; end
                else begin win <= 2'd0; at <= at + 1'b1; base <= at + 1'b1; end
            end
        end
    end
endmodule
