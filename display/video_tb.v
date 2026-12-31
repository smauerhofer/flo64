// video_tb.v: the video unit with the DDR3 behind it (../ddr3, the model). A program writes the registers at random (+seed=n; 0: a full screen) in mode +mode=n with
// scale +scale=n; a second description of the layers and the sprites, in divisions and remainders as video.md has it, says what each pixel must be.
// New registers are written in the middle of a frame: it must stay as it is, and the next one must have them all. +dump=file: picture.py.
// With SMALL a small raster of 256 x 96 takes raster.v's place: many frames in a short time, then, with +late, LATE and the interrupt of every line.
`timescale 1ns/1ps
`ifdef SMALL
module raster (input wire pix, reset, input wire [2:0] mode, output reg [11:0] x, y, output wire visible, y_visible, y_last, hsync, vsync, output wire [11:0] width, height);
    wire [11:0] x_last = (mode == 0) ? 799 : 1649;                  // as long as a real line
    assign width = 256, height = 96, visible = (x < 256) & (y < 96), y_visible = (y < 96), hsync = (x >= 280) & (x < 300), vsync = (y >= 98) & (y < 100), y_last = (y == 107);
    always @(posedge pix) if (reset) begin x <= 256; y <= 95; end
        else begin x <= (x == x_last) ? 12'd0 : x + 1'b1; if (x == x_last) y <= y_last ? 12'd0 : y + 1'b1; end
endmodule
`endif
module video_tb;
    reg          clk = 0, reset = 1;
    always #10 clk = !clk;
    reg          io_sel = 0, io_we = 0;
    reg  [1:0]   io_size = 2;
    reg  [16:0]  io_addr = 0;
    reg  [31:0]  io_wdata = 0;
    wire [31:0]  io_rdata;
    wire         io_ready, irq_line, irq_frame, v_clk, v_sel, v_take, v_valid, ready;
    wire [29:5]  v_addr;
    wire [255:0] v_data;
    video #(.FONT0("build/font0.hex"), .FONT1("build/font1.hex"), .FONT2("build/font2.hex"), .FONT3("build/font3.hex"), .PALETTE("palette.hex")) dut (
        .clk(clk), .reset(reset), .io_sel(io_sel), .io_we(io_we), .io_size(io_size), .io_addr(io_addr), .io_wdata(io_wdata), .io_rdata(io_rdata),
        .io_ready(io_ready), .irq_line(irq_line), .irq_frame(irq_frame), .v_clk(v_clk), .v_sel(v_sel), .v_addr(v_addr), .v_take(v_take),
        .v_valid(v_valid), .v_data(v_data));
    ddr3 mem (.b_sel(1'b0), .b_we(1'b0), .b_addr(25'd0), .b_wdata(256'd0), .b_bytes(32'd0),
        .clk(clk), .reset(reset), .sel(1'b0), .we(1'b0), .addr(25'd0), .wdata(256'd0), .bytes(32'd0), .ready(ready),
        .v_clk(v_clk), .v_sel(v_sel), .v_addr(v_addr), .v_take(v_take), .v_valid(v_valid), .v_data(v_data));

    integer      seed = 1, mode = 0, scale = 1, wrong = 0, i, j, k, dump = 0, W, H, PW, PH, PC, frames = 3, plain = 0, limit = 9999;
    task bad(input [8*40-1:0] what); begin wrong = wrong + 1; if (wrong < 20) $display("%0t %0s   WRONG", $time, what); $fflush; end endtask
    function integer rnd(input integer n); rnd = $unsigned($random(seed)) % n; endfunction
    reg  [31:0]  got;
    integer      i_ticks;
    reg  [31:0]  colour [0:255];
    initial $readmemh("palette.hex", colour);
    task access(input we, input [16:0] a, input [31:0] d);
        begin
            @(posedge clk); #1 io_sel = 1; io_we = we; io_addr = a; io_wdata = d; i_ticks = 0;
            #1; while (!io_ready) begin @(posedge clk); #2; i_ticks = i_ticks + 1; if (i_ticks > 80) begin bad("no io_ready"); $display("1 or more wrong"); $finish; end end
            got = io_rdata; @(posedge clk); #1 io_sel = 0;
        end
    endtask
    // ---- the cells and the pixels in the memory, as ../ddr3/model.v has them
    function [31:0] cellat(input [29:0] a);
        reg [31:0] h;
        begin
            h = {a[29:2], 2'b11} * 32'h9E37_79B1; h = h ^ (h >> 15) ^ (h << 7);
            if (a[29:21] == 9'h1E0) case (a[20:19])                // the flag GFX of a cell: any, none, few, all
                2'd0: ; 2'd1: h[13] = 0; 2'd2: h[13] = h[13] & (a[9:5] == 5'd9); default: h[13] = 1;
            endcase
            if (a[29:21] == 9'h1E9) case (a[20:19])                // sprites: any, all or nothing of each pixel, of each byte; whole lines
                2'd0: ; 2'd1: h[31:24] = {8{h[31]}}; 2'd2: h = h & {{8{h[31]}}, {8{h[22]}}, {8{h[13]}}, {8{h[4]}}}; default: h = (a[7:5] == 3'd2) ? 32'd0 : h | 32'hFF00_0000;
            endcase
            cellat = h;
        end
    endfunction
    initial mem.mc.varied = 1;
    // ---- the registers as written (n_) and as they count (l_), in order: ctrl base stride vw vh sx sy vx vy w h top rows offset rate back;
    // and the graphics' from 16 on: ctrl base stride vw vh sx sy vx vy w h key
    integer      nr [0:31], lr [0:31], fmt, region = 0, g_orders = 0;
    always @(dut.g_go) g_orders = g_orders + 1;
    reg          hid_ref = 0;
    integer      hid_n = 0;                                         // BLINK and FLASH turn over every RATE frames
    always @(posedge clk) if (dut.blank_begins) begin
        #200 for (j = 0; j < 32; j = j + 1) lr[j] = nr[j];
        if (lr[14] == 0) begin hid_ref = 0; hid_n = 0; end
        else if (hid_n + 1 >= lr[14]) begin hid_ref = !hid_ref; hid_n = 0; end else hid_n = hid_n + 1;
    end
    initial for (j = 0; j < 32; j = j + 1) lr[j] = 0;
    reg  [31:0]  c, src;
    reg  [7:0]   bits, idx;
    reg  [23:0]  want;
    // ---- the copper: the list, which half of it counts, and a second description of it: what has run when an output line begins.
    // cr: the registers now; tf, gf: as the text's next row, the graphics' next line were fetched; ts, gs: as the ones shown were. sc_: the colours of the sprites
    reg  [63:0]  cl [0:1023], cm;
    integer      cop = 0, n_start = 0, l_start = 0, c_pc = 0, c_run = 0, c_irqs = 0, c_moves = 0, irqs = 0, irqs_then = 0, n_cirq = 0, row_was = -1, rw, cw, cg_, cn, m2, cap, low_sy = 0;
    reg          ending = 0;
    reg  [15:0]  only = 16'hFFFF;
    initial if ($value$plusargs("only=%h", only)) ;
    integer      cr [0:31], ts [0:31], tf [0:31], gs [0:31], gf [0:31];
    reg  [31:0]  sc_s [0:255], sc_f [0:255];
    always @(posedge clk) begin
        if (dut.blank_begins) begin irqs_then = irqs; l_start = n_start; end
        if (dut.cop_irq) irqs = irqs + 1;
    end
    initial if ($test$plusargs("dbg")) forever begin @(posedge dut.pix); if (dut.c_w | dut.take) $display("%0t x %0d y %0d: %b reg %0d %h passed %0d", $time, dut.x, dut.y, dut.c_w, dut.c_reg, dut.c_data, dut.copper.passed); end
    task cop_until(input integer passed);
        reg stay;
        begin
            stay = 0;
            while (c_run & !stay) begin
                cm = cl[c_pc];
                case (cm[63:62])
                    2'd0: begin
                        c_moves = c_moves + 1;
                        if (cm[45:42] == 1) colour[cm[41:34]] = cm[31:0];
                        else case ({cm[45:34], 2'd0})
                            14'h14: cr[15] = cm[31:0];
                            14'h44: cr[1] = cm[31:0];
                            14'h48: cr[2] = cm[31:0];
                            14'h4C: begin cr[3] = cm[15:0]; cr[4] = cm[31:16]; end
                            14'h50: begin cr[5] = cm[15:0]; cr[6] = cm[31:16]; end
                            14'h5C: begin cr[11] = cm[7:0]; cr[12] = cm[15:8]; cr[13] = cm[23:16]; end
                            14'h80: cr[16] = cm[31:0];
                            14'h84: cr[17] = cm[31:0];
                            14'h88: cr[18] = cm[31:0];
                            14'h8C: begin cr[19] = cm[15:0]; cr[20] = cm[31:16]; end
                            14'h90: begin cr[21] = cm[15:0]; cr[22] = cm[31:16]; end
                            14'h9C: cr[27] = cm[31:0];
                            default: ;
                        endcase
                    end
                    2'd1: if (cm[43:32] >= passed) stay = 1;
                    2'd2: c_irqs = c_irqs + 1;
                    default: c_run = 0;
                endcase
                if (!stay) begin if (c_pc == 1023) c_run = 0; c_pc = c_pc + 1; end
            end
        end
    endtask
    task cop_line(input integer Y);
        begin
            if (Y == 0) begin
                cop_until(H);                                       // the rest of the frame before
                if (irqs_then != c_irqs & !ending) begin bad("the copper's interrupts"); $display("%0d, not %0d", irqs_then, c_irqs); irqs = irqs - irqs_then + c_irqs; end
                for (cg_ = 0; cg_ < 32; cg_ = cg_ + 1) cr[cg_] = lr[cg_];
                c_run = cop; c_pc = l_start; row_was = -1;
            end
            cop_until(Y);
            if (Y == 0) begin low_sy = cr[6]; for (cg_ = 0; cg_ < 32; cg_ = cg_ + 1) begin tf[cg_] = cr[cg_]; gf[cg_] = cr[cg_]; end for (cg_ = 0; cg_ < 256; cg_ = cg_ + 1) sc_f[cg_] = colour[cg_]; end
            if (Y % (scale + 1) == 0) begin
                for (cg_ = 0; cg_ < 32; cg_ = cg_ + 1) begin gs[cg_] = gf[cg_]; gf[cg_] = cr[cg_]; end
                for (cg_ = 0; cg_ < 256; cg_ = cg_ + 1) begin sc_s[cg_] = sc_f[cg_]; sc_f[cg_] = colour[cg_]; end
                rw = Y / (scale + 1); cw = (lr[0] & 2) ? 16 : 8;
                if ((lr[0] & 1) && rw >= lr[8] && rw < lr[8] + lr[10]) begin
                    rw = (rw - lr[8] + low_sy % cw) / cw;
                    if (rw != row_was) begin for (cg_ = 0; cg_ < 32; cg_ = cg_ + 1) begin ts[cg_] = tf[cg_]; tf[cg_] = cr[cg_]; end row_was = rw; end
                end
            end
        end
    endtask
    task emit(input [1:0] what, input [13:0] where, input [31:0] value);
        begin cl[cn] = {what, 16'd0, where, value}; cn = cn + 1; end
    endtask
    task choose_copper;                                             // into the half of the list that does not run
        integer line, sp, g0;
        begin
            n_start = 512 - l_start; cn = n_start; line = -1; sp = nr[28] & 1;
            if (!plain & !region) begin
                cap = (rnd(8) == 0) ? 300 : rnd(12);                // before the first WAIT there is a lot of time
                while (line < H + 3 && cn < n_start + 480 - 40) begin
                    while (cap > 0 && cn < n_start + 500) begin
                        cap = cap - 1;
                        m2 = rnd(16); if (only[m2]) case (m2)      // +only=mask: only some kinds of MOVE
                            0:  emit(0, 14'h14, $random(seed));
                            1:  emit(0, 14'h44, 32'h3C00_0000 + (rnd(4) << 19) + 32 * rnd(4096));
                            2:  emit(0, 14'h48, 32 * (1 + rnd(40)));
                            3:  emit(0, 14'h4C, 8 + rnd(rnd(2) ? 300 : 30) + ((4 + rnd(70)) << 16));
                            4, 5:  emit(0, 14'h50, rnd(500) + (rnd(600) << 16));
                            6:  emit(0, 14'h5C, rnd(20) + (rnd(PH / 16 + 1) << 8) + (rnd(255) << 16));
                            7, 8:  emit(0, 14'h80, (rnd(8) != 0) + 2 * (rnd(2) ? (nr[16] >> 1) & 7 : rnd(6)) + (rnd(256) << 8) + (rnd(256) << 16));
                            9:  emit(0, 14'h84, 32'h3D00_0000 + 32 * rnd(4096));
                            10: emit(0, 14'h88, 32 * (1 + rnd(60)));
                            11: emit(0, 14'h8C, 64 + rnd(400) + ((30 + rnd(200)) << 16));
                            12: emit(0, 14'h90, rnd(800) + (rnd(400) << 16));
                            13: case (rnd(6))                       // no register of the copper's
                                0: emit(0, 14'h04, 0); 1: emit(0, 14'hC0, 0); 2: emit(0, 14'h300, 0); 3: emit(0, 14'h800 + 4 * rnd(512), 0); 4: emit(0, 14'h24, 0);
                                default: emit(0, 14'h9C, cellat(32'h3D00_0000 + 4 * rnd(4096)) & 32'hFFFF); endcase
                            default: begin
                                g0 = rnd(3) ? rnd(200) : 202 + rnd(54);
                                // the sprites' colours: at the end of a line of the picture only, and 40 at most
                                if (!sp | ((line + 1) % (scale + 1) == 0)) emit(0, 14'h400 + 4 * g0, $random(seed)); else emit(0, 14'h14, $random(seed));
                            end
                        endcase
                    end
                    if (rnd(6) == 0) emit(2, 0, 0);
                    line = line + 1 + ((rnd(3) == 0) ? 0 : rnd(rnd(2) ? 6 : H / 12));
                    if (rnd(10) == 0) emit(1, rnd(line + 1), 0);    // a WAIT for a line long past
                    emit(1, line, 0);
                    cap = rnd(8) ? rnd(6) : sp ? 40 : 80;
                    if (cn + cap > n_start + 498) line = H + 9;
                end
                if (n_start == 512 && rnd(2)) while (cn < 1023) emit(1, 0, 0);          // up to the last entry
                if (cn == 1023 && rnd(2)) emit(2, 0, 0); else emit(3, 0, 0);
            end else emit(3, 0, 0);
            for (m2 = n_start; m2 < cn; m2 = m2 + 1) begin access(1, 17'h2000 + 8 * m2, cl[m2][31:0]); access(1, 17'h2004 + 8 * m2, cl[m2][63:32]); end
            m2 = n_start + rnd(cn - n_start); access(0, 17'h2000 + 8 * m2, 0); if (got !== cl[m2][31:0]) bad("the copper's list");
            access(0, 17'h2004 + 8 * m2, 0); if (got !== cl[m2][63:32]) bad("the copper's list, high");
            access(1, 17'h104, n_start); access(0, 17'h104, 0); if (got !== n_start) bad("COP_START");
            access(0, 17'h108, 0); if (cop && got[9] !== (l_start != 0)) bad("COP_PC");
        end
    endtask
    // ---- the sprites: the table as written, and the one that is shown; SPR_CTRL is nr[28], lr[28]
    reg  [31:0]  ns [0:511], ls [0:511];
    integer      T, many_at, kind, i2, i3, n2, sz, f2;
    reg  [127:0] ss_ref = 0, sb_ref = 0;
    reg          over_ref = 0, unsure = 0;
    initial for (j = 0; j < 512; j = j + 1) begin ns[j] = 0; ls[j] = 0; end
    always @(posedge clk) if (dut.blank_begins) begin
        #300 if (lr[28][0] & !lr[28][3]) for (i3 = 0; i3 < 512; i3 = i3 + 1) ls[i3] = ns[i3];
    end
    task choose_sprites;
        begin
            // few and large ones; 128 small ones; 16 to 40 on the same lines; so many large ones there that the time is too short; and with plain: 32 of 64 x 64 on every line, the most there can be to do
            kind = rnd(5); many_at = rnd(PH);
            for (n2 = 0; n2 < 128; n2 = n2 + 1) begin
                sz = (kind == 4) ? 2 : (kind == 0) ? rnd(3) : rnd(3) / 2; f2 = rnd(2);
                ns[4*n2]     = ((rnd(PW + 80) - 60) & 32'hFFFF) + ((((kind == 2 | kind == 4) ? many_at + rnd(9) - 12 : rnd(PH + 80) - 60) & 32'hFFFF) << 16);
                ns[4*n2 + 1] = 32'h3D20_0000 + (rnd(4) << 19) + 32 * rnd(4096) + ((sz == 0 & f2 == 0) ? 16 * rnd(2) : 0);
                ns[4*n2 + 2] = (rnd((kind == 0) ? 12 : (kind == 2) ? 3 : (kind == 4) ? 4 : 2) == 0) + 2 * sz + 8 * f2 + 16 * rnd(4) + 64 * ((kind == 4) ? 2 + rnd(2) : (kind == 0) ? rnd(16) : rnd(3) ? 0 : rnd(16))
                               + (rnd(2) ? rnd(256) << 16 : 0) + ((rnd(2) ? 255 : rnd(256)) << 24);
                ns[4*n2 + 3] = rnd(2) ? 0 : (sz == 0 & f2 == 0) ? 16 * rnd(20) : 32 * rnd(20);
                // often just at the edges, or just outside
                i2 = 16 << sz;
                if (rnd(4) == 0) case (rnd(4))
                    0: ns[4*n2][15:0] = -(i2 << (ns[4*n2 + 2][7] ? 2 : ns[4*n2 + 2][6]));
                    1: ns[4*n2][15:0] = 1 - (i2 << (ns[4*n2 + 2][7] ? 2 : ns[4*n2 + 2][6]));
                    2: ns[4*n2][15:0] = PC - rnd(2);
                    default: ns[4*n2][31:16] = 1 - (i2 << (ns[4*n2 + 2][9] ? 2 : ns[4*n2 + 2][8]));
                endcase
                if (plain) begin
                    ns[4*n2]     = (n2 % 32) * (PW / 32) + (((n2 / 32) * 64) << 16);
                    ns[4*n2 + 1] = 32'h3D20_0000 + (rnd(4) << 19) + 32 * rnd(4096); ns[4*n2 + 2] = 32'hFF00_000D; ns[4*n2 + 3] = 512;
                end
            end
            for (n2 = 0; n2 < 512; n2 = n2 + 1) access(1, 17'h800 + 4 * n2, ns[n2]);
            n2 = rnd(512); access(0, 17'h800 + 4 * n2, 0); if (got !== ns[n2]) bad("the sprites' table");
            nr[28] = plain ? 1 : (rnd(6) != 0) + 2 * rnd(4) + 8 * (rnd(5) == 0); if ($test$plusargs("nosprites")) nr[28] = 0; access(1, 17'hC0, nr[28]);
            access(0, 17'hC0, 0); if (got !== nr[28]) bad("SPR_CTRL");
        end
    endtask
    // the list of a line: the first 32 on it; est: how many ticks they take at most, and at least on a line that is always done
    integer      list [0:31], n_list = 0, est, avail, lx, ly, lw, lh, lk, cov, alp, kk, own, cc_;
    reg          many = 0, skip = 0, solid;
    reg  [23:0]  sum_;
    reg  [31:0]  at_;
    task sprites_on(input integer py);
        begin
            n_list = 0; many = 0; est = 0;
            if (lr[28] & 1) for (lk = 0; lk < 128; lk = lk + 1) begin
                at_ = ls[4*lk + 2]; lx = $signed(ls[4*lk][15:0]); ly = $signed(ls[4*lk][31:16]);
                lw = (at_[2] ? 64 : at_[1] ? 32 : 16); lh = lw << (at_[9] ? 2 : at_[8]); lw = lw << (at_[7] ? 2 : at_[6]);
                if (at_[0] && py >= ly && py < ly + lh && lx < PC && lx + lw > 0) begin
                    if (n_list == 32) many = 1;
                    else begin
                        list[n_list] = lk; n_list = n_list + 1;
                        est = est + ((lx + lw > PC) ? PC - 1 : lx + lw - 1) / 4 - ((lx < 0) ? 0 : lx / 4) + 1 + 4 + (at_[3] ? lw : 4) / 4;
                    end
                end
            end
        end
    endtask
    task sprites_over(input integer px, input integer py);
        begin
            cov = 0; sum_ = 0; own = 0;
            for (lk = 0; lk < n_list; lk = lk + 1) begin
                cc_ = 4 * list[lk]; at_ = ls[cc_ + 2]; lx = $signed(ls[cc_][15:0]); ly = $signed(ls[cc_][31:16]);
                lw = (at_[2] ? 64 : at_[1] ? 32 : 16);
                if (px >= lx && px < lx + (lw << (at_[7] ? 2 : at_[6]))) begin
                    lx = (px - lx) >> (at_[7] ? 2 : at_[6]); ly = (py - ly) >> (at_[9] ? 2 : at_[8]);
                    if (at_[4]) lx = lw - 1 - lx;
                    if (at_[5]) ly = lw - 1 - ly;
                    lh = ls[cc_ + 1] + ly * (ls[cc_ + 3] ? ls[cc_ + 3] : at_[3] ? lw * 4 : lw) + (at_[3] ? lx * 4 : lx);
                    c = cellat({lh[29:2], 2'b00}); bits = c >> (8 * lh[1:0]); idx = bits + at_[23:16];
                    src = at_[3] ? c : (bits == 0) ? 0 : sc_s[idx];
                    alp = src[31:24] * (at_[31:24] + at_[31:24] / 128) / 256; alp = alp + alp / 128;
                    if (alp != 0) begin
                        if (cov != 0) begin ss_ref[own] = 1; ss_ref[list[lk]] = 1; end else own = list[lk];
                        kk = (256 - cov) * alp / 256; cov = cov + kk;
                        for (k = 0; k < 3; k = k + 1) sum_[8*k +: 8] = sum_[8*k +: 8] + kk * src[8*k +: 8] / 256;
                    end
                end
            end
            for (k = 0; k < 3; k = k + 1) want[8*k +: 8] = sum_[8*k +: 8] + (256 - cov) * want[8*k +: 8] / 256;
            if (cov != 0 & solid) sb_ref[own] = 1;
        end
    endtask
    // in the blank, when the frame's collisions have come over
    integer      n_coll = 0, n_over = 0, n_skip = 0, n_met = 0;
    reg  [255:0] coll_got;
    reg          sent = 0, tight = 0;
    integer      slow = 0;                                           // +slow=n: every line of the DDR3 takes n ticks more; the drawing waits for the patterns
    initial if ($value$plusargs("slow=%d", slow)) mem.mc.slow = slow;
    integer      n_blank = 0;
    always @(posedge clk) if (dut.loaded & dut.copying) bad("the frame interrupt before the sprites' table is copied");
    always @(negedge dut.sprites.sending) sent = 1;
    always @(posedge clk) if (dut.blank_begins) begin n_blank = n_blank + 1; sent = 0; end
    task check_sprites(input known);
        begin
            while (!sent) access(0, 17'h9C, 0);                     // the processor reads registers while they come: not in each other's way
            repeat (12) @(posedge clk);
            #1 if (known & !unsure & irq_frame != ((nr[28][1] & (ss_ref != 0)) | (nr[28][2] & (sb_ref != 0)))) bad("the collisions' interrupt");
            if (irq_frame) begin n_coll = n_coll + 1; access(0, 17'h28, 0); if (got[2:1] !== 2'b10) bad("IRQ_STATUS"); end
            access(1, 17'h28, 4); repeat (4) @(posedge clk); #1 if (irq_frame) bad("the collisions' interrupt stays");
            for (i2 = 0; i2 < 8; i2 = i2 + 1) begin access(0, 17'hD0 + 4 * i2, 0); coll_got[32*i2 +: 32] = got; end
            if (known & !unsure & (coll_got[127:0] !== ss_ref)) begin bad("SS_COLL"); $display("%h, not %h", coll_got[127:0], ss_ref); end
            if (known & !unsure & (coll_got[255:128] !== sb_ref)) begin bad("SB_COLL"); $display("%h, not %h", coll_got[255:128], sb_ref); end
            if (known & (ss_ref != 0 | sb_ref != 0)) n_met = n_met + 1;
            i2 = rnd(8); access(0, 17'hD0 + 4 * i2, 0); if (got !== 0) bad("a collision is not cleared");
            access(0, 17'hC4, 0); if (known & (got !== over_ref)) bad("OVERFLOW");
            access(0, 17'hC4, 0); if (got !== 0) bad("OVERFLOW is not cleared");
            ss_ref = 0; sb_ref = 0; over_ref = 0; unsure = 0;
        end
    endtask
    task choose;
        integer ch;
        begin
            choose_sprites;
            // the processor at the palette, while the copper writes there; these two colours are not the copper's
            if (cop) for (i = 0; i < 400; i = i + 1) begin access(1, 17'h400 + 4 * 201, colour[201]); access(0, 17'h400 + 4 * 200 + 4 * (i & 1), 0); if (got !== colour[200 + (i & 1)]) bad("a colour, while the copper runs"); end
            nr[0]  = 1 + 2 * rnd(2); ch = (nr[0] & 2) ? 16 : 8;
            nr[3]  = plain ? PW / 8 : 8 + rnd(rnd(2) ? 300 : 30);
            nr[4]  = 4 + rnd(70);
            nr[1]  = 32'h3C00_0000 + (rnd(4) << 19) + 32 * rnd(4096); if (region) nr[1] = 32'h3C08_0000;
            nr[2]  = ((nr[3] + 7) / 8 + rnd(4)) * 32;
            nr[5]  = plain ? 0 : rnd(nr[3] * 12); nr[6] = rnd(nr[4] * ch * 2);
            nr[7]  = plain ? 0 : rnd(4) ? rnd(PW / 3) : 0;  nr[8]  = rnd(4) ? rnd(PH / 3) : 0;
            nr[9]  = rnd(4) ? rnd(PW) : PW - nr[7];         nr[10] = rnd(4) ? rnd(PH) : PH - nr[8];
            if (plain) begin nr[9] = PW; nr[8] = 0; nr[10] = PH; end
            else if (rnd(4) == 0) begin                             // the picture's last line is a row's last one
                nr[10] = PH - nr[8]; nr[6] = nr[6] - nr[6] % ch + (2 * ch - nr[10] % ch) % ch;
            end
            nr[11] = rnd(20); nr[12] = rnd(4) ? rnd(PH / ch) : 0; nr[13] = rnd(255); nr[14] = rnd(3); nr[15] = $random(seed);
            fmt    = plain ? 5 : rnd(6);
            nr[19] = plain ? PW : 64 + rnd(400);            nr[20] = 30 + rnd(200);
            nr[16] = (rnd(5) != 0 | plain) + 2 * fmt + ((rnd(2) ? 255 : rnd(256)) << 8) + (rnd(256) << 16);
            nr[17] = 32'h3D00_0000 + 32 * rnd(4096);        nr[18] = (((nr[19] << fmt) + 255) / 256 + rnd(4)) * 32;
            nr[21] = plain ? 0 : rnd(nr[19] * 2);           nr[22] = rnd(nr[20] * 2);
            nr[23] = plain ? 0 : rnd(4) ? rnd(PW / 3) : 0;  nr[24] = plain ? 0 : rnd(4) ? rnd(PH / 3) : 0;
            nr[25] = rnd(4) & !plain ? rnd(PW) : PW - nr[23]; nr[26] = rnd(4) & !plain ? rnd(PH) : PH - nr[24];
            // every other time: the text over all of the graphics, few cells with GFX, and often only one line of the first row
            if (!plain & (rnd(2) == 0)) begin
                nr[0] = nr[0] | 1; nr[16] = nr[16] | 1; nr[1] = 32'h3C10_0000 + 32 * rnd(4096); if (rnd(2)) nr[6] = nr[6] | (ch - 1);
                nr[7] = 0; nr[9] = PW; nr[24] = nr[8]; nr[26] = nr[10];
            end
`ifdef SMALL
            // 256 pixels are shown in 3.4 us: too short to fetch the text's second row, if the first one shows one line only
            if (mode != 0 & scale == 0 & nr[6] % ch == ch - 1) tight = 1;
`endif
            nr[27] = cellat(nr[17] + rnd(nr[20]) * nr[18] + 4 * rnd(16)) & 32'hFFFF;
            access(1, 17'h40, nr[0]); access(1, 17'h44, nr[1]); access(1, 17'h48, nr[2]); access(1, 17'h4C, nr[3] + (nr[4] << 16));
            access(1, 17'h50, nr[5] + (nr[6] << 16)); access(1, 17'h54, nr[7] + (nr[8] << 16)); access(1, 17'h58, nr[9] + (nr[10] << 16));
            access(1, 17'h5C, nr[11] + (nr[12] << 8) + (nr[13] << 16)); access(1, 17'h60, nr[14]); access(1, 17'h14, nr[15]);
            access(1, 17'h80, nr[16]); access(1, 17'h84, nr[17]); access(1, 17'h88, nr[18]); access(1, 17'h8C, nr[19] + (nr[20] << 16));
            access(1, 17'h90, nr[21] + (nr[22] << 16)); access(1, 17'h94, nr[23] + (nr[24] << 16)); access(1, 17'h98, nr[25] + (nr[26] << 16));
            access(1, 17'h9C, nr[27]);
            if (cop) choose_copper;
            access(0, 17'h08, 0); if (got[1] !== 1) bad("PENDING");
            access(0, 17'h4C, 0); if (got !== nr[3] + (nr[4] << 16)) bad("a register");
        end
    endtask
    // ---- what a pixel must be
    integer      px, py, ch, tx, ty, s, row, col;
    reg          ink, shape, show;
    integer      fmt_, al;
    task expect_(input integer X, input integer Y);
        begin
            px = X / (scale + 1); py = Y / (scale + 1); ch = (lr[0] & 2) ? 16 : 8;
            want = cr[15]; show = 1; solid = 0;
            if (X == 0 && Y % (scale + 1) == 0) begin
                sprites_on(py); avail = T * (scale + 1) - 350;
                skip = dut.sprites.over_shown;                      // not all of it was drawn: allowed if there was too little time, or for the 33rd
                if (skip) begin over_ref = 1; n_over = n_over + 1; end
                if (skip & !many & est <= avail & slow == 0) bad("OVERFLOW, but there was time");
                if (many & !skip) bad("no OVERFLOW with 33 sprites");
                skip = skip & (est > avail | slow != 0); if (skip) begin unsure = 1; n_skip = n_skip + 1; end
            end
            if ((lr[0] & 1) && px >= lr[7] && px < lr[7] + lr[9] && py >= lr[8] && py < lr[8] + lr[10]) begin
                ty = py - lr[8] + low_sy % ch; s = ty / ch;
                if (ts[12] != 0 && s >= ts[11] && s < ts[11] + ts[12]) s = ts[11] + (s - ts[11] + ts[13]) % ts[12];
                row = (s + ts[6] / ch) % ts[4];
                tx  = px - lr[7] + ts[5]; col = (tx / 8) % ts[3];
                c   = cellat(ts[1] + row * ts[2] + col * 4);
                k   = c[10:8] * 4096 + c[7:0] * 16 + (c[11] ? ty % ch / 2 : ty % ch);
                case (k % 4) 0: bits = dut.f0.ram[k / 4]; 1: bits = dut.f1.ram[k / 4]; 2: bits = dut.f2.ram[k / 4]; default: bits = dut.f3.ram[k / 4]; endcase
                ink = bits[7 - tx % 8];
                if (c[15] & hid_ref) ink = 0;
                shape = ink; solid = ink;
                if (c[14] & !hid_ref) ink = !ink;
                idx = ink ? c[31:24] : c[23:16];
                want = colour[idx];
                show = c[13] & !(c[12] & shape);
            end
            // the graphics over it
            if (show && (gs[16] & 1) && px >= lr[23] && px < lr[23] + lr[25] && py >= lr[24] && py < lr[24] + lr[26]) begin
                fmt_ = (gs[16] >> 1) & 7; tx = (px - lr[23] + gs[21]) % gs[19]; ty = (py - lr[24] + gs[22]) % gs[20];
                k   = tx << fmt_;                                   // the pixel's first bit
                c   = cellat(gs[17] + ty * gs[18] + (k / 32) * 4);
                bits = c >> (8 * (k / 8 % 4));
                case (fmt_)
                    0: src = colour[((bits >> (7 - k % 8)) & 1) + (cr[16] >> 16) & 255];
                    1: src = colour[((bits >> (6 - k % 8)) & 3) + (cr[16] >> 16) & 255];
                    2: src = colour[((bits >> (4 - k % 8)) & 15) + (cr[16] >> 16) & 255];
                    3: src = colour[bits];
                    4: begin
                        c = (c >> (k % 32)) & 16'hFFFF;
                        src = {c[15:11], c[15:13], c[10:5], c[10:9], c[4:0], c[4:2]};
                        src[31:24] = (c == cr[27]) ? 0 : 255;
                    end
                    default: src = c;
                endcase
                if (src[31:24] != 0) solid = 1;
                al = (cr[16] >> 8) & 255; al = src[31:24] * (al + al / 128) / 256; al = al + al / 128;
                for (k = 0; k < 3; k = k + 1) want[8*k +: 8] = (al * src[8*k +: 8] + (256 - al) * want[8*k +: 8]) / 256;
            end
            if (n_list != 0) sprites_over(px, py);
        end
    endtask
    integer      X = 0, Y = 0, watched = 0, checked = 0;
    reg          vis_was = 0, checking = 0;
    always @(posedge dut.pix) begin
        if (dut.t_visible) begin
            if (X == 0 & n_blank != 0) cop_line(Y);
            if (checking) begin
                expect_(X, Y); checked = checked + 1;
                if (!skip & dut.rgb !== want) begin wrong = wrong + 1; if (wrong < 20) $display("%0t frame %0d, pixel %0d, line %0d: %h, not %h   WRONG", $time, watched, X, Y, dut.rgb, want); $fflush; end
                if (dump != 0 & watched == frames) $fwrite(dump, "%06x\n", dut.rgb);
            end
            X = X + 1;
        end else begin
            if (vis_was) begin
                if (checking & X != W) bad("the pixels of a line");
                X = 0; Y = Y + 1; if (Y == H) begin Y = 0; if (checking) watched = watched + 1; end
            end
        end
        vis_was = dut.t_visible;
        if (n_blank == 0) begin c_run = 0; X = 0; Y = 0; vis_was = 0; end
    end
    // ---- the interrupts
    wire         irq_frame_now = dut.blank_begins;
    integer      watched_all = 0;
    always @(posedge irq_frame_now) watched_all = watched_all + 1;
    integer      n_line = 0, n_frame = 0, name_seed;
    reg [8*80-1:0] name;
    initial begin
        if ($value$plusargs("seed=%d", seed)) ;
        if ($value$plusargs("mode=%d", mode)) ;
        if ($value$plusargs("scale=%d", scale)) ;
        if ($value$plusargs("frames=%d", frames)) ;
        plain = (seed == 0);
        if ($value$plusargs("dump=%s", name)) dump = $fopen(name, "w");
        if ($value$plusargs("lines=%d", limit)) ;
        case (mode) 0: begin W = 640; H = 480; end 1: begin W = 800; H = 600; end 2: begin W = 1024; H = 768; end 3: begin W = 1280; H = 720; end default: begin W = 1920; H = 1080; end endcase
        name_seed = seed; T = (mode == 0) ? 800 : (mode == 1) ? 1056 : (mode == 2) ? 1344 : (mode == 3) ? 1650 : 2200;
`ifdef SMALL
        W = 256; H = 96;
`endif
        PW = W / (scale + 1); PH = H / (scale + 1); PC = (W + scale) / (scale + 1);     // PC: with the last pixel, of which only a part is there
        for (i = 0; i < 32; i = i + 1) nr[i] = 0;
        dut.clocks.still = 1;                                       // the first blank waits for the registers
        repeat (4) @(posedge clk); #1 reset = 0;
        access(0, 17'h04, 0); if (got !== 32'h113) bad("MODE after a reset");
        access(0, 17'h44, 0); if (got !== 32'h3C00_0000) bad("TXT_BASE after a reset");
        access(0, 17'h58, 0); if (got !== {16'd360, 16'd640}) bad("TXT_VIEW_SIZE after a reset");
        access(1, 17'h04, 32'h100 + (scale << 4) + mode);
        // the fonts and the palette can be read, and written in 32 bits only
        access(0, 17'h10000 + 4 * 1033, 0); if (got !== {dut.f3.ram[1033], dut.f2.ram[1033], dut.f1.ram[1033], dut.f0.ram[1033]}) bad("a font read");
        access(1, 17'h17000 + 16 * 77 + 4, 32'h1234_5678); access(1, 17'h1F000 + 16 * 77 + 4, 32'h9ABC_DEF0); access(0, 17'h17000 + 16 * 77 + 4, 0); if (got !== 32'h1234_5678) bad("a font written");
        if (dut.f1.ram[7 * 1024 + 77 * 4 + 1] !== 8'h56) bad("where a font is written");
        access(0, 17'h1F000 + 16 * 77 + 4, 0); if (got !== 0) bad("behind the fonts");
        access(1, 17'h400 + 4 * 200, 32'hFFAB_CDEF); colour[200] = 32'hFFAB_CDEF; access(0, 17'h400 + 4 * 200, 0); if (got !== 32'hFFAB_CDEF) bad("a colour");
        io_size = 3; access(1, 17'h400 + 4 * 200, 0); access(0, 17'h400 + 4 * 200, 0); if (got !== 0) bad("64 bits"); io_size = 2;
        access(0, 17'h400 + 4 * 200, 0); if (got !== 32'hFFAB_CDEF) bad("a store of 64 bits");
        access(0, 17'h300, 0); if (got !== 0) bad("a place with nothing");
        access(0, 17'h100, 0); if (got !== 0) bad("COP_CTRL after a reset");
        cop = !plain & (seed % 4 != 0) & !$test$plusargs("nocopper"); access(1, 17'h100, cop); access(0, 17'h100, 0); if (got !== cop) bad("COP_CTRL");
        wait (ready);
        choose;
        dut.clocks.still = 0;
        access(1, 17'h20, H / 2); access(1, 17'h24, 32'hB); access(1, 17'h28, 32'hF);
        n_frame = 0;
        while (n_frame < frames) begin
            wait (irq_line | irq_frame);
            if (irq_frame) begin
                access(0, 17'h08, 0); if (got[2:0] !== 3'b001 && !(got[2:0] === 3'b101 && n_frame == 0)) bad("STATUS in the frame interrupt");
                access(1, 17'h28, 2); repeat (4) @(posedge clk); #1 if (irq_frame) bad("the frame interrupt stays");
                check_sprites(n_frame != 0);
                if (n_frame == 0) begin                             // from now on every pixel; where BLINK begins is open
                    wait (dut.text.vlines == 3); #100 hid_ref = dut.text.hidden; hid_n = dut.text.blink; checking = 1;
                end
                n_frame = n_frame + 1;
            end else begin
                access(0, 17'h28, 0); if (got[3]) begin n_cirq = n_cirq + 1; access(1, 17'h28, 8); end
                if (got[0]) begin
                n_line = n_line + 1;
                access(0, 17'h0C, 0); if (got !== H / 2 && checking) bad("LINE");
                access(1, 17'h28, 1); repeat (4) @(posedge clk); #1 if (irq_line & !dut.irq_status[3]) bad("the line interrupt stays");
                if (n_frame != 0) choose;                         // new ones in the middle of the frame
                end
            end
        end
        wait (watched == frames); #100;
        finish;
    end
    always @(Y) if (checking & Y == limit) finish;
    task finish; begin
        if (n_line < watched - 1) bad("the line interrupts");
        access(0, 17'h10, 0); if (got < watched | got > watched + 2) bad("FRAME");
        access(0, 17'h08, 0); if (got[2] & !tight) bad("LATE");
`ifdef SMALL
        // the interrupt of every visible line; then a DDR3 that is too slow, and LATE until it is read
        if ($test$plusargs("late")) begin
        checking = 0; access(1, 17'h20, 4000); access(1, 17'h24, 5);
        @(posedge irq_frame_now); access(1, 17'h28, 15); n_line = 0; i = watched_all;
        while (watched_all == i) begin
            wait (irq_line | watched_all != i);
            if (irq_line) begin n_line = n_line + 1; access(1, 17'h28, 1); repeat (4) @(posedge clk); end
        end
        if (n_line != H) begin bad("the interrupt of every line"); $display("%0d", n_line); end
        plain = 1; region = 1; choose; access(1, 17'h24, 0); access(1, 17'h58, W + (H << 16));
        // plain text over all: no line of the graphics is fetched, but perhaps one, if the text's first row shows only one line: the next is not here yet
        @(posedge irq_frame_now); #20_000 i = g_orders; @(posedge irq_frame_now); if (g_orders > i + 1) bad("graphics are fetched that nobody sees");
        mem.mc.slow = 200_000; @(posedge irq_frame_now);
        access(0, 17'h08, 0); if (got[2] !== 1) bad("LATE is not set");
        access(0, 17'h08, 0); if (got[2] !== 0) bad("LATE is not cleared");
        access(0, 17'hC4, 0); if (got !== 1) bad("OVERFLOW is not set");
        // the patterns of a line take several lines to come: the next ones must wait for that, or nothing fits together any more afterwards
        #300_000 plain = 0; choose_sprites; nr[28] = 1; access(1, 17'hC0, 1);        // (not the same number on every line)
        @(posedge irq_frame_now); mem.mc.slow = 40; @(posedge irq_frame_now);
        mem.mc.slow = 0;
        plain = 0; region = 0;
        // and it goes on as before
        repeat (3) @(posedge irq_frame_now); access(0, 17'h08, 0); #300_000 choose; @(posedge irq_frame_now); #100 checking = 1; watched = 0; @(posedge irq_frame_now);
        access(0, 17'h08, 0); if (got[2] & !tight) bad("LATE stays");
        end
`endif
        // the copper: a list that is too long for the frame ends with it; switched off, it stops at once
        if (cop & $test$plusargs("late")) begin
            checking = 0; ending = 1; wait (dut.y == 10); n_start = 512 - l_start; cn = n_start;
            emit(2, 0, 0); emit(1, H - 1, 0); for (i = 0; i < 502; i = i + 1) emit(0, 14'h300, 0); emit(2, 0, 0); emit(3, 0, 0);
            for (i = n_start; i < cn; i = i + 1) begin access(1, 17'h2000 + 8 * i, cl[i][31:0]); access(1, 17'h2004 + 8 * i, cl[i][63:32]); end
            // MOVEs for 20 us after the last line and then an IRQ, but the blank begins 19 us after it
            access(1, 17'h104, n_start); @(posedge irq_frame_now); irqs = 0; @(posedge irq_frame_now);
            i = irqs; access(1, 17'h24, 8); access(0, 17'h28, 0); if (!got[3] | !irq_line) bad("the copper's interrupt does not come");
            access(1, 17'h28, 8); repeat (4) @(posedge clk); #1 if (irq_line) bad("the copper's interrupt stays");
            access(1, 17'h100, 0); @(posedge irq_frame_now);
            wait (dut.y == 1); if (irqs != i) bad("the copper runs, though it is off");
            // on, and off again while it waits
            access(1, 17'h100, 1); @(posedge irq_frame_now); wait (dut.y == 1); if (irqs != i + 1) bad("the copper does not begin again");
            cn = n_start + 2; emit(2, 0, 0); access(1, 17'h2000 + 8 * (cn - 1), 0); access(1, 17'h2004 + 8 * (cn - 1), 32'h8000_0000);
            access(1, 17'h100, 0); @(posedge irq_frame_now); #60_000 if (irqs != i + 1) bad("the copper goes on, though it is off");
        end
        $display("video, mode %0d, scale %0d, seed %0d: %0d frames, %0d pixels, %0d lines with OVERFLOW (%0d not looked at), %0d frames with collisions, %0d interrupts, copper: %0d MOVEs, %0d IRQs; %0d wrong",
            mode, scale + 1, name_seed, watched, checked, n_over, n_skip, n_met, n_coll, c_moves, n_cirq, wrong + mem.mc.wrong);
        $finish;
    end endtask
    initial begin #300_000_000 $display("video: HANGS, 1 or more wrong"); $finish; end
endmodule
