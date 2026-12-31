// mp3.v: the MP3 decoder of the flo64 computer, 7004_0000 .. 7004_3FFF, interrupt 26 (mp3.md): the registers, the samples' buffer and the
//   interrupt around the stream's part (mp3stream.v) and the filters (mp3filter.v).
//
//   An access: its first tick puts it into registers (one), in the next it is done, and io_ready comes behind that; a load of a value takes
//   a tick more. A store into the stream waits until the bytes of the one before are in, 8 ticks at most.
module mp3 (
    input  wire        clk,
    input  wire        reset,
    input  wire        io_sel,
    input  wire        io_we,
    input  wire [1:0]  io_size,
    input  wire [13:0] io_addr,             // 13..12: 0 registers, 1 stream, 2 values left, 3 right
    input  wire [63:0] io_wdata,
    output reg  [31:0] io_rdata,
    output reg         io_ready,
    output reg         io_full,             // no room for the bytes; the filters are busy: exception 7
    output reg         irq,
    // the sound: with PLAY it takes the samples
    output wire        snd_ready,
    output wire [31:0] snd,                 // right 31..16, left 15..0
    input  wire        snd_take
);
    // ================================================================ the access
    reg         one, two, we;
    reg  [1:0]  size;
    reg  [13:0] addr;
    reg  [63:0] wdata;
    reg  [3:0]  bytes;                      // of the last store that still go into the stream's part
    reg  [63:0] rest;
    wire        hold_ = (io_addr[13:12] == 2'd1) & io_we & (bytes != 4'd0);
    always @(posedge clk) begin
        one      <= !reset & io_sel & !one & !two & !io_ready & !hold_;
        two      <= !reset & one & !we & addr[13];
        io_ready <= !reset & ((one & (we | !addr[13])) | two);
        {we, size, addr, wdata} <= {io_we, io_size, io_addr, io_wdata};
    end
    localparam [3:0] CTRL = 0, STATUS = 1, ROOM = 2, FORMAT = 3, FRAMES = 4, BAD = 5, GO = 6, COUNT = 7, SAMPLE = 8;
    wire        ok     = one & (addr[13:6] == 8'd0) & (addr[1:0] == 2'd0) & (size == 2'd2);
    wire [3:0]  n      = addr[5:2];
    wire        w      = ok & we;
    wire        value  = addr[13] & (addr[11:2] < 10'd576) & (addr[1:0] == 2'd0) & (size == 2'd2);
    wire        stream = one & we & (addr[13:12] == 2'd1);

    reg         on, filter, play, end_;
    reg  [3:0]  ie;                         // ERR, DONE, OUT, IN
    reg         empty;                      // everything is emptied
    wire        w_ctrl = w & (n == CTRL);
    always @(posedge clk) begin
        if (w_ctrl) {ie, end_, play, filter, on} <= wdata[7:0];
        if (reset) {ie, end_, play, filter, on} <= 8'd0;
        empty <= reset | !on | (w_ctrl & (wdata[8] | !wdata[0] | (wdata[1] != filter)));
    end

    // ================================================================ the stream's part: a store's bytes go in one by one
    wire [12:0] room_;
    wire        listens = on & !filter & !empty;
    wire [12:0] room   = listens ? room_ - bytes : 13'd0;
    wire [3:0]  many   = 4'd1 << size;
    wire        fits   = (room >= {9'd0, many});
    wire        used_up, synced, good, bad, s_clear, s_start, s_we;
    wire [31:0] header, s_d;
    wire [6:0]  s_go;
    wire [10:0] s_at;
    always @(posedge clk) begin
        if (bytes != 4'd0) begin bytes <= bytes - 1'b1; rest <= rest >> 8; end
        if (stream & fits) begin bytes <= many; rest <= wdata; end
        if (empty) bytes <= 4'd0;
    end
    wire        f_busy;
    wire [31:0] x_q;
    reg         out_ready;
    mp3stream from_stream (.clk(clk), .reset(empty | filter), .in_we(bytes != 4'd0), .in_d(rest[7:0]), .room(room_), .ended(end_ & (bytes == 4'd0)),
        .done(used_up), .synced(synced), .header(header), .good(good), .bad(bad), .out_ready(out_ready), .f_clear(s_clear), .f_start(s_start),
        .f_go(s_go), .f_busy(f_busy), .x_we(s_we), .x_at(s_at), .x_d(s_d), .x_q(x_q));

    // ================================================================ the filters: the stream's, or with FILTER the program's
    reg         asked;                      // a GO that waits, for room for its samples
    reg         works;                      // from the start on, as long as f_busy
    reg  [6:0]  go;
    reg         go_mono;
    wire        p_busy  = f_busy | asked | works;
    wire        p_go    = w & (n == GO) & filter & !p_busy;
    wire        p_start = asked & !f_busy & !works & (out_ready | !go[6]);
    wire        finish  = works & !f_busy;
    always @(posedge clk) begin
        if (p_go) begin asked <= 1'b1; go <= wdata[6:0]; go_mono <= wdata[7]; end
        if (p_start) begin asked <= 1'b0; works <= 1'b1; end
        if (finish) works <= 1'b0;
        if (empty) {asked, works} <= 2'd0;
    end
    wire        pcm_we;
    wire [9:0]  pcm_at;
    wire [15:0] pcm;
    mp3filter filters (.clk(clk), .reset(empty), .clear(s_clear & !filter), .start(filter ? p_start : s_start), .go(filter ? go : s_go), .busy(f_busy),
        .x_we(filter ? one & we & value & !p_busy : s_we), .x_at(filter ? {addr[12], addr[11:2]} : s_at), .x_d(filter ? wdata[31:0] : s_d), .x_q(x_q),
        .pcm_we(pcm_we), .pcm_at(pcm_at), .pcm(pcm));

    // ================================================================ the samples: 1,024. A granule is written behind them, and counts when both sides are there
    reg  [15:0] left  [0:1023] /* synthesis syn_ramstyle = "block_ram" */;
    reg  [15:0] right [0:1023] /* synthesis syn_ramstyle = "block_ram" */;
    reg  [15:0] left_q, right_q;
    reg  [9:0]  behind, first;
    reg  [10:0] used;
    wire        side   = filter ? go[0] : s_go[0];
    wire        mono   = filter ? go_mono : (header[7:6] == 2'd3);
    wire        there  = (used != 11'd0);
    wire        whole  = pcm_we & (pcm_at == 10'd575) & (side | mono);
    wire        r_take = ok & !we & (n == SAMPLE) & !play & there;
    wire        take   = there & (play ? snd_take : r_take);
    assign      snd_ready = play & there;
    assign      snd = {right_q, left_q};
    always @(posedge clk) begin
        if (pcm_we & (!side | mono)) left [behind + pcm_at] <= pcm;
        if (pcm_we & ( side | mono)) right[behind + pcm_at] <= pcm;
        left_q  <= left [first];
        right_q <= right[first];
        if (take)  first  <= first + 1'b1;
        if (whole) behind <= behind + 10'd576;
        used      <= used + (whole ? 11'd576 : 11'd0) - {10'd0, take};
        out_ready <= (used <= 11'd448) & !whole;
        if (empty) begin first <= 10'd0; behind <= 10'd0; used <= 11'd0; out_ready <= 1'b0; end
    end

    // ================================================================ the format: {MPEG-1, rate, stereo} of the last frame
    wire [3:0]  now = {header[19], header[11:10], header[7:6] != 2'd3};
    reg  [4:0]  was;                        // 4: there was one
    reg  [16:0] hz;
    reg  [8:0]  kbits;
    always @(posedge clk) begin
        case (header[19] ? {1'b1, header[11:10]} : {1'b0, header[11:10]})
            3'd0: hz <= 17'd22050;  3'd1: hz <= 17'd24000;  3'd2: hz <= 17'd16000;
            3'd4: hz <= 17'd44100;  3'd5: hz <= 17'd48000;  default: hz <= 17'd32000;
        endcase
        case ({header[19], header[15:12]})
            5'd1: kbits <= 9'd8;     5'd2: kbits <= 9'd16;    5'd3: kbits <= 9'd24;    5'd4: kbits <= 9'd32;    5'd5: kbits <= 9'd40;
            5'd6: kbits <= 9'd48;    5'd7: kbits <= 9'd56;    5'd8: kbits <= 9'd64;    5'd9: kbits <= 9'd80;    5'd10: kbits <= 9'd96;
            5'd11: kbits <= 9'd112;  5'd12: kbits <= 9'd128;  5'd13: kbits <= 9'd144;  5'd14: kbits <= 9'd160;
            5'd17: kbits <= 9'd32;   5'd18: kbits <= 9'd40;   5'd19: kbits <= 9'd48;   5'd20: kbits <= 9'd56;   5'd21: kbits <= 9'd64;
            5'd22: kbits <= 9'd80;   5'd23: kbits <= 9'd96;   5'd24: kbits <= 9'd112;  5'd25: kbits <= 9'd128;  5'd26: kbits <= 9'd160;
            5'd27: kbits <= 9'd192;  5'd28: kbits <= 9'd224;  5'd29: kbits <= 9'd256;  5'd30: kbits <= 9'd320;
            default: kbits <= 9'd0;         // free format
        endcase
    end

    // ================================================================ the registers and the interrupt
    reg  [23:0] frames, bads;
    reg         done, err, in_, out_;
    wire        any     = header[31];
    wire        changed = any & (was != {1'b1, now});
    wire        over    = used_up & end_ & (bytes == 4'd0) & !f_busy;               // nothing more comes
    wire [1:0]  gone    = (w & (n == STATUS)) ? wdata[3:2] : 2'd0;
    always @(posedge clk) begin
        io_full  <= (stream & !fits) | (one & we & value & filter & p_busy) | (w & (n == GO) & filter & p_busy);
        io_rdata <= 32'd0;
        if (two & value & filter & !p_busy) io_rdata <= x_q;
        if (ok & !we)
            case (n)
                CTRL:    io_rdata <= {24'd0, ie, end_, play, filter, on};
                STATUS:  io_rdata <= {25'd0, on & !filter & over & !there, synced, on & (filter ? p_busy : f_busy), err, done, out_, in_};
                ROOM:    io_rdata <= {19'd0, room};
                FORMAT:  io_rdata <= any ? {4'd0, kbits, !now[3], now[0], hz} : 32'd0;
                FRAMES:  io_rdata <= {8'd0, frames};
                BAD:     io_rdata <= {8'd0, bads};
                COUNT:   io_rdata <= {21'd0, used};
                SAMPLE:  io_rdata <= r_take ? snd : 32'd0;
                default: ;
            endcase
        in_    <= listens & !end_ & (room >= 13'd2048);
        out_   <= !play & ((used >= 11'd512) | (over & there));
        done   <= (done & !gone[0]) | finish;
        err    <= (err & !gone[1]) | bad | changed;
        irq    <= |(ie & {err, done, out_, in_});
        frames <= frames + good;
        bads   <= bads + bad;
        if (any) was <= {1'b1, now};
        if (empty) begin {done, err, in_, out_, was} <= 9'd0; frames <= 24'd0; bads <= 24'd0; end
        if (reset) begin irq <= 1'b0; io_full <= 1'b0; end
    end
endmodule
