// video.v: the video unit of the flo64 computer, 7010_0000 .. 7011_FFFF. The text, the graphics and the sprites, the palette, the
// fonts, the copper, the interrupts, on HDMI. video.md.
//
//   The processor's side is all on clk: the registers are here, so an access never waits for the pixel clock, which stands still while the PLL
//   starts anew. It takes 4 ticks. At the start of each vertical blank the shadowed registers go over, one after the other.
module video #(
    parameter [31:0] ID = 32'd4,
    parameter FONT0 = "", parameter FONT1 = "", parameter FONT2 = "", parameter FONT3 = "", parameter PALETTE = ""
) (
    input  wire         clk,
    input  wire         reset,
    input  wire         io_sel,
    input  wire         io_we,
    input  wire [1:0]   io_size,
    input  wire [16:0]  io_addr,
    input  wire [31:0]  io_wdata,
    output reg  [31:0]  io_rdata,
    output reg          io_ready,
    output reg          irq_line,           // interrupt 1: line (and copper)
    output reg          irq_frame,          // interrupt 4: frame (and collisions)
    // ---- for the blitter (blitter.v): the output line, and 1 for a tick when the vertical blank begins
    output wire [11:0]  now_line,
    output reg          now_blank,
    // ---- the DDR3's port for the picture, on its own clock (../ddr3/ddr3.v)
    input  wire         v_clk,
    output wire         v_sel,
    output wire [29:5]  v_addr,
    input  wire         v_take,
    input  wire         v_valid,
    input  wire [255:0] v_data,
    // ---- the sound for HDMI (../audio/sound.v)
    input  wire         snd_on,
    input  wire [31:0]  snd_sample,
    input  wire         snd_new,
    // ---- HDMI
    output wire [3:0]   tmds_p,
    output wire [3:0]   tmds_n,
    output wire         hdmi_psv
);
    // ================================================================ an access: 1 taken into registers, 2 the RAMs' answer, 3 io_ready
    reg         one = 0, two = 0, we = 0, ok = 0;
    reg  [16:2] addr;
    reg  [31:0] wdata;
    reg  [6:0]  init = 0;                   // after a reset the shadows get their first values, 64 ticks
    always @(posedge clk) begin
        one      <= !reset & init[6] & io_sel & !one & !two & !io_ready;
        two      <= !reset & one;
        io_ready <= !reset & two;
        {we, addr, wdata} <= {io_we, io_addr[16:2], io_wdata};
        ok       <= (io_size == 2'd2) & (io_addr[1:0] == 2'd0);
    end
    wire        w     = one & we & ok;
    wire        r_reg = (addr[16:8] == 9'd0), r_pal = (addr[16:10] == 7'd1), r_font = (addr[16:15] == 2'b10), r_spr = (addr[16:11] == 6'd1);
    wire        r_cop = (addr[16:8] == 9'd1), r_list = (addr[16:13] == 4'd1);
    wire [5:0]  n     = addr[7:2];

    // ================================================================ the registers without a shadow
    reg  [2:0]  mode;
    reg  [1:0]  scale;
    reg         hdmi_on, lcd_on;
    reg  [11:0] irq_at, line;
    reg  [3:0]  irq_ctrl, irq_status;
    reg  [31:0] frame;
    reg         blank, pending, late, over;
    reg  [1:0]  spr_ie;                     // SPR_CTRL bits 2..1
    wire        met_s, met_b;               // a collision arrives
    // ---- from the pixel clock: a line begins, its visible part ends; y and y_visible stand for the whole line
    wire        cop_irq;
    wire        p_begin, p_end, p_past, p_late, g_late, s_over, p_hidden, p_visible;
    wire [11:0] p_y;
    reg  [2:0]  b = 0, e = 0, past = 0, l = 0, lg = 0, lo = 0;
    reg  [1:0]  hid = 0;
    wire        line_begins = b[2] ^ b[1], line_ends = e[2] ^ e[1];
    reg         again = 0;                  // a new mode: its first blank counts, whatever was before
    wire        blank_begins = line_begins & !p_visible & (!blank | again);
    reg         loaded;                     // the shadows are over
    assign      now_line = line;
    always @(posedge clk) now_blank <= blank_begins & !reset;
    always @(posedge clk) begin
        b   <= {b[1:0], p_begin};
        e   <= {e[1:0], p_end};
        past <= {past[1:0], p_past};
        l   <= {l[1:0], p_late};
        lg  <= {lg[1:0], g_late};
        lo  <= {lo[1:0], s_over};
        hid <= {hid[0], p_hidden};
        if (line_begins) begin line <= p_y; blank <= !p_visible; end
        if (blank_begins) begin frame <= frame + 1'b1; again <= 1'b0; end
        if (w & r_reg & (n == 6'd1) & (wdata[2:0] != mode)) again <= 1'b1;
        if (w & r_reg)
            case (n)
                6'd1:  {lcd_on, hdmi_on, scale, mode} <= {wdata[9:8], wdata[5:4], (wdata[2:0] > 3'd4) ? 3'd4 : wdata[2:0]};
                6'd8:  irq_at   <= wdata[11:0];
                6'd9:  irq_ctrl <= wdata[3:0];
                6'd48: spr_ie   <= wdata[2:1];
                default: ;
            endcase
        irq_status <= (irq_status & ~((w & r_reg & (n == 6'd10)) ? wdata[3:0] : 4'd0))
                      | {cop_irq, (met_s & spr_ie[0]) | (met_b & spr_ie[1]), loaded, line_ends & ((line == irq_at) | (irq_ctrl[2] & !blank))};
        late       <= (late & !(two & !we & ok & r_reg & (n == 6'd2))) | (l[2] ^ l[1]) | (lg[2] ^ lg[1]);
        over       <= (over & !(two & !we & ok & r_reg & (n == 6'd49))) | (lo[2] ^ lo[1]);
        irq_line   <= |(irq_status & irq_ctrl & 4'b1001);
        irq_frame  <= (irq_status[1] & irq_ctrl[1]) | irq_status[2];
        if (reset) begin
            mode <= 3'd3; scale <= 2'd1; hdmi_on <= 1'b1; lcd_on <= 1'b0; irq_at <= 0; irq_ctrl <= 0; irq_status <= 0; frame <= 0; late <= 0; over <= 0; spr_ie <= 0;
            blank <= 1'b1; line <= 0; irq_line <= 0; irq_frame <= 0;
        end
    end

    // ================================================================ the shadows: BACK (5), TXT_CTRL .. TXT_BLINK (16 .. 24), GFX_CTRL .. GFX_KEY (32 .. 39), SPR_CTRL (48)
    reg  [31:0] shadow [0:63];
    reg  [31:0] first, s_q, load_q;
    always @(*)
        case (init[5:0])
            6'd17:   first = 32'h3C00_0000;             // TXT_BASE: the start of the write-through region
            6'd18:   first = 32'd320;
            6'd19:   first = {16'd45, 16'd80};
            6'd22:   first = {16'd360, 16'd640};
            6'd24:   first = 32'd30;
            6'd32:   first = 32'h0000_FF0A;             // GFX_CTRL: off, 32 bits, ALPHA 255
            6'd33:   first = 32'h3C10_0000;
            6'd34:   first = 32'd2560;
            6'd35:   first = {16'd360, 16'd640};
            6'd38:   first = {16'd360, 16'd640};
            default: first = 32'd0;
        endcase
    wire        is_shadow = (n == 6'd5) | ((n >= 6'd16) & (n <= 6'd24)) | (n[5:3] == 3'd4) | (n == 6'd48);
    wire        s_we = !init[6] | (w & r_reg & is_shadow);
    always @(posedge clk) begin
        if (reset) init <= 7'd0; else if (!init[6]) init <= init + 1'b1;
        if (s_we) shadow[init[6] ? n : init[5:0]] <= init[6] ? wdata : first;
        s_q <= shadow[n];
    end
    // ---- going over: MODE with SCALE (1), BACK, then the text's and the graphics', and SPR_CTRL, which is taken when the sprites' table is copied. load_* stand while go differs from back
    reg  [5:0]  at = 6'd63;                             // 63: nothing to do
    reg  [1:0]  phase = 0;
    reg         go = 0;
    reg  [2:0]  ack = 0;
    wire        p_ack;
    reg         asked = 0;                              // a blank began; it may find the last one's still on their way, if the clock stood
    wire        cop_empty;                              // nothing from the copper is on its way any more
    reg  [5:0]  load_reg;
    reg  [31:0] load_data;
    always @(posedge clk) begin
        ack    <= {ack[1:0], p_ack};
        load_q <= shadow[at];
        loaded <= 1'b0;
        asked  <= (asked & !((at == 6'd63) & cop_empty)) | blank_begins;
        if (asked & (at == 6'd63) & cop_empty) begin at <= 6'd1; phase <= 2'd0; end
        else if (at != 6'd63)
            case (phase)
                2'd0: phase <= 2'd1;                    // load_q
                2'd1: if (ack[2] == go) begin           // the one before is taken
                    load_reg  <= at;
                    load_data <= (at == 6'd1) ? {26'd0, scale, 4'd0} : load_q;
                    phase     <= 2'd2;
                end
                2'd2: begin go <= !go; phase <= 2'd3; end
                default: if (ack[2] == go) begin
                    phase <= 2'd0;
                    if (at == 6'd48) begin at <= 6'd63; loaded <= 1'b1; end
                    else at <= (at == 6'd1) ? 6'd5 : (at == 6'd5) ? 6'd16 : (at == 6'd24) ? 6'd32 : (at == 6'd39) ? 6'd48 : at + 1'b1;
                end
            endcase
        pending <= !reset & ((pending & !blank_begins) | (w & r_reg & is_shadow));
        if (reset) begin at <= 6'd63; loaded <= 1'b0; end
    end

    // ================================================================ fonts and palette, and what an access reads
    wire [31:0] font_q, p_font_q, pal_q, p_pal_q;
    wire [12:0] p_font_addr;
    wire [7:0]  p_pal_addr, g_pal_addr;
    wire [31:0] g_pal_q;
    wire        pix;
    // ---- the copper; a colour of it goes in when the processor is not at the palette
    wire        cop_on, cop_pal, c_w;
    wire [5:0]  c_reg;
    wire [7:0]  cop_a;
    wire [31:0] cop_d, cop_list_q, cop_reg_q, c_data;
    wire        pal_busy = one & r_pal;
    wire        pal_we   = pal_busy ? w : cop_pal;
    wire [7:0]  pal_at   = pal_busy ? addr[9:2] : cop_a;
    wire [31:0] pal_d    = pal_busy ? wdata : cop_d;
    copper copper (.clk(clk), .reset(reset), .w_reg(w & r_cop), .w_list(w & r_list), .addr(addr[12:2]), .wdata(wdata), .list_q(cop_list_q), .reg_q(cop_reg_q),
        .stop(blank_begins), .start(loaded), .line_over(past[2] ^ past[1]), .on(cop_on), .irq(cop_irq),
        .pal_w(cop_pal), .pal_a(cop_a), .d(cop_d), .pal_busy(pal_busy), .empty(cop_empty), .pix(pix), .p_w(c_w), .p_reg(c_reg), .p_data(c_data));
    vram #(.BITS(13), .WIDTH(8), .INIT(FONT0)) f0 (clk, w & r_font, addr[14:2], wdata[7:0],   font_q[7:0],   pix, p_font_addr, p_font_q[7:0]);
    vram #(.BITS(13), .WIDTH(8), .INIT(FONT1)) f1 (clk, w & r_font, addr[14:2], wdata[15:8],  font_q[15:8],  pix, p_font_addr, p_font_q[15:8]);
    vram #(.BITS(13), .WIDTH(8), .INIT(FONT2)) f2 (clk, w & r_font, addr[14:2], wdata[23:16], font_q[23:16], pix, p_font_addr, p_font_q[23:16]);
    vram #(.BITS(13), .WIDTH(8), .INIT(FONT3)) f3 (clk, w & r_font, addr[14:2], wdata[31:24], font_q[31:24], pix, p_font_addr, p_font_q[31:24]);
    vram #(.BITS(8), .WIDTH(32), .INIT(PALETTE)) pal (clk, pal_we, pal_at, pal_d, pal_q, pix, p_pal_addr, p_pal_q);
    vram #(.BITS(8), .WIDTH(32), .INIT(PALETTE)) gpal (clk, pal_we, pal_at, pal_d, , pix, g_pal_addr, g_pal_q);   // a copy for the graphics
    // ---- the sprites' table, as the processor has it: a block RAM for each word of an entry; and four copies of the palette
    wire [127:0] spr_q, p_spr_q, s_pal_q;
    wire [31:0] s_pal_addr;
    wire [6:0]  p_spr_addr;
    genvar      j;
    generate for (j = 0; j < 4; j = j + 1) begin : s4
        vram #(.BITS(7), .WIDTH(32)) t (clk, w & r_spr & (addr[3:2] == j), addr[10:4], wdata, spr_q[32*j +: 32], pix, p_spr_addr, p_spr_q[32*j +: 32]);
        vram #(.BITS(8), .WIDTH(32), .INIT(PALETTE)) p (clk, pal_we, pal_at, pal_d, , pix, s_pal_addr[8*j +: 8], s_pal_q[32*j +: 32]);
    end endgenerate
    // ---- the collisions: places 4 .. 7 SS_COLL, 0 .. 3 SB_COLL, as the last bits of their registers' numbers. A read clears.
    // The pixel clock's side brings one sprite after the other, in the blank
    reg  [31:0] coll [0:7] /* synthesis syn_ramstyle = "distributed_ram" */;
    wire        r_coll = r_reg & (n >= 6'd52) & (n <= 6'd59);
    wire        c_go;
    wire [8:0]  c_item;                     // {sprite, with a sprite, with the background}
    reg         c_ack = 0, c_second = 0;
    reg  [2:0]  cg = 0;
    wire        c_now  = (cg[2] != c_ack) & !two & init[6];
    wire [2:0]  c_at   = !init[6] ? init[2:0] : two ? n[2:0] : {!c_second, c_item[8:7]};
    wire [31:0] c_q    = coll[c_at];
    wire        c_bit  = c_second ? c_item[0] : c_item[1];
    assign      met_s  = c_now & !c_second & c_bit, met_b = c_now & c_second & c_bit;
    always @(posedge clk) begin
        cg <= {cg[1:0], c_go};
        if (!init[6] | (two & !we & ok & r_coll)) coll[c_at] <= 32'd0;
        else if (c_now & c_bit)                   coll[c_at] <= c_q | (32'd1 << c_item[6:2]);
        if (c_now) begin c_second <= !c_second; if (c_second) c_ack <= !c_ack; end
    end
    reg  [31:0] value;
    always @(*)
        case (n)
            6'd0:    value = ID;
            6'd1:    value = {22'd0, lcd_on, hdmi_on, 2'd0, scale, 1'b0, mode};
            6'd2:    value = {29'd0, late, pending, blank};
            6'd3:    value = {20'd0, line};
            6'd4:    value = frame;
            6'd8:    value = {20'd0, irq_at};
            6'd9:    value = {28'd0, irq_ctrl};
            6'd10:   value = {28'd0, irq_status};
            6'd24:   value = {23'd0, hid[1], s_q[7:0]};
            6'd49:   value = {31'd0, over};
            default: value = r_coll ? c_q : is_shadow ? s_q : 32'd0;
        endcase
    always @(posedge clk)
        io_rdata <= !(two & !we & ok) ? 32'd0 : r_font ? font_q : r_pal ? pal_q : r_spr ? spr_q[32*addr[3:2] +: 32] : r_reg ? value : r_cop ? cop_reg_q : r_list ? cop_list_q : 32'd0;

    // ================================================================ the pixel clock's side
    wire        fast, clear, locked;
    wire [2:0]  pix_mode;
    video_clocks clocks (.clk(clk), .reset(1'b0), .mode(mode), .pix_mode(pix_mode), .fast(fast), .pix(pix), .clear(clear), .locked(locked));
    reg  [3:0]  off = 4'hF;
    reg  [1:0]  show = 0;
    always @(posedge pix or negedge locked)
        if (!locked) off <= 4'hF; else off <= {off[2:0], 1'b0};
    wire        p_reset = off[3];
    wire [11:0] x, y, width, height;
    wire        visible, hsync, vsync, y_visible, y_last, t_visible, t_hsync, t_vsync;
    wire [23:0] rgb;
    raster raster (.pix(pix), .reset(p_reset), .mode(pix_mode), .x(x), .y(y), .visible(visible), .y_visible(y_visible), .y_last(y_last), .hsync(hsync), .vsync(vsync),
        .width(width), .height(height));
    // ---- to the processor's side
    reg         q_begin = 0, q_end = 0, q_past = 0, q_visible = 0;
    reg  [11:0] q_y = 0;
    always @(posedge pix) if (!p_reset) begin
        if (x == 12'd0) begin q_y <= y; q_visible <= y_visible; end
        if (x == 12'd4) q_begin <= !q_begin;            // (y stands already)
        if (x == width) q_end <= !q_end;
        if ((x == width + 12'd12) & y_visible) q_past <= !q_past;     // its last pixel has its colour and BACK
    end
    assign {p_past, p_begin, p_end, p_visible, p_y} = {q_past, q_begin, q_end, q_visible, q_y};
    // ---- the registers that come over
    reg  [2:0]  g = 0;
    reg         take = 0;
    always @(posedge pix) begin
        g    <= {g[1:0], go};
        take <= (g[2] != g[1]);
        show <= {show[0], hdmi_on};
    end
    // a register from the shadows or from the copper, never both: it stands still until they are over
    reg         r_w = 0;
    reg  [5:0]  r_n;
    reg  [31:0] r_d;
    always @(posedge pix) begin r_w <= take | c_w; {r_n, r_d} <= c_w ? {c_reg, c_data} : {load_reg, load_data}; end
    reg         gave = 0;                   // not before the sprites' table is copied
    wire        copying;
    always @(posedge pix) if (!copying & !take & !r_w) gave <= g[2];
    assign p_ack = gave;
    // ---- the text
    wire        f_go, f_done, b_we;
    wire [29:5] f_addr;
    wire [6:0]  f_lines, f_place, b_ra;
    wire [8:0]  b_wa;
    wire [255:0] b_q;
    wire [11:0] px, py, g_left, g_line;
    wire [12:0] g_right;
    wire [1:0]  any;
    wire        px_step, enter, g_want, g_seen, t_in, t_gfx, t_front, t_ink, v_7, h_7, vs_7;
    wire [23:0] back;
    wire        last_rep, s_ended, s_starts, s_wipes;
    wire [11:0] s_line;
    text text (.pix(pix), .reset(p_reset), .w(r_w), .w_reg(r_n), .w_data(r_d), .hidden(p_hidden), .late(p_late),
        .x(x), .visible(visible), .hsync(hsync), .vsync(vsync), .y_visible(y_visible), .y_last(y_last), .width(width),
        .last_rep(last_rep), .s_ended(s_ended), .s_starts(s_starts), .s_line(s_line), .s_wipes(s_wipes),
        .px(px), .py(py), .px_step(px_step), .enter(enter), .g_left(g_left), .g_right(g_right), .any(any), .g_want(g_want), .g_line(g_line), .g_seen(g_seen),
        .go(f_go), .f_addr(f_addr), .f_lines(f_lines), .f_place(f_place), .done(f_done), .b_addr(b_ra), .b_q(b_q),
        .font_addr(p_font_addr), .font_q(p_font_q), .pal_addr(p_pal_addr),
        .back(back), .o_in(t_in), .o_gfx(t_gfx), .o_front(t_front), .o_ink(t_ink), .o_visible(v_7), .o_hsync(h_7), .o_vsync(vs_7));
    // ---- the graphics
    wire        g_go, g_done, g_we, g_in;
    wire [29:5] g_addr;
    wire [8:0]  g_lines, g_place, g_ra;
    wire [255:0] g_q;
    wire [31:0] g_argb;
    wire [7:0]  g_alpha;
    reg         g_in8;                      // one tick later, as the text
    reg  [31:0] g_argb8;
    always @(posedge pix) begin g_in8 <= g_in; g_argb8 <= g_argb; end
    gfx gfx (.pix(pix), .reset(p_reset), .w(r_w), .w_reg(r_n), .w_data(r_d), .late(g_late), .left(g_left), .right(g_right),
        .want_in(g_want), .want_line(g_line), .want_seen(g_seen), .enter(enter), .starts(s_starts), .visible(visible), .px(px), .py(py), .px_step(px_step),
        .go(g_go), .f_addr(g_addr), .f_lines(g_lines), .f_place(g_place), .done(g_done), .b_addr(g_ra), .b_q(g_q),
        .pal_addr(g_pal_addr), .pal_q(g_pal_q), .o_in(g_in), .o_argb(g_argb), .alpha(g_alpha));
    // ---- their lines from the DDR3
    wire        s_go, s_done, row_we, m_solid, m_visible, m_hsync, m_vsync;
    wire [5:0]  s_count, s_gray;
    wire [4:0]  s_a, s_b;
    wire [27:0] s_order;
    wire [2:0]  s_last;
    wire [23:0] m_rgb;
    videofetch fetch (.d_clk(v_clk), .g_go(g_go), .g_addr(g_addr), .g_lines(g_lines), .g_place(g_place), .g_done(g_done),
        .t_go(f_go), .t_addr(f_addr), .t_lines(f_lines), .t_place(f_place), .t_done(f_done),
        .s_go(s_go), .s_count(s_count), .s_done(s_done), .s_gray(s_gray), .s_a(s_a), .s_order(s_order), .s_b(s_b), .s_last(s_last), .s_we(row_we),
        .v_sel(v_sel), .v_addr(v_addr), .v_take(v_take), .v_valid(v_valid), .v_data(v_data), .g_we(g_we), .t_we(b_we), .wa(b_wa), .any(any));
    linebuffer #(.BITS(7)) t_buffer (.w_clk(v_clk), .we(b_we), .wa(b_wa[6:0]), .d(v_data), .r_clk(pix), .ra(b_ra), .q(b_q));
    linebuffer #(.BITS(9)) g_buffer (.w_clk(v_clk), .we(g_we), .wa(b_wa), .d(v_data), .r_clk(pix), .ra(g_ra), .q(g_q));
    mix mix (.pix(pix), .visible(v_7), .hsync(h_7), .vsync(vs_7), .back(back), .t_in(t_in), .t_gfx(t_gfx), .t_front(t_front), .t_ink(t_ink),
        .t_rgb(p_pal_q[23:0]), .g_in(g_in8), .g_argb(g_argb8), .g_alpha(g_alpha), .rgb(m_rgb), .solid(m_solid), .o_visible(m_visible), .o_hsync(m_hsync), .o_vsync(m_vsync));
    // ---- the sprites
    sprites sprites (.pix(pix), .reset(p_reset), .w(r_w), .w_reg(r_n), .w_data(r_d), .copying(copying), .t_addr(p_spr_addr), .t_q(p_spr_q),
        .width(width), .ended(s_ended), .starts(s_starts), .next(s_line), .wipes(s_wipes), .visible(visible), .px(px), .px_step(px_step), .half(py[0]), .last_rep(last_rep),
        .d_clk(v_clk), .go(s_go), .f_count(s_count), .done(s_done), .f_gray(s_gray), .f_a(s_a), .f_b(s_b), .f_order(s_order), .f_last(s_last),
        .p_we(row_we), .p_wa(b_wa[7:0]), .p_d(v_data), .pal_addr(s_pal_addr), .pal_q(s_pal_q),
        .i_rgb(m_rgb), .i_visible(m_visible), .i_hsync(m_hsync), .i_vsync(m_vsync), .i_solid(m_solid),
        .rgb(rgb), .o_visible(t_visible), .o_hsync(t_hsync), .o_vsync(t_vsync), .over(s_over), .c_go(c_go), .c_item(c_item), .c_ack(c_ack));
    hdmi hdmi (.pix(pix), .fast(fast), .clear(clear), .reset(p_reset | !show[1]), .red(rgb[23:16]), .green(rgb[15:8]), .blue(rgb[7:0]),
        .visible(t_visible), .hsync(t_hsync), .vsync(t_vsync),
        .mode(pix_mode), .sound_on(snd_on), .sample(snd_sample), .sample_new(snd_new), .tmds_p(tmds_p), .tmds_n(tmds_n));
    assign hdmi_psv = hdmi_on;
endmodule
