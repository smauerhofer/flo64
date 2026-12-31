// jpeg_tb.v: the whole picture decoder against jpegmodel.c, as a program sees it: a file goes in through the registers when the interrupt asks
//   for bytes, and the memory must hold the model's pixels, and nothing else may be changed.
//   +jpg=FILE +raw=FILE +info=FILE +fmt=1|2 +shrink=0..3 (as given to the model, with fill) +seed=N; +fast: no pauses, to measure
`timescale 1ns / 1ps
`ifndef BITS
`define BITS 16
`endif
module jpeg_tb;
    reg clk = 0; always #10 clk = !clk;
    reg d_clk = 0; always #4.9 d_clk = !d_clk;
    reg reset = 1, io_sel = 0, io_we = 0; reg [1:0] io_size = 0; reg [12:0] io_addr = 0; reg [63:0] io_wdata = 0;
    wire [31:0] io_rdata; wire io_ready, io_full, irq, b_sel; wire [29:5] b_addr; wire [255:0] b_wdata; wire [31:0] b_bytes;
    reg allow = 0; wire b_take = b_sel & allow;
    jpeg dut (.clk(clk), .reset(reset), .io_sel(io_sel), .io_we(io_we), .io_size(io_size), .io_addr(io_addr), .io_wdata(io_wdata), .io_rdata(io_rdata),
        .io_ready(io_ready), .io_full(io_full), .irq(irq), .d_clk(d_clk), .b_sel(b_sel), .b_addr(b_addr), .b_wdata(b_wdata), .b_bytes(b_bytes), .b_take(b_take));
    localparam CTRL = 13'h00, STATUS = 13'h04, ROOM = 13'h08, SIZE = 13'h0C, KIND = 13'h10, ERROR = 13'h14, BAD = 13'h18, COUNT = 13'h1C, BASE = 13'h20, STRIDE = 13'h24, FORM = 13'h28, GO = 13'h2C;
    localparam W = `BITS;                                       // the part of the memory that is looked at: 2 ^ W bytes from HIGH on
    localparam [29:0] HIGH = 30'h3C40_0000;
    reg [7:0] mem [0:(1<<W)-1], want [0:(1<<W)-1];
    integer wrong = 0, seed = 1, s2 = 77, fast, slow, r, i, j, k, x, y, at, size, sz, left_, had, fulls = 0, orders = 0, waiting = 0, stuck = 0, pictures = 0, refused = 0, skipped = 0, damaged = 0, pixels = 0, pass;
    integer jpg, raw, info, fmt, shrink, more, t0, busy = 0, step;
    reg [7:0] file [0:1048575]; reg [1023:0] name, info_name, raw_name; reg [31:0] got, st, ctrl; reg full; reg [63:0] d;
    task check(input [31:0] is, input [31:0] w, input [8*24-1:0] what);
        if (is !== w) begin wrong = wrong + 1; $display("WRONG: %0s: %h, not %h (picture %0d, %0t)", what, is, w, pictures, $time); if (wrong > 8) begin $display("jpeg: stopped, %0d wrong", wrong); $finish; end end
    endtask

    // ================================================================ the memory
    always @(posedge d_clk) begin
        if (b_take) begin
            orders = orders + 1;
            if (b_addr[29:W] == HIGH[29:W]) for (k = 0; k < 32; k = k + 1) if (b_bytes[k]) mem[{b_addr[W-1:5], k[4:0]}] = b_wdata[8*k +: 8];
            if (b_bytes == 0) check(1, 0, "an order of no bytes");
        end
        allow <= #1 stuck ? 1'b0 : fast ? 1'b1 : slow ? $random(s2) % 40 == 0 : $random(s2) % 3 != 0;
    end
    reg last_sel = 0; reg [312:0] last_o;
    always @(posedge d_clk) begin if (last_sel & (!b_sel | last_o !== {b_addr, b_wdata, b_bytes})) check(1, 0, "an order that waits"); last_sel = b_sel & !b_take; last_o = {b_addr, b_wdata, b_bytes}; end

    // ================================================================ the program
    task access(input we, input [1:0] z, input [12:0] a, input [63:0] v);
        integer t;
        begin
            @(posedge clk); #1 {io_sel, io_we, io_size, io_addr, io_wdata} = {1'b1, we, z, a, v}; t = 0;
            @(posedge clk); #1; while (!io_ready && t < 30) begin @(posedge clk); #1; t = t + 1; end
            if (t > 11) check(t, 11, "an access's ticks");
            got = io_rdata; full = io_full;
            @(posedge clk); #1 io_sel = 0; io_addr = $random(seed); io_wdata = {$random(seed), $random(seed)}; io_we = $random(seed);
        end
    endtask
    task load(input [12:0] a); access(0, 2, a, 0); endtask
    task store(input [12:0] a, input [31:0] v); begin access(1, 2, a, {32'hDEAD_BEEF, v}); if (a == CTRL) ctrl = v; end endtask
    task feed(input integer most);          // stores of all sizes, as long as there is room
        begin
            left_ = most;
            while (left_ > 0 && at < size) begin
                sz = fast ? 3 : $random(seed) & 3; while ((1 << sz) > size - at || (1 << sz) > left_) sz = sz - 1;
                for (k = 0; k < 8; k = k + 1) d[8*k +: 8] = (k < (1 << sz)) ? file[at + k] : 8'hEE;
                if (most > 4096) begin load(ROOM); had = got; end
                access(1, sz, 13'h1000 | (($random(seed) & 13'hFFF) >> sz << sz), d);
                if (full) begin fulls = fulls + 1; if (most <= 4096 || had >= (1 << sz)) check(had, 0, "refused with room"); left_ = 0; end
                else begin at = at + (1 << sz); left_ = left_ - (1 << sz); end
            end
        end
    endtask
    // ---- the model's next line, over the refused headers
    reg [31:0] line [0:5]; reg seen, seen_go = 0, both = 0; reg [31:0] last_error;    // both: ERR of a damaged picture was taken away, perhaps with that of the header behind it
    task next_line; begin for (i = 0; i < 6; i = i + 1) line[i] = 0; r = $fscanf(info, "%h %h %h %h %h %h", line[0], line[1], line[2], line[3], line[4], line[5]); end endtask
    task over_refused; begin
        seen = 0; while (line[0] == 2) begin seen = 1; last_error = line[1]; refused = refused + 1; next_line; end
        if (seen) begin load(STATUS); if (!both) check(got[3], 1, "ERR of a header"); load(ERROR); check(got[5:4], last_error, "the header's ERROR"); store(STATUS, 8); end
        both = 0;
    end endtask
    // ---- a picture: its place, what must be there
    reg [29:0] base; integer stride, ow, oh, bpp, v;
    task place; begin
        ow = (line[1] + (1 << shrink) - 1) >> shrink; oh = (line[2] + (1 << shrink) - 1) >> shrink; bpp = fmt == 1 ? 2 : 4;
        stride = (ow + ($unsigned($random(seed)) % 9)) * bpp;
        if ($unsigned($random(seed)) % 4 == 0) stride = stride + (1 << (16 + $unsigned($random(seed)) % 8));      // then only its first line is looked at
        base = HIGH + 64 + ($unsigned($random(seed)) % 200) * bpp;
        store(BASE, base | ($random(seed) & (bpp - 1))); store(STRIDE, stride); store(FORM, shrink << 4 | fmt);
        load(BASE); check(got[29:2], base[29:2], "BASE"); load(STRIDE); check(got, stride, "STRIDE"); load(FORM); check(got, shrink << 4 | fmt, "FORM");
        for (i = 0; i < (1 << W); i = i + 1) begin mem[i] = 8'hA5; want[i] = 8'hA5; end
        for (y = 0; y < oh; y = y + 1) for (x = 0; x < ow * bpp; x = x + 1) begin
            v = $fgetc(raw); j = (base - HIGH + y * stride + x) & 32'h3FFF_FFFF; if (j < (1 << W)) want[j] = v;
        end
    end endtask
    task compare; begin
        load(STATUS); check(got[4], 0, "BUSY behind DONE");
        for (i = 0; i < (1 << W); i = i + 1) if (mem[i] !== want[i]) begin
            v = i + HIGH - base; $display("   %0d x %0d, kind %h: line %0d, byte %0d", line[1], line[2], line[3], v / stride, v % stride); check(mem[i], want[i], "memory"); i = i + 97; end
        pixels = pixels + ow * oh;
    end endtask

    always @(posedge clk) if (dut.s_busy) busy = busy + 1;
    initial begin
        if (!$value$plusargs("seed=%d", seed)) seed = 1;
        if (!$value$plusargs("fmt=%d", fmt)) fmt = 2;
        if (!$value$plusargs("shrink=%d", shrink)) shrink = 0;
        s2 = seed + 1000; fast = $test$plusargs("fast"); slow = seed % 4 == 0;
        r = $value$plusargs("jpg=%s", name); r = $value$plusargs("raw=%s", raw_name); r = $value$plusargs("info=%s", info_name);
        jpg = $fopen(name, "rb"); size = $fread(file, jpg);
        repeat (5) @(posedge clk); reset = 0;
        load(ROOM); check(got, 0, "ROOM while off"); access(1, 0, 13'h1000, 8'hFF); check(full, 1, "a byte while off");
        store(GO, 1); check(full, 1, "GO while off");
        for (pass = fast ? 1 : 0; pass < 2; pass = pass + 1) begin          // the first one ends in the middle with CLEAR, or ON = 0
            info = $fopen(info_name, "r"); raw = $fopen(raw_name, "rb"); at = 0; more = 1; pictures = 0; next_line; step = 0;
            store(CTRL, 32'hF1); load(CTRL); check(got, 32'hF1, "CTRL");
            load(ROOM); check(got, 4096, "ROOM"); load(COUNT); check(got, 0, "COUNT at the start"); load(ERROR); check(got, 0, "ERROR at the start");
            store(GO, 1); check(full, 1, "GO without HEAD");
            if (pass == 0) feed(100000);
            while (more) begin
                i = 0; while (!irq && i < 300000) begin @(posedge clk); i = i + 1; if (ctrl[3] && i % 64 == 0) begin load(STATUS); if (got[6]) i = 9000000; end end
                if (i == 300000) begin check(0, 1, "it stands still"); wrong = 9; check(0, 1, "end"); end
                if (!fast) repeat ($unsigned($random(seed)) % 60) @(posedge clk);
                load(STATUS); st = got; if (irq !== |(st[3:0] & ctrl[7:4]) && st[3:0] != 0) begin load(STATUS); if (st === got) check(irq, 1, "irq"); end
                step = step + 1;
                if (st[2]) begin                                        // DONE
                    if (line[0] != 1) check(line[0], 1, "DONE without a picture");
                    store(STATUS, 4); load(STATUS); check(got[2], 0, "DONE taken away");
                    load(ERROR); check(got[1:0], line[4], "ERROR"); load(BAD); check(got, line[5], "BAD");
                    if (line[4] != 0) begin damaged = damaged + 1; check(st[3], 1, "ERR"); store(STATUS, 8); both = 1; end
                    compare; pictures = pictures + 1; load(COUNT); check(got, pictures, "COUNT"); next_line;
                    if (seen_go) begin seen_go = 0; end else check(0, 1, "DONE without GO");
                end
                else if (st[1]) begin                                   // HEAD
                    over_refused; if (line[0] != 1 && line[0] != 3) check(line[0], 1, "HEAD without a picture");
                    load(SIZE); check(got, {line[2][15:0], line[1][15:0]}, "SIZE"); load(KIND); check(got, line[3], "KIND");
                    if (line[0] == 3) begin store(GO, 2); skipped = skipped + 1; next_line; end
                    else begin
                        place; store(GO, $random(seed) & 1 ? 3 : 1); seen_go = 1;
                        if ($random(seed) & 1) begin store(BASE, $random(seed)); store(STRIDE, $random(seed)); store(FORM, $random(seed)); end      // for the next one
                    end
                    check(full, 0, "GO refused"); store(GO, 1); if (!fast) check(full, 1, "GO twice");
                end
                else if (st[0]) begin
                    i = $unsigned($random(seed)) % 40;                  // sometimes the last bytes come late, and END at once behind them
                    if (!fast && size - at <= 2048 && size - at > i && i > 8) begin feed(size - at - i); repeat (4000) @(posedge clk); feed(40); end
                    else feed(2048);
                    if (at == size) store(CTRL, 32'hF9);
                end
                else if (st[6]) begin                                   // EMPTY
                    over_refused; check(line[0], 0, "EMPTY too early"); more = 0;
                    load(STATUS); check(got[6:0], 7'h40, "STATUS at the end");
                end
                else if (st[3] && line[0] == 2) begin store(CTRL, ctrl & ~32'h80); end      // looked at when the next header comes
                if (step % 16 == 15 && !ctrl[7]) store(CTRL, ctrl | 32'h80);
                if (pass == 0 && $unsigned($random(seed)) % (seen_go ? 4 : 12) == 0) begin
                    more = 0;
                    i = $unsigned($random(seed)) % 3000; stuck = seen_go;                    // the memory stands still, so that orders wait
                    if (stuck) i = 6000;
                    while (i > 0 && !(stuck && dut.used > 3)) begin @(posedge clk); i = i - 1; end
                    if (dut.used > 3) waiting = waiting + 1;
                    if ($random(seed) & 1) store(CTRL, 32'h1F1); else begin store(CTRL, 32'h00F0); store(CTRL, 32'hF1); end
                    if (stuck && dut.used > 0) repeat (3) begin load(STATUS); check(got[4], 1, "BUSY with orders waiting"); end
                    stuck = 0; seen_go = 0;
                    i = 0; got = 16; while (got[4] && i < 1000) begin load(STATUS); i = i + 1; end check(got[4], 0, "BUSY behind CLEAR");
                    i = orders; repeat (300) @(posedge clk); check(orders, i, "orders behind BUSY");
                end
            end
            $fclose(info); $fclose(raw);
            if (pass == 0) begin refused = 0; skipped = 0; damaged = 0; pixels = 0; busy = 0; orders = 0; end
        end
        if (pictures + refused == 0) check(0, 1, "nothing");
        $display("jpeg: %0d pictures (%0d damaged), %0d skipped, %0d refused, %0d pixels, %0d orders, %0d full, %0d ended with orders waiting, %0d ticks, %0d wrong", pictures, damaged, skipped, refused, pixels, orders, fulls, waiting, busy, wrong);
        $finish;
    end

endmodule
