// sprites.v: 32 sprites over the picture of video.v.
//
//   A sprite: 16 x 16 pixels of 8 bits each, a color number (0 - 255) of the same
//   palette as the text and the graphics; 0 is transparent: what is below shows. Each
//   sprite can be flipped (H, V) and made twice as wide (X2) and twice as high (Y2):
//   then each of its pixels is 2 wide or 2 high, the sprite 32 x 16, 16 x 32 or
//   32 x 32. Sprites are placed in screen coordinates: the text window, its scroll
//   and the bases move nothing.
//
//   Priority: a sprite of a lower number is in front of one of a higher number; every
//   sprite is in front of the text and the graphics.
//
// ---------------------------------------------------------------- how
// A sprite line buffer. While the display draws one line, the sprite engine puts the
// sprites of a later line into a buffer of 640 entries, one for each pixel: its color
// (0: no sprite there) and the number of the sprite. The display reads that buffer as
// it draws the line, puts a color that is not 0 in place of the text's or the
// graphics' color, and clears each entry behind it for the line after the next.
//
// Two buffers, one for the even lines and one for the odd ones. The engine's job for
// line L starts at x = 648 of line L - 2 (when the display has read and cleared that
// buffer, 640 pixels and a few ticks of pipe) and must be done by x = 648 of line L - 1,
// when the next job starts: 800 ticks of the pixel clock. The engine goes through the
// sprites from 0 to 31; a sprite costs
//      2 ticks                           not on the line (off, or another height)
//      2 + its width + 1 ticks           on it: 19 (16 wide), 35 (X2)
// So all 32 sprites fit on one line at 16 wide; with X2 about 22. A job that is not
// done when the next starts stops there: the sprites it did not reach are missing on
// that line, and OVER in SPR_STATUS says so. Sprite 0 (the mouse's pointer) comes
// first and is never the one left out.
//
// The engine writes a pixel only where the entry is still 0 (front to back), so a
// sprite of a higher number never covers one of a lower number. Where it finds the
// entry taken, the two sprites collide: both get their bit in SS_COLL. Where the
// display shows a sprite's pixel over a background pixel that is not empty, the
// sprite gets its bit in SB_COLL. Not empty: in a graphics block a pixel whose color
// is not 0, in a text block a pixel of the character (ink, not paper).
//
// ---------------------------------------------------------------- the sprite table
// 32 entries of 2 words, written by the processor whenever it likes (the shadow table).
// The engine draws from a copy of its own (the live table). The shadow table goes into
// the live table at the start of line 522, in the vertical blank (about 1.5 us), unless
// HOLD is 1: so a whole frame is drawn with one table, and a program that moves its
// sprites in the frame interrupt (after line 479) has 42 lines (1.3 ms) before the
// copy. With HOLD = 1 the sprites stay as they were while the program changes many of
// them; HOLD = 0 again shows all the changes in the same frame.
//
//   sprite n, POS  (0x30800 + 8n):    bits 10..0   X, signed (-1024 .. 1023): the
//                                                  column of its left edge
//                                     bits 26..16  Y, signed: the line of its top edge
//   sprite n, LOOK (0x30804 + 8n):    bits 5..0    the pattern (0 - 63)
//                                     bit 16       ON: shown
//                                     bit 17       HFLIP: left and right swapped
//                                     bit 18       VFLIP: top and bottom swapped
//                                     bit 19       X2: twice as wide
//                                     bit 20       Y2: twice as high
//   The other bits are kept but do nothing. The table reads back what was written.
//
// ---------------------------------------------------------------- the patterns
// 64 patterns of 16 x 16 bytes (256 bytes each, 16 KB): pattern p, row r, column c
// (0 - 15, the left one 0) at 0x34000 + 256p + 16r + c, a byte, little-endian: the word
// at 0x34000 + 256p + 16r + 4k holds columns 4k .. 4k+3, column 4k in bits 7..0.
// Write only (reads give 0). Several sprites can show the same pattern. A pattern
// changes at once, also while it is shown.
//
// ---------------------------------------------------------------- the registers
//   0x30040  SPR_CTRL     bit 0 HOLD: the table is not copied (see above)
//                         bit 1 SSIE: interrupt while SS_COLL is not 0
//                         bit 2 SBIE: interrupt while SB_COLL is not 0
//   0x30044  SPR_STATUS   read: bit 0 SS (SS_COLL is not 0), bit 1 SB (SB_COLL is not
//                         0), bit 2 OVER (a line had more sprites than it had time
//                         for); write: a 1 in bit 2 clears OVER
//   0x30048  SS_COLL      bit n: sprite n has touched another sprite
//   0x3004C  SB_COLL      bit n: sprite n has touched the background
//                         Both collect frame after frame: the display's findings
//                         of a frame come in once, at line 480, ORed into what is
//                         there. A 1 written clears its bit.
//
//   irq = (SSIE & SS) | (SBIE & SB): a level, on cpu_clk. video.v ORs it into the
//   line interrupt (line 0 of the interrupt controller, vector 16): its handler reads
//   SPR_STATUS and clears SS_COLL and SB_COLL (or SSIE and SBIE).
//
// ---------------------------------------------------------------- the clocks
// The processor's side ticks with cpu_clk: the registers, the shadow table, the copy,
// the write ports of the live table and of the patterns. The engine and the display
// side tick with the pixel clock clk, as do the line buffers (both ports). The copy's
// start and the collisions cross with a toggle and two flip-flops each; what they
// carry stays steady long enough.
//
// Block memory: 8 blocks for the patterns, 1 for each line buffer, 1 for the shadow
// table, 1 for the live table.

module sprites (
    // ---- the display, on the pixel clock
    input  wire        clk,
    input  wire [9:0]  x,               // the raster, as video.v gets it
    input  wire [9:0]  y,
    input  wire [7:0]  bg_number,       // the background's color number of the pixel
    input  wire        bg_opaque,       //   x - 8 (video.v's 'number'), and not empty
    output wire [7:0]  number,          // the color number with the sprites over it

    // ---- the processor, on its clock (video.v's bus, its 18-bit addresses)
    input  wire        cpu_clk,
    input  wire        cpu_sel,
    input  wire        cpu_we,
    input  wire [3:0]  cpu_be,
    input  wire [17:0] cpu_addr,
    input  wire [31:0] cpu_wdata,
    output wire        hit,             // the address is the sprites'
    output wire [31:0] cpu_rdata,
    output wire        cpu_ready,
    output wire        irq
);
    // ================================================================ memories
    (* ram_style = "block" *) reg [31:0] patterns [0:4095];    // {pattern, row, word}
    (* ram_style = "block" *) reg [31:0] shadow   [0:63];      // {sprite, LOOK}
    (* ram_style = "block" *) reg [31:0] live     [0:63];
    (* ram_style = "block" *) reg [15:0] buf0     [0:1023];    // the even lines: 12..8 the
    (* ram_style = "block" *) reg [15:0] buf1     [0:1023];    //   sprite, 7..0 its color

    integer m;
    initial begin
        for (m = 0; m < 2048; m = m + 1) begin     // two halves: yosys unrolls at most
            patterns[m] = 32'h0;                     // 4000 rounds of a loop
            patterns[m + 2048] = 32'h0;
        end
        for (m = 0; m < 64;   m = m + 1) begin shadow[m] = 32'h0; live[m] = 32'h0; end
        for (m = 0; m < 1024; m = m + 1) begin buf0[m] = 16'h0; buf1[m] = 16'h0; end
    end

    // ================================================================ processor side
    wire is_regs  = (cpu_addr[17:4] == 14'h3004);       // 0x30040 - 0x3004F
    wire is_table = (cpu_addr[17:8] == 10'h308);        // 0x30800 - 0x308FF
    wire is_pat   = (cpu_addr[17:14] == 4'b1101);       // 0x34000 - 0x37FFF
    assign hit    = is_regs | is_table | is_pat;
    wire write    = cpu_sel & cpu_we;

    always @(posedge cpu_clk) begin : w_patterns
        integer i;
        for (i = 0; i < 4; i = i + 1)
            if (write & is_pat & cpu_be[i])
                patterns[cpu_addr[13:2]][8*i +: 8] <= cpu_wdata[8*i +: 8];
    end

    always @(posedge cpu_clk) begin : w_shadow
        integer i;
        for (i = 0; i < 4; i = i + 1)
            if (write & is_table & cpu_be[i])
                shadow[cpu_addr[7:2]][8*i +: 8] <= cpu_wdata[8*i +: 8];
    end

    // ---- the copy: shadow -> live, a word a tick, at the start of line 522
    reg        latch_toggle = 0;        // clk
    reg  [2:0] latch_sync = 0;          // cpu_clk
    wire       latch_event = latch_sync[2] != latch_sync[1];

    reg        hold = 0, ssie = 0, sbie = 0;
    reg        copying = 0;
    reg  [5:0] copy_rd = 0;             // the word read now
    reg        copy_we = 0;             // the word read in the tick before is written now
    reg  [5:0] copy_wa = 0;

    // the shadow table's read port: the copy's, else the processor's
    wire [5:0] shadow_a = copying ? copy_rd : cpu_addr[7:2];
    reg [31:0] shadow_q;
    always @(posedge cpu_clk) shadow_q <= shadow[shadow_a];

    always @(posedge cpu_clk) begin
        latch_sync <= {latch_sync[1:0], latch_toggle};
        copy_we    <= copying;
        copy_wa    <= copy_rd;
        if (copying) begin
            copy_rd <= copy_rd + 6'd1;
            if (copy_rd == 6'd63) copying <= 0;
        end else if (latch_event & ~hold) begin
            copying <= 1;
            copy_rd <= 6'd0;
        end
    end

    always @(posedge cpu_clk)
        if (copy_we) live[copy_wa] <= shadow_q;

    // A read of the table: the address in the first tick (when no copy is under way),
    // the word in the second, with cpu_ready.
    reg  table_got = 0;
    wire table_read = cpu_sel & ~cpu_we & is_table;
    always @(posedge cpu_clk) table_got <= table_read & ~table_got & ~copying;

    // ---- the collisions, from the display: a frame's findings, steady for a frame
    reg [31:0] ss_snap = 0, sb_snap = 0;    // clk
    reg        over_snap = 0;
    reg        coll_toggle = 0;
    reg  [2:0] coll_sync = 0;               // cpu_clk
    wire       coll_event = coll_sync[2] != coll_sync[1];

    reg [31:0] ss_coll = 0, sb_coll = 0;    // cpu_clk
    reg        over = 0;
    wire [3:0] reg_n = cpu_addr[3:0] >> 2;  // 0 CTRL, 1 STATUS, 2 SS_COLL, 3 SB_COLL
    wire       reg_w = write & is_regs;

    always @(posedge cpu_clk) begin : w_regs
        integer i;
        coll_sync <= {coll_sync[1:0], coll_toggle};
        if (reg_w & (reg_n == 4'd0) & cpu_be[0]) begin
            hold <= cpu_wdata[0];
            ssie <= cpu_wdata[1];
            sbie <= cpu_wdata[2];
        end
        // cleared by a 1, set by the display (a finding wins)
        for (i = 0; i < 32; i = i + 1) begin
            ss_coll[i] <= (ss_coll[i] & ~(reg_w & (reg_n == 4'd2) & cpu_be[i/8] & cpu_wdata[i]))
                        | (coll_event & ss_snap[i]);
            sb_coll[i] <= (sb_coll[i] & ~(reg_w & (reg_n == 4'd3) & cpu_be[i/8] & cpu_wdata[i]))
                        | (coll_event & sb_snap[i]);
        end
        over <= (over & ~(reg_w & (reg_n == 4'd1) & cpu_be[0] & cpu_wdata[2]))
              | (coll_event & over_snap);
    end

    wire ss_any = |ss_coll;
    wire sb_any = |sb_coll;
    assign irq = (ssie & ss_any) | (sbie & sb_any);

    reg [31:0] regs_value;
    always @*
        case (reg_n)
            4'd0:    regs_value = {29'h0, sbie, ssie, hold};
            4'd1:    regs_value = {29'h0, over, sb_any, ss_any};
            4'd2:    regs_value = ss_coll;
            4'd3:    regs_value = sb_coll;
            default: regs_value = 32'h0;
        endcase

    assign cpu_ready = cpu_sel & hit & (cpu_we | ~is_table | table_got);
    assign cpu_rdata = is_regs ? regs_value : is_table ? shadow_q : 32'h0;

    // ================================================================ the engine
    // On clk. Job: the line L = y + 2 (round at 525), started at x = 648 when L < 480.
    localparam IDLE = 3'd0, LOOK = 3'd1, POS = 3'd2, DRAW = 3'd3, NEXT = 3'd4;

    reg  [2:0]  state = IDLE;
    reg  [8:0]  ty = 0;                 // the line of the job
    reg         half = 0;               // its buffer: ty[0]
    reg  [4:0]  s = 0;                  // the sprite
    reg  [31:0] look = 0;               // its LOOK
    reg  [3:0]  row = 0;                // the row of its pattern on line ty
    reg  [11:0] sx = 0;                 // its X, signed (12 bits)
    reg  [4:0]  i = 0;                  // the pixel of the sprite's width (0 .. 31)
    reg  [5:0]  ar_a = 0;               // the live table's read address
    reg  [31:0] ar_q;
    always @(posedge clk) ar_q <= live[ar_a];

    reg  [31:0] ss_acc = 0, sb_acc = 0; // this frame's findings so far
    reg         over_acc = 0;

    wire [9:0]  y2     = (y >= 10'd523) ? y - 10'd523 : y + 10'd2;   // the line of a job
    wire        start  = (x == 10'd648) & (y2 < 10'd480);

    // The sprite's place on line ty: the POS word arrives in ar_q in state POS.
    wire [11:0] pos_y  = {ar_q[26], ar_q[26:16]};
    wire [11:0] dy     = {3'b000, ty} - pos_y;
    wire        tall   = look[20];                                  // Y2
    wire        on_line = look[16] & ~dy[11] & (tall ? (dy[10:5] == 0) : (dy[10:4] == 0));
    wire [3:0]  dy_row = tall ? dy[4:1] : dy[3:0];

    wire        wide   = look[19];                                  // X2
    wire        last   = wide ? (i == 5'd31) : (i == 5'd15);
    wire [3:0]  col_n  = wide ? i[4:1] : i[3:0];
    wire [3:0]  col    = look[17] ? ~col_n : col_n;                 // HFLIP
    wire [11:0] px     = sx + {7'b0, i};

    // The pipe: in DRAW the pattern's word and the buffer's entry of pixel i are asked
    // for (the addresses straight from i); in the tick after they are there, with the
    // pixel's p_*, and the entry is written.
    wire [11:0] pr_a = {look[5:0], row, col[3:2]};   // DRAW's pixel, at once
    reg  [31:0] pr_q;
    always @(posedge clk) pr_q <= patterns[pr_a];

    reg         p_go = 0;               // a pixel in the pipe
    reg  [1:0]  p_byte = 0;
    reg  [9:0]  p_x = 0;
    reg  [4:0]  p_s = 0;
    wire [7:0]  p_color = pr_q >> {p_byte, 3'b000};

    // the engine's ports of its buffer
    wire [9:0]  e_ra = px[9:0];
    reg  [15:0] q0, q1;                 // the two buffers' read ports
    wire [15:0] e_q;                    // the entry asked for in the tick before
    wire        e_hit   = p_go & (p_color != 8'h00);
    wire        e_free  = (e_q[7:0] == 8'h00);
    wire        e_we    = e_hit & e_free;
    wire [15:0] e_wd    = {3'b000, p_s, p_color};

    // The live table is read a word a tick (ar_a, the word in ar_q one tick later):
    //   LOOK   ask for POS of s                          (after a drawn sprite only)
    //   POS    LOOK of s comes; ask for LOOK of s + 1
    //   NEXT   POS of s comes; ask for POS of s + 1; on the line: DRAW, else on with
    //          s + 1 in POS (its LOOK comes then): 2 ticks a sprite not on the line
    //   DRAW   a pixel a tick; at the last one ask for LOOK of s + 1, then LOOK
    always @(posedge clk) begin
        p_go <= 0;
        if (start) begin
            state <= LOOK;
            ty    <= y2[8:0];
            half  <= y2[0];
            s     <= 5'd0;
            ar_a  <= 6'd1;                                  // sprite 0's LOOK
        end else case (state)
            LOOK: begin
                ar_a  <= {s, 1'b0};
                state <= POS;
            end
            POS: begin
                look  <= ar_q;
                ar_a  <= {s + 5'd1, 1'b1};
                state <= NEXT;
            end
            NEXT: begin
                ar_a <= {s + 5'd1, 1'b0};
                if (on_line) begin
                    row   <= look[18] ? ~dy_row : dy_row;   // VFLIP
                    sx    <= {ar_q[10], ar_q[10:0]};
                    i     <= 5'd0;
                    state <= DRAW;
                end else if (s == 5'd31) state <= IDLE;     // done
                else begin
                    s     <= s + 5'd1;
                    state <= POS;
                end
            end
            DRAW: begin
                p_go   <= ~px[11] & (px[10:0] < 11'd640);
                p_byte <= col[1:0];
                p_x    <= px[9:0];
                p_s    <= s;
                i      <= i + 5'd1;
                if (last) begin
                    if (s == 5'd31) state <= IDLE;
                    else begin
                        s     <= s + 5'd1;
                        ar_a  <= {s + 5'd1, 1'b1};
                        state <= LOOK;
                    end
                end
            end
            default: ;
        endcase
    end

    // The display has buffer y[0] while it draws and clears it (see the line buffers).
    wire       d_on  = (y < 10'd480) & (x < 10'd648);
    wire       d0    = d_on & ~y[0];             // the display has buffer 0
    wire       d1    = d_on &  y[0];
    wire [9:0] d_ra  = x - 10'd7;                // the entry of pixel x - 7 ...
    wire [9:0] d_wa  = x - 10'd8;                // ... read; pixel x - 8 cleared
    wire       d_rv  = (x >= 10'd7) & (x <= 10'd646);
    wire       d_wv  = (x >= 10'd8);             // and below 648 (d_on)

    // ---- the display: the entry of pixel x - 8, read in the tick before
    reg d_valid = 0, d_half = 0;
    always @(posedge clk) begin
        d_valid <= d_on & d_rv;
        d_half  <= y[0];
    end
    wire [15:0] d_q    = d_half ? q1 : q0;
    wire        d_show = d_valid & (d_q[7:0] != 8'h00);
    wire        d_coll = d_show & bg_opaque;

    // ---- the collisions found by the engine, and the frame's snapshot
    wire e_coll = e_hit & ~e_free;
    wire cut    = start & (state != IDLE);          // the last job was not done
    always @(posedge clk) begin
        if (e_coll) begin
            ss_acc[p_s]      <= 1'b1;
            ss_acc[e_q[12:8]] <= 1'b1;
        end
        if (d_coll) sb_acc[d_q[12:8]] <= 1'b1;
        if (cut)    over_acc <= 1'b1;
        if (y == 10'd480 && x == 10'd700) begin           // the frame is drawn
            ss_snap     <= ss_acc;
            sb_snap     <= sb_acc;
            over_snap   <= over_acc;
            ss_acc      <= 32'h0;
            sb_acc      <= 32'h0;
            over_acc    <= 0;
            coll_toggle <= ~coll_toggle;
        end
        if (y == 10'd522 && x == 10'd0) latch_toggle <= ~latch_toggle;
    end

    // ================================================================ the line buffers
    // The display has buffer y[0] while it draws and clears it: lines below 480, x below
    // 648. Every other tick both buffers are the engine's (it only uses 'half').

    always @(posedge clk) begin
        if (d0 ? d_wv : (e_we & ~half)) buf0[d0 ? d_wa : p_x] <= d0 ? 16'h0 : e_wd;
        q0 <= buf0[d0 ? d_ra : e_ra];
    end
    always @(posedge clk) begin
        if (d1 ? d_wv : (e_we & half)) buf1[d1 ? d_wa : p_x] <= d1 ? 16'h0 : e_wd;
        q1 <= buf1[d1 ? d_ra : e_ra];
    end
    assign e_q = half ? q1 : q0;

    assign number = d_show ? d_q[7:0] : bg_number;
endmodule
