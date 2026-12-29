// blitter_tb.v: the blitter with the DDR3 behind it, against a second description that draws pixel by pixel into an array of bytes.
//   Commands at random in batches: every operation, format, overlap, clipping, strides also upwards, sizes, waiting for the picture; now and then
//   surfaces that leave the region, ABORT, a reset. After each batch the whole region is compared. Meanwhile the processor and the video
//   unit use the DDR3, too, and look at what they get.   +seed= +batches= +slow= (the DDR3); +speed: only how fast it is
`timescale 1ns/1ps
module blitter_tb;
    localparam SIZE = 131072;                       // the write-through region, and the array
    localparam [31:0] BASE = 32'h3C02_0000;
    localparam [3:0] FILL = 0, COPY = 1, COPYKEY = 2, BLEND = 3, FILLBLEND = 4, ROP = 5, EXPAND = 6, LINE = 7, FRAME = 8, STRETCH = 9;
    reg          clk = 0, reset = 1;
    always #10 clk = !clk;
    reg          io_sel = 0, io_we = 0;
    reg  [1:0]   io_size = 2;
    reg  [11:0]  io_addr = 0;
    reg  [31:0]  io_wdata = 0;
    wire [31:0]  io_rdata;
    wire         io_ready, io_full, irq, mem_busy, ready;
    reg          old = 0, blank = 0;
    reg  [11:0]  line = 0;
    wire         v_clk, v_take, v_valid, b_sel, b_we, b_take, b_valid;
    reg          v_sel = 0;
    reg  [29:5]  v_addr = 0;
    wire [255:0] v_data, b_wdata, rdata;
    wire [29:5]  b_addr;
    wire [31:0]  b_bytes;
    reg          sel = 0, we = 0;
    reg  [29:5]  addr = 0;
    reg  [255:0] wdata = 0;
    reg  [31:0]  bytes = 0;
    wire         take, rvalid, error;
    blitter dut (.clk(clk), .reset(reset), .io_sel(io_sel), .io_we(io_we), .io_size(io_size), .io_addr(io_addr), .io_wdata(io_wdata),
        .io_rdata(io_rdata), .io_ready(io_ready), .io_full(io_full), .irq(irq), .wt_base(BASE[29:12]), .wt_mask(18'h3FFE0), .wt_on(1'b1), .old(old), .mem_busy(mem_busy),
        .line(line), .blank(blank), .d_clk(v_clk), .b_sel(b_sel), .b_we(b_we), .b_addr(b_addr), .b_wdata(b_wdata), .b_bytes(b_bytes),
        .b_take(b_take), .b_valid(b_valid), .b_data(v_data));
    ddr3 mem (.clk(clk), .reset(reset), .sel(sel), .we(we), .addr(addr), .wdata(wdata), .bytes(bytes), .take(take), .rvalid(rvalid),
        .rdata(rdata), .ready(ready), .error(error), .busy(mem_busy), .v_clk(v_clk), .v_sel(v_sel), .v_addr(v_addr), .v_take(v_take), .v_valid(v_valid), .v_data(v_data),
        .b_sel(b_sel), .b_we(b_we), .b_addr(b_addr), .b_wdata(b_wdata), .b_bytes(b_bytes), .b_take(b_take), .b_valid(b_valid));
    initial mem.mc.varied = 1;

    reg          early = 0;                         // a store of the processor from before the command is on its way
    integer      i_wait, seed0;
    integer      list = -1;                         // the batch whose commands are listed
    integer      only = -1;                         // one operation, a command a batch
    integer      seed = 1, wrong = 0, batches = 30, batch, i, j, n_cmd = 0, n_px = 0, fulls = 0, errors = 0, aborts = 0, probes = 0, resets = 0, waits = 0, overlaps = 0, slow = 0;
    integer      count [0:9];
    reg  [7:0]   img [0:SIZE-1], img0 [0:SIZE-1], may [0:SIZE-1];       // as it must be; before the batch; may: any of what was drawn
    reg          loose;                                                 // the batch broke off: a byte may be old or new
    // $random is one long circle: two seeds would come upon the same numbers. Of two places on it the distance stays another one for each seed
    integer      seed_b = 1;
    function [31:0] dice(input integer none); dice = $random(seed) ^ {$random(seed_b)} * 32'd5; endfunction
    function integer rnd(input integer n); rnd = dice(0) % n; endfunction
    task bad(input [8*40-1:0] what); begin wrong = wrong + 1; if (wrong < 20) $display("%0t %0s   WRONG", $time, what); $fflush; end endtask

    // ================================================================ the blitter's orders: never outside the region
    always @(posedge v_clk) if (b_take === 1'b1) begin
        if (b_addr[29:17] != BASE[29:17]) bad("an order outside the region");
    end
    // BUSY ends when nothing is on its way any more: no order, no line
    always @(posedge clk) if (!reset & !dut.busy & (dut.used != 0 | dut.asked != 0 | dut.have | dut.put)) bad("not busy, and something is on its way");
    // ================================================================ the video unit reads
    reg  [24:0]  asked [0:63];
    integer      vput = 0, vget = 0, left = 0, vseed = 5, vl;
    reg          quiet = 0;
    reg  [255:0] vw;
    always @(posedge v_clk) begin
        if (v_take === 1'b1) begin asked[vput % 64] = v_addr; vput = vput + 1; left = left - 1; end
        if (v_valid === 1'b1) begin
            for (vl = 0; vl < 8; vl = vl + 1) vw[32*vl +: 32] = mem.mc.cellat({asked[vget % 64], 5'd0} + 4 * vl);
            if (vput == vget) bad("a line nobody asked for"); else if (v_data !== vw) bad("another line for the video unit");
            vget = vget + 1;
        end
        #1 if (left == 0) begin
            v_sel = 0;
            if (ready & !quiet & (($random(vseed) & 255) == 0)) begin left = 1 + $unsigned($random(vseed)) % 60; v_sel = 1; v_addr = 25'h40_0000 + ($random(vseed) & 25'hFFFF); end
        end else if (v_take === 1'b1) v_addr = v_addr + 1;
    end
    // ================================================================ the picture's lines, much faster than real ones
    integer      tick = 0, period = 40;
    always @(posedge clk) begin
        #1 blank = 0; tick = tick + 1;
        if (tick % period == 0) begin line = (line == 29) ? 0 : line + 1; blank = (line == 20); end
    end
    reg          seen = 0;                          // a blank since the command stood at the head
    always @(posedge clk) begin
        if (dut.start) begin
            if (dut.c_cmd[14:13] == 1 && !seen) bad("not at the blank");
            if (dut.c_cmd[14:13] == 2 && line != dut.c_line) bad("not at the line");
            if (dut.c_cmd[14:13] != 0) waits = waits + 1;
            if (old | mem_busy & early) bad("before the processor's stores");
        end
        if (dut.take) seen = 0; else if (blank) seen = 1;
    end
    // ================================================================ the processor's port: reads and writes elsewhere, and a store just before a command
    integer      pseed = 7, pn = 0;
    reg          store = 0;                         // wanted: s_line, s_data
    reg  [24:0]  s_line;
    reg  [255:0] s_data, mine [0:15];
    reg  [15:0]  known = 0;
    initial begin
        wait (ready); repeat (10) @(posedge clk);
        forever begin
            @(posedge clk); #1;
            if (store) begin
                repeat ($unsigned($random(pseed)) % 6) begin @(posedge clk); #1; end
                sel = 1; we = 1; addr = s_line; wdata = s_data; bytes = 32'hFFFF_FFFF;
                #1; while (!take) begin @(posedge clk); #2; end
                early = 1; @(posedge clk); #1 sel = 0; old = 0; store = 0;
                while (mem_busy) begin @(posedge clk); #1; end
                early = 0;
            end else if (!reset & !quiet & (($random(pseed) & 15) == 0)) begin
                pn = $unsigned($random(pseed)) % 16; we = $random(pseed); if (!known[pn]) we = 1;
                addr = 25'h1000 + pn; bytes = 32'hFFFF_FFFF; wdata = {8{$random(pseed)}} ^ {4{$random(pseed), 32'd0}}; sel = 1;
                #1; while (!take & !reset) begin @(posedge clk); #2; end
                if (reset) sel = 0; else begin
                    @(posedge clk); #1 sel = 0;
                    if (we) begin mine[pn] = wdata; known[pn] = 1; end
                    else begin
                        i_wait = 0;
                        while (!rvalid & !reset & (i_wait < 5000)) begin @(posedge clk); #1 i_wait = i_wait + 1; end
                        if (i_wait == 5000) bad("no line for the processor"); else if (!reset & (rdata !== mine[pn])) bad("another line for the processor");
                    end
                end
            end
        end
    end

    // ================================================================ an access to the blitter
    reg  [31:0]  got;
    reg          was_full;
    task access(input w, input [11:0] a, input [31:0] d);
        begin
            @(posedge clk); #1 io_sel = 1; io_we = w; io_addr = a; io_wdata = d;
            @(posedge clk); #1; while (!io_ready) begin @(posedge clk); #1; end
            got = io_rdata; was_full = io_full;
            @(posedge clk); #1 io_sel = 0;
        end
    endtask

    // ================================================================ a command, chosen until it fits
    reg  [3:0]   op, rop;
    reg  [1:0]   fmt, sync;
    reg          clip, see, keyed, irq_, out_, same;
    integer      dbase, dstride, sbase, sstride, dx, dy, sx, sy, w, h, sw, sh, x2, y2, thick, cx0, cy0, cx1, cy1, alpha, sline;
    reg  [31:0]  colour, colour2, key;
    integer      bpp, sbpp, x, y, px, py, a, lowest, highest, slowest, shighest, drawn, tries, lx, ly, ldx, ldy, err, e2, k, more;
    function visible(input integer X, input integer Y); visible = !clip || (X >= cx0 && X <= cx1 && Y >= cy0 && Y <= cy1); endfunction
    task touch(input integer X, input integer Y);           // the destination's pixel
        begin
            a = dbase + Y * dstride + X * bpp; drawn = drawn + 1;
            if (a < lowest) lowest = a; if (a + bpp - 1 > highest) highest = a + bpp - 1;
        end
    endtask
    task touch_s(input integer at, input integer n); begin if (at < slowest) slowest = at; if (at + n - 1 > shighest) shighest = at + n - 1; end endtask
    task choose;
        begin
            tries = 0; more = 1;
            while (more) begin
                tries = tries + 1;
                op = rnd(12); if (op > 9) op = rnd(3); if (only >= 0) op = only; fmt = rnd(3); rop = dice(0);
                clip = dice(0); see = dice(0); keyed = dice(0); irq_ = (rnd(8) == 0);
                sync = (rnd(12) == 0) ? 1 + rnd(2) : 0; sline = rnd(30);
                if ((op == BLEND || op == FILLBLEND) && fmt == 0) fmt = 1 + rnd(2);
                bpp = 1 << fmt; sbpp = (op == BLEND) ? 4 : bpp;
                dstride = bpp * (rnd(3) ? 40 + rnd(100) : 8 * (1 + rnd(20))); sstride = (op == EXPAND) ? 1 + rnd(20) : sbpp * (rnd(3) ? 40 + rnd(100) : 8 * (1 + rnd(20)));
                dbase = (rnd(SIZE / 2) / bpp) * bpp; sbase = SIZE / 2 + rnd(SIZE / 2); if (op != EXPAND) sbase = (sbase / sbpp) * sbpp;
                dx = rnd(80) - 20; dy = rnd(60) - 20; sx = rnd(60) - 10; sy = rnd(60) - 10;
                w = 1 + (rnd(4) ? rnd(40) : rnd(200)); h = 1 + (rnd(4) ? rnd(16) : rnd(60)); if (rnd(12) == 0) begin w = 1 + rnd(4095); h = 1 + rnd(3); end
                sw = 1 + rnd(60); sh = 1 + rnd(40); if (rnd(4) == 0) begin sw = w; sh = h; end
                x2 = dx + rnd(120) - 60; y2 = dy + rnd(80) - 40; if (rnd(6) == 0) x2 = dx; if (rnd(6) == 0) y2 = dy;
                if (rnd(10) == 0) begin x2 = rnd(4000) - 2000; y2 = rnd(4000) - 2000; end
                thick = 1 + rnd(12);
                if ((op == COPY || op == COPYKEY || op == BLEND || op == FILLBLEND || op == ROP) && dstride < bpp * w) dstride = bpp * (w + rnd(40));     // (rows over each other: not defined)
                if (rnd(4) == 0) dstride = -dstride; if (rnd(4) == 0) sstride = -sstride;
                same = 0;
                if ((op == COPY || op == COPYKEY || op == ROP || (op == BLEND && fmt == 2)) && rnd(2)) begin   // one surface, near each other
                    same = 1; dstride = bpp * (w + rnd(40)); sstride = dstride; dbase = (rnd(SIZE) / bpp) * bpp; sbase = dbase;
                    sx = dx + (rnd(3) ? rnd(9) - 4 : rnd(60) - 30); sy = dy + (rnd(3) ? rnd(5) - 2 : rnd(20) - 10); if (rnd(3) == 0) sy = dy;
                end
                cx0 = rnd(100) - 20; cy0 = rnd(80) - 20; cx1 = cx0 + rnd(80) - 2; cy1 = cy0 + rnd(60) - 2;
                colour = dice(0); colour2 = dice(0); alpha = rnd(3) ? 255 : rnd(256);
                if (rnd(4) == 0) colour[31:24] = rnd(2) ? 0 : 255;
                // ---- what it touches
                lowest = 1 << 30; highest = -lowest; slowest = lowest; shighest = highest; drawn = 0;
                if (op == LINE) walk_line(0);
                else for (y = 0; y < h; y = y + 1) if (!clip || (dy + y >= cy0 && dy + y <= cy1)) for (x = 0; x < w; x = x + 1) if (visible(dx + x, dy + y)) begin
                    if (op != FRAME || x < thick || y < thick || x >= w - thick || y >= h - thick) touch(dx + x, dy + y);
                    if (op == EXPAND) touch_s(sbase + (sy + y) * sstride + ((sx + x) >>> 3), 1);
                    else if (op == STRETCH) touch_s(sbase + (sy + ((2 * y + 1) * sh) / (2 * h)) * sstride + (sx + ((2 * x + 1) * sw) / (2 * w)) * bpp, bpp);
                    else if (op == COPY || op == COPYKEY || op == BLEND || op == ROP) touch_s(sbase + (sy + y) * sstride + (sx + x) * sbpp, sbpp);
                end
                out_ = (drawn != 0) && (lowest < 0 || highest >= SIZE || (slowest <= shighest && (slowest < 0 || shighest >= SIZE)));
                more = !(out_ ? (rnd(60) == 0) : (drawn == 0) ? (rnd(20) == 0) : (same || slowest > shighest || highest < slowest || shighest < lowest));
            end
            if (rnd(2)) begin key = 0; end else key = dice(0);
            if ((op == COPYKEY || op == STRETCH) && drawn != 0 && !out_ && rnd(4)) begin       // a colour that is there
                a = (slowest / bpp) * bpp; if (a >= 0 && a + 4 <= SIZE) key = {img[a+3], img[a+2], img[a+1], img[a]};
            end
        end
    endtask

    // ================================================================ the second description
    reg  [7:0]   snap [0:SIZE-1];                   // the source as it was before the command
    reg  [31:0]  s, d, o;
    integer      al, bl;
    function [31:0] pixel(input integer at, input integer n);           // of the snapshot
        integer q; begin pixel = 0; for (q = 0; q < n; q = q + 1) if (at + q >= 0 && at + q < SIZE) pixel[8*q +: 8] = snap[at + q]; end
    endfunction
    task set(input integer X, input integer Y, input [31:0] v);
        integer q, t;
        begin
            t = dbase + Y * dstride + X * bpp; n_px = n_px + 1;
            for (q = 0; q < bpp; q = q + 1) if (t + q >= 0 && t + q < SIZE) begin img[t + q] = v[8*q +: 8]; if (loose) may[t + q] = 1; end
        end
    endtask
    function [31:0] wide(input [31:0] v);           // RGB565 to 8 bits each
        begin wide = {8'd255, v[15:11], v[15:13], v[10:5], v[10:9], v[4:0], v[4:2]}; end
    endfunction
    function [31:0] over(input [31:0] u, input [31:0] v);               // u over v
        integer c, q, x_, y_;
        begin
            c = (u[31:24] * (alpha + alpha / 128)) / 256; q = c + c / 128;
            for (x_ = 0; x_ < 3; x_ = x_ + 1) begin y_ = (q * u[8*x_ +: 8] + (256 - q) * v[8*x_ +: 8]) / 256; over[8*x_ +: 8] = y_; end
            q = 255 - c; q = q + q / 128;
            y_ = c + (v[31:24] * q + 128) / 256; over[31:24] = y_;
        end
    endfunction
    task walk_line(input draw);
        begin
            lx = dx; ly = dy; ldx = (x2 > dx) ? x2 - dx : dx - x2; ldy = (y2 > dy) ? y2 - dy : dy - y2; err = ldx - ldy; k = 1;
            while (k) begin
                if (visible(lx, ly)) if (draw) set(lx, ly, colour); else touch(lx, ly);
                if (lx == x2 && ly == y2) k = 0;
                else begin
                    e2 = 2 * err;
                    if (e2 > -ldy) begin err = err - ldy; lx = lx + (x2 > dx ? 1 : -1); end
                    if (e2 < ldx)  begin err = err + ldx; ly = ly + (y2 > dy ? 1 : -1); end
                end
            end
        end
    endtask
    task draw;
        begin
            if (slowest <= shighest) for (a = (slowest < 0) ? 0 : slowest; a <= shighest && a < SIZE; a = a + 1) snap[a] = img[a];
            if (op == LINE) walk_line(1);
            else for (y = 0; y < h; y = y + 1) for (x = 0; x < w; x = x + 1) if (visible(dx + x, dy + y)) begin
                if (loose) for (k = 0; k < bpp; k = k + 1) begin          // broken off: the source may be older, and other pixels transparent
                    a = dbase + (dy + y) * dstride + (dx + x) * bpp + k; if (a >= 0 && a < SIZE) may[a] = 1;
                end
                s = pixel(sbase + (sy + y) * sstride + (sx + x) * sbpp, sbpp);
                if (op == BLEND || op == FILLBLEND || op == ROP) begin
                    d = 0; a = dbase + (dy + y) * dstride + (dx + x) * bpp;
                    for (k = 0; k < bpp; k = k + 1) if (a + k >= 0 && a + k < SIZE) d[8*k +: 8] = img[a + k];
                end
                case (op)
                    FILL:      set(dx + x, dy + y, colour);
                    COPY:      set(dx + x, dy + y, s);
                    COPYKEY:   if (s != (fmt == 0 ? key & 255 : fmt == 1 ? key & 65535 : key)) set(dx + x, dy + y, s);
                    BLEND, FILLBLEND: begin
                                   o = over(op == BLEND ? s : colour, fmt == 1 ? wide(d) : d);
                                   set(dx + x, dy + y, fmt == 1 ? {16'd0, o[23:19], o[15:10], o[7:3]} : o);
                               end
                    ROP:       begin for (k = 0; k < 32; k = k + 1) o[k] = rop[{s[k], d[k]}]; set(dx + x, dy + y, o); end
                    EXPAND:    begin
                                   o = pixel(sbase + (sy + y) * sstride + ((sx + x) >>> 3), 1);
                                   if (o[7 - ((sx + x) & 7)]) set(dx + x, dy + y, colour); else if (!see) set(dx + x, dy + y, colour2);
                               end
                    FRAME:     if (x < thick || y < thick || x >= w - thick || y >= h - thick) set(dx + x, dy + y, colour);
                    default:   begin
                                   s = pixel(sbase + (sy + ((2 * y + 1) * sh) / (2 * h)) * sstride + (sx + ((2 * x + 1) * sw) / (2 * w)) * bpp, bpp);
                                   if (!keyed || s != (fmt == 0 ? key & 255 : fmt == 1 ? key & 65535 : key)) set(dx + x, dy + y, s);
                               end
                endcase
            end
        end
    endtask
    // after an ABORT the pixels of the batch may be old or new. So that a line of the command that broke off cannot pass for right, another one
    // comes at once: a COPY whose source nobody has touched, and whose pixels must all be right
    reg          probe;
    task choose_probe;
        begin
            probe = 0; tries = 0;
            while (!probe && tries < 200) begin
                tries = tries + 1; probe = 1;
                op = COPY; fmt = 2; rop = 0; clip = 0; see = 0; keyed = 0; irq_ = 0; sync = 0; same = 0; bpp = 4; sbpp = 4; alpha = 255;
                w = 1 + rnd(40); h = 1 + rnd(6); dstride = 4 * (w + rnd(30)); sstride = 4 * (w + rnd(30)); dx = 0; dy = 0; sx = 0; sy = 0;
                dbase = 4 * rnd((SIZE - h * dstride) / 4); sbase = 4 * rnd((SIZE - h * sstride) / 4);
                slowest = sbase; shighest = sbase + h * sstride - 1; lowest = dbase; highest = dbase + h * dstride - 1;
                if (slowest <= highest && lowest <= shighest) probe = 0;
                for (a = slowest; a <= shighest; a = a + 1) if (may[a]) probe = 0;
            end
        end
    endtask
    task send;                                      // the registers and CMD; every one, or CMD again as after exception 14
        begin
            access(1, 12'h20, BASE + dbase); access(1, 12'h24, dstride); access(1, 12'h28, {dy[15:0], dx[15:0]}); access(1, 12'h2C, {4'd0, h[11:0], 4'd0, w[11:0]});
            access(1, 12'h30, BASE + sbase); access(1, 12'h34, sstride); access(1, 12'h38, {sy[15:0], sx[15:0]}); access(1, 12'h3C, {4'd0, sh[11:0], 4'd0, sw[11:0]});
            access(1, 12'h40, colour); access(1, 12'h44, colour2); access(1, 12'h48, key); access(1, 12'h4C, alpha); access(1, 12'h50, {y2[15:0], x2[15:0]});
            access(1, 12'h54, thick); access(1, 12'h60, {cy0[15:0], cx0[15:0]}); access(1, 12'h64, {cy1[15:0], cx1[15:0]}); access(1, 12'h68, sline);
        end
    endtask
    task command;
        begin
            was_full = 1; j = 0;
            while (was_full) begin
                access(1, 12'h70, {16'd0, irq_, sync, keyed, see, clip, rop, fmt, op});
                if (was_full) fulls = fulls + 1;
                j = j + 1; if (j > 200000) begin bad("the queue stays full"); finish; end
            end
        end
    endtask
    task idle;
        begin
            got = 1; j = 0;
            while (got[0]) begin access(0, 12'h04, 0); j = j + 1; if (j > 300000) begin bad("BUSY for ever"); finish; end end
            if (got[12:8] != 16) bad("FREE");
        end
    endtask
    task compare;
        begin
            for (i = 0; i < SIZE / 32; i = i + 1) begin
                mem.mc.find(BASE[29:5] + i);
                for (j = 0; j < 32; j = j + 1) begin
                    if (mem.mc.line[8*j +: 8] !== img[32*i + j]) begin
                        if (!may[32*i + j]) begin
                            if (wrong < 20) $display("batch %0d, %h: %h, must be %h; last op %0d fmt %0d clip %0d same %0d w %0d h %0d d %0d,%0d base %0d stride %0d s %0d,%0d base %0d stride %0d", batch, 32*i + j, mem.mc.line[8*j +: 8], img[32*i + j], op, fmt, clip, same, w, h, dx, dy, dbase, dstride, sx, sy, sbase, sstride);
                            bad("a byte");
                        end
                        img[32*i + j] = mem.mc.line[8*j +: 8];
                    end
                    may[32*i + j] = 0;
                end
            end
        end
    endtask
    task finish;
        begin
            $display("blitter: seed %0d, %0d commands (FILL %0d COPY %0d KEY %0d BLEND %0d FBLEND %0d ROP %0d EXPAND %0d LINE %0d FRAME %0d STRETCH %0d), %0d pixels, %0d overlaps, %0d waits, %0d fulls, %0d errors, %0d aborts (%0d with a COPY at once), %0d resets; %0d wrong",
                seed0, n_cmd, count[0], count[1], count[2], count[3], count[4], count[5], count[6], count[7], count[8], count[9], n_px, overlaps, waits, fulls, errors, aborts, probes, resets, wrong + mem.mc.wrong);
            $finish;
        end
    endtask

    integer      many, c, breaks, t0, had_error;
    initial begin
        if ($value$plusargs("seed=%d", seed)) ; if ($value$plusargs("batches=%d", batches)) ; if ($value$plusargs("slow=%d", slow)) ; if ($value$plusargs("only=%d", only)) ; if ($value$plusargs("list=%d", list)) ;
        seed0 = seed; seed_b = seed * 7919 + 12345; vseed = seed + 1000; pseed = seed + 2000; mem.mc.slow = slow; mem.mc.seed = seed + 77;
        for (i = 0; i < 10; i = i + 1) count[i] = 0;
        for (i = 0; i < SIZE; i = i + 4) {img[i+3], img[i+2], img[i+1], img[i]} = mem.mc.cellat(BASE + i);
        for (i = 0; i < SIZE; i = i + 1) may[i] = 0;
        repeat (10) @(posedge clk); #1 reset = 0;
        wait (ready); repeat (4) @(posedge clk);
        access(0, 12'h00, 0); if (got != 1) bad("ID");
        if ($test$plusargs("speed")) speeds;
        else for (batch = 0; batch < batches; batch = batch + 1) begin
            quiet = (rnd(3) == 0); breaks = (rnd(8) == 0) ? 1 + rnd(2) : 0; loose = (breaks != 0); had_error = 0;
            access(1, 12'h08, 32'h12); access(1, 12'h0C, rnd(4));
            if (only >= 0) begin many = 1; breaks = 0; loose = 0; end else many = 1 + (rnd(3) ? rnd(6) : rnd(40));
            // a store of the processor just before the first command
            if (rnd(2)) begin
                s_line = BASE[29:5] + rnd(SIZE / 32); s_data = {8{dice(0)}}; old = 1; store = 1;
                for (i = 0; i < 32; i = i + 1) begin img[(s_line - BASE[29:5]) * 32 + i] = s_data[8*i +: 8]; end
            end
            for (c = 0; c < many; c = c + 1) begin
                choose;
                if (c > 0 && (old | store)) wait (!store);
                n_cmd = n_cmd + 1; count[op] = count[op] + 1; if (same) overlaps = overlaps + 1;
                if (out_) begin loose = 1; had_error = 1; many = c + 1; end         // the last one: the next batch must not see anything of it
                if (batch == list) $display("batch %0d breaks %0d store %h: op %0d fmt %0d clip %0d (%0d,%0d..%0d,%0d) same %0d w %0d h %0d d %0d,%0d base %0d stride %0d s %0d,%0d base %0d stride %0d; to %0d %0d.. %0d", batch, breaks,
                    store ? (s_line - BASE[29:5]) * 32 : 0, op, fmt, clip, cx0, cy0, cx1, cy1, same, w, h, dx, dy, dbase, dstride, sx, sy, sbase, sstride, out_, lowest, highest);
                draw;
                send; command;
            end
            if (breaks) begin
                repeat (rnd(400)) @(posedge clk);
                if (breaks == 1) begin
                    probe = 0; if (rnd(4)) choose_probe;
                    if (probe) begin send; repeat (rnd(200)) @(posedge clk); end                        // only the registers: CMD follows the ABORT
                    wait (!store & !early);
                    access(1, 12'h0C, 32'h8000_0000); aborts = aborts + 1;
                    if (probe) begin
                        command; probes = probes + 1; loose = 0; draw;
                        for (y = 0; y < h; y = y + 1) for (x = 0; x < 4 * w; x = x + 1) may[dbase + y * dstride + x] = 0;
                    end else if (rnd(2)) command;                                                       // the last command once more, at once
                end
                else begin @(posedge clk); #1 reset = 1; repeat (1 + rnd(3)) @(posedge clk); #1 reset = 0; resets = resets + 1; end
            end
            idle;
            if (!breaks) begin
                if (!got[1]) bad("no DONE");
                if (got[4] != had_error) bad("ERROR");
                access(0, 12'h0C, 0); c = got;
                @(posedge clk); #1 if (irq !== ((c & 1) != 0 | ((c & 2) != 0 & had_error))) bad("the interrupt");
                if (had_error) errors = errors + 1;
            end
            repeat (60) @(posedge clk);
            wait (!store & !early);
            compare;
        end
        finish;
    end

    // ================================================================ how fast, with the DDR3 for itself: 256 x 100 pixels of 32 bits
    task measure(input [3:0] o_, input [1:0] f_, input [8*24-1:0] name);
        begin
            access(1, 12'h08, 32'h12);
            op = o_; fmt = f_; clip = 0; see = 0; keyed = 0; sync = 0; irq_ = 0; rop = 6; bpp = 1 << f_; sbpp = (op == BLEND) ? 4 : bpp;
            dbase = 0; dstride = 320 * bpp; sbase = 65536 + 4; sstride = (op == EXPAND) ? 40 : 160 * sbpp; dx = 3; dy = 0; sx = 0; sy = 0; w = 100; h = 50; sw = 50; sh = 25; x2 = 102; y2 = 49;
            thick = 1; alpha = 128; colour = 32'h80FF_4020; colour2 = 0; key = 32'h1234_5678; cx0 = 0; cy0 = 0; cx1 = 0; cy1 = 0; sline = 0;
            send; command; t0 = $time; got = 1; while (!dut.done) @(posedge clk);
            j = ($time - t0) / 20; i = (op == LINE) ? 100 : 5000;
            $display("%0s: %0d pixels in %0d ticks, %0d.%0d pixels a tick, %0d MB/s", name, i, j, i / j, (i * 10 / j) % 10, i * bpp * 50 / j);
        end
    endtask
    task speeds;
        begin
            quiet = 1; repeat (300) @(posedge clk);
            measure(FILL, 2, "FILL 32"); measure(FILL, 0, "FILL 8"); measure(COPY, 2, "COPY 32"); measure(COPYKEY, 1, "COPY-KEY 16"); measure(ROP, 2, "ROP 32");
            measure(BLEND, 2, "BLEND 32"); measure(BLEND, 1, "BLEND 16"); measure(FILLBLEND, 2, "FILL-BLEND 32"); measure(EXPAND, 2, "EXPAND 32");
            measure(STRETCH, 2, "STRETCH 32"); measure(LINE, 2, "LINE 32");
        end
    endtask
endmodule
