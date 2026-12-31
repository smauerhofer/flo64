// jpeg.v: the picture decoder of the flo64 computer, 7005_0000 .. 7005_1FFF, interrupt 27 (jpeg.md): the registers, the input of 4 KB and the
//   interrupt around the stream's part (jpegstream.v), the transform (transform.v), the pixels (pixels.v) and the way into the DDR3
//   (jpegwrite.v, and ../display/blitport.v to the controller's clock).
//
//   An access: its first tick puts it into registers (one), in the next it is done, and io_ready comes behind that.
//   A store of bytes waits until those of the one before are in, 8 ticks at most.
module jpeg (
    input  wire         clk,
    input  wire         reset,
    input  wire         io_sel,
    input  wire         io_we,
    input  wire [1:0]   io_size,
    input  wire [12:0]  io_addr,                // 12: 0 registers, 1 bytes
    input  wire [63:0]  io_wdata,
    output reg  [31:0]  io_rdata,
    output reg          io_ready,
    output reg          io_full,                // no room for the bytes; GO without HEAD: exception 7
    output reg          irq,
    // the DDR3's port, as the blitter's; only writes
    input  wire         d_clk,
    output wire         b_sel,
    output wire [29:5]  b_addr,
    output wire [255:0] b_wdata,
    output wire [31:0]  b_bytes,
    input  wire         b_take
);
    // ================================================================ the access
    reg         one, we;
    reg  [1:0]  size;
    reg  [12:0] addr;
    reg  [63:0] wdata;
    reg  [3:0]  bytes;                          // of the last store that still go into the input
    reg  [63:0] rest;
    wire        hold_ = io_addr[12] & io_we & bytes != 4'd0;
    always @(posedge clk) begin
        one      <= !reset & io_sel & !one & !io_ready & !hold_;
        io_ready <= !reset & one;
        {we, size, addr, wdata} <= {io_we, io_size, io_addr, io_wdata};
    end
    localparam [3:0] CTRL = 0, STATUS = 1, ROOM = 2, SIZE = 3, KIND = 4, ERROR = 5, BAD = 6, COUNT = 7, BASE = 8, STRIDE = 9, FORM = 10, GO = 11;
    wire        ok     = one & addr[12:6] == 7'd0 & addr[1:0] == 2'd0 & size == 2'd2;
    wire [3:0]  n      = addr[5:2];
    wire        w      = ok & we;
    wire        stream = one & we & addr[12];

    reg         on, end_;
    reg  [3:0]  ie;                             // ERR, DONE, HEAD, IN
    reg         empty = 1'b1;                   // everything is emptied; at the start, too: blitport.v knows no reset
    wire        w_ctrl = w & n == CTRL;
    reg  [29:0] base, base_r;                   // the program's; the picture's that is drawn
    reg  [23:0] stride, stride_r;
    reg         wide, wide_r;
    reg  [1:0]  shrink, shrink_r;
    wire        head;
    wire        w_go = w & n == GO & head & !empty;
    wire        go = w_go & wdata[0], skip = w_go & wdata[1] & !wdata[0];
    always @(posedge clk) begin
        if (w_ctrl) {ie, end_, on} <= {wdata[7:3], wdata[0]};
        if (w & n == BASE) base <= wdata[29:0];
        if (w & n == STRIDE) stride <= wdata[23:0];
        if (w & n == FORM) {shrink, wide} <= {wdata[5:4], wdata[1]};
        if (go) begin base_r <= {base[29:2], base[1] & !wide, 1'b0}; stride_r <= {stride[23:2], stride[1] & !wide, 1'b0}; {wide_r, shrink_r} <= {wide, shrink}; end
        if (reset) begin {ie, end_, on} <= 6'd0; base <= 30'd0; stride <= 24'd0; {shrink, wide} <= 3'd0; end
        empty <= reset | !on | (w_ctrl & (wdata[8] | !wdata[0]));
    end

    // ================================================================ the input: a store's bytes go in one by one
    reg  [7:0]  input_ [0:4095] /* synthesis syn_ramstyle = "block_ram" */;
    reg  [12:0] behind, first;
    wire        b_take_;
    wire [12:0] first_next = first + b_take_;
    wire [12:0] waits  = behind - first;
    wire        listens = on & !empty;
    wire [12:0] room   = listens ? 13'd4096 - waits - bytes : 13'd0;
    wire [3:0]  many   = 4'd1 << size;
    wire        fits   = room >= {9'd0, many};
    reg  [7:0]  b;
    reg         b_valid;
    always @(posedge clk) begin
        if (bytes != 4'd0) begin input_[behind[11:0]] <= rest[7:0]; behind <= behind + 1'b1; bytes <= bytes - 1'b1; rest <= rest >> 8; end
        if (stream & fits) begin bytes <= many; rest <= wdata; end
        first <= first_next;
        b <= input_[first_next[11:0]];
        b_valid <= first_next != behind;
        if (empty) begin bytes <= 4'd0; behind <= 13'd0; first <= 13'd0; b_valid <= 1'b0; end
    end

    // ================================================================ from the bytes to the DDR3
    wire [15:0] width, height, restart;
    wire        h2, v2, three, rgb, done, bad_header, over, s_busy;
    wire [1:0]  error;
    wire [26:0] bad;
    wire        t_ready, t_idle, t_put, t_end, s_valid, room_, x_idle, w_idle;
    wire [5:0]  t_at, s_at;
    wire signed [11:0] t_value;
    wire signed [8:0]  s;
    wire [31:0] t_tag, s_tag;
    jpegstream from_bytes (.clk(clk), .reset(empty), .b_valid(b_valid), .b(b), .b_end(end_ & bytes == 4'd0 & first == behind), .b_take(b_take_),
        .head(head), .go(go), .skip(skip), .width(width), .height(height), .h2(h2), .v2(v2), .three(three), .rgb(rgb), .restart(restart),
        .done(done), .bad_header(bad_header), .error(error), .bad(bad), .empty(over), .busy(s_busy), .idle(t_idle & x_idle & w_idle),
        .ready(t_ready), .put(t_put), .at(t_at), .value(t_value), .end_(t_end), .tag(t_tag));
    transform #(32) to_samples (.clk(clk), .reset(empty), .ready(t_ready), .idle(t_idle), .put(t_put), .at(t_at), .value(t_value), .end_(t_end), .tag(t_tag),
        .room(room_), .s_valid(s_valid), .s_at(s_at), .s(s), .s_tag(s_tag));
    wire        p_valid, p_last, p_take;
    wire [23:0] p;
    wire [3:0]  p_x, p_y;
    wire [25:0] p_place;
    pixels #(26) to_pixels (.clk(clk), .reset(empty), .h2(h2), .v2(v2), .three(three), .rgb(rgb), .shrink(shrink_r), .room(room_), .idle(x_idle),
        .s_valid(s_valid), .s_at(s_at), .s(s), .s_part(s_tag[1:0]), .s_bx(s_tag[2]), .s_by(s_tag[3]), .s_last(s_tag[4]), .s_bad(s_tag[5]), .s_place(s_tag[31:6]),
        .p_valid(p_valid), .p(p), .p_x(p_x), .p_y(p_y), .p_last(p_last), .p_place(p_place), .p_take(p_take));
    wire         o_put;
    wire [29:5]  o_addr;
    wire [255:0] o_data;
    wire [31:0]  o_bytes;
    wire [4:0]   used;
    jpegwrite to_memory (.clk(clk), .reset(empty), .base(base_r), .stride(stride_r), .wide(wide_r), .shrink(shrink_r), .h2(h2), .v2(v2), .width(width), .height(height),
        .p_valid(p_valid), .p(p), .p_x(p_x), .p_y(p_y), .p_last(p_last), .p_place(p_place), .p_take(p_take), .idle(w_idle),
        .put(o_put), .addr(o_addr), .data(o_data), .bytes(o_bytes), .used(used));
    blitport port (.clk(clk), .put(o_put), .we(1'b1), .addr(o_addr), .data(o_data), .bytes(o_bytes), .used(used), .have(), .line(), .get(1'b0),
        .d_clk(d_clk), .b_sel(b_sel), .b_we(), .b_addr(b_addr), .b_wdata(b_wdata), .b_bytes(b_bytes), .b_take(b_take), .b_valid(1'b0), .b_data(256'd0));

    // ================================================================ the registers and the interrupt
    reg  [23:0] count;
    reg         done_, err, in_, head_;
    reg  [1:0]  of_picture, of_header;          // the last picture's error, the last refused header's
    wire [1:0]  gone = (w & n == STATUS) ? wdata[3:2] : 2'd0;
    always @(posedge clk) begin
        io_full  <= (stream & !fits) | (w & n == GO & !w_go);
        io_rdata <= 32'd0;
        if (ok & !we)
            case (n)
                CTRL:    io_rdata <= {24'd0, ie, end_, 2'd0, on};
                STATUS:  io_rdata <= {25'd0, listens & over, 1'b0, s_busy | used != 5'd0, err, done_, head_, in_};
                ROOM:    io_rdata <= {19'd0, room};
                SIZE:    io_rdata <= {height, width};
                KIND:    io_rdata <= {restart, 12'd0, rgb, three, v2, h2};
                ERROR:   io_rdata <= {26'd0, of_header, 2'd0, of_picture};
                BAD:     io_rdata <= {5'd0, bad};
                COUNT:   io_rdata <= {8'd0, count};
                BASE:    io_rdata <= {2'd0, base};
                STRIDE:  io_rdata <= {8'd0, stride};
                FORM:    io_rdata <= {26'd0, shrink, 2'd0, wide, !wide};
                default: ;
            endcase
        in_    <= listens & !end_ & room >= 13'd2048;
        head_  <= head & !w_go;
        done_  <= (done_ & !gone[0]) | done;
        err    <= (err & !gone[1]) | bad_header | (done & error != 2'd0);
        irq    <= |(ie & {err, done_, head_, in_});
        count  <= count + done;
        if (done) of_picture <= error;
        if (bad_header) of_header <= error;
        if (empty) begin {done_, err, in_, head_, of_picture, of_header} <= 8'd0; count <= 24'd0; end
        if (reset) begin irq <= 1'b0; io_full <= 1'b0; end
    end
endmodule
