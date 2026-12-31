// pixels_tb.v: transform.v and pixels.v together against jpegmodel.c: the MCUs of build/mcuN.txt go in, block by block, with their values in any order;
// each sample and each pixel must be the model's, bit for bit.
//   +seed=N +mcus=FILE; +fast: no pauses, to measure
`timescale 1ns / 1ns
module pixels_tb;
    reg clk = 0; always #10 clk = !clk;
    reg reset = 1, put = 0, end_ = 0;
    reg [5:0] at = 0; reg [11:0] value = 0;
    reg h2 = 0, v2 = 0, three = 0, rgb = 0; reg [1:0] shrink = 0;
    localparam P = 30;
    reg [P+5:0] tag = 0;
    wire ready, room, idle, s_valid, p_valid, p_last;
    wire [5:0] s_at; wire signed [8:0] s; wire [P+5:0] s_tag;
    wire [23:0] p; wire [3:0] p_x, p_y; wire [P-1:0] p_place;
    reg p_take = 0;
    transform #(P + 6) t (.clk(clk), .reset(reset), .ready(ready), .idle(), .put(put), .at(at), .value(value), .end_(end_), .tag(tag), .room(room),
        .s_valid(s_valid), .s_at(s_at), .s(s), .s_tag(s_tag));
    pixels #(P) d (.clk(clk), .reset(reset), .h2(h2), .v2(v2), .three(three), .rgb(rgb), .shrink(shrink), .room(room), .idle(idle),
        .s_valid(s_valid), .s_at(s_at), .s(s), .s_part(s_tag[1:0]), .s_bx(s_tag[2]), .s_by(s_tag[3]), .s_last(s_tag[4]), .s_bad(s_tag[5]), .s_place(s_tag[P+5:6]),
        .p_valid(p_valid), .p(p), .p_x(p_x), .p_y(p_y), .p_last(p_last), .p_place(p_place), .p_take(p_take));

    // what is to come: samples and pixels, in order
    reg [8:0]  want_s [0:65535]; reg [15:0] sw = 0, sr = 0;
    reg [62:0] want_p [0:65535]; reg [15:0] pw = 0, pr = 0;     // last, place, y, x, colour
    integer wrong = 0, seed, fast, slow, f, r, i, j, n = 0, blocks = 0, begun, samples = 0, drawn = 0, t0, ticks = 0;
    reg [31:0] c [0:7]; reg [31:0] w; reg [11:0] val [0:63]; reg [5:0] order [0:63]; reg [5:0] h; reg closed;
    reg [255:0] name;
    task fault(input [255:0] what); begin wrong = wrong + 1; $display("WRONG: %0s, MCU %0d, sample %0d, pixel %0d", what, n, samples, drawn); if (wrong > 8) begin $display("pixels: stopped, %0d wrong", wrong); $finish; end end endtask
    integer still = 0;
    reg quiet = 1;                                              // the resets at the beginning: what comes out is not of interest
    reg [62:0] kept; reg waits = 0;
    always @(posedge clk) begin
        ticks = ticks + 1;
        still = (put | end_ | s_valid | (p_valid & p_take) | reset) === 1'b1 ? 0 : still + 1;
        if (still == 5000) begin fault("it stands still"); wrong = 8; fault("end"); end
        if (s_valid & !reset & !quiet) begin
            if (sr == sw) fault("a sample too many");
            else if (s !== want_s[sr] || s_at !== sr[5:0]) fault("sample");
            sr = sr + 1'b1; samples = samples + 1;
        end
        if (waits & !reset & (!p_valid | kept !== {p_last, p_place, p_y, p_x, p})) fault("a pixel that waits changes");
        waits = p_valid & !p_take & !reset; kept = {p_last, p_place, p_y, p_x, p};
        if (p_valid & p_take & !reset & !quiet) begin
            if (pr == pw) fault("a pixel too many");
            else if (want_p[pr] !== kept) begin fault("pixel"); if (wrong < 9) $display("   %h, not %h", kept, want_p[pr]); end
            pr = pr + 1'b1; drawn = drawn + 1;
        end
    end
    always @(negedge clk) p_take = fast != 0 || (slow ? $random(seed) % 8 == 0 : $random(seed) % 4 != 0);
    task pause; if (!fast && $random(seed) % 4 == 0) repeat ($random(seed) & 3) @(negedge clk); endtask
    task drain; begin i = 0; while (sr != sw || pr != pw || !idle) @(negedge clk); repeat (8) @(negedge clk); end endtask

    task block(input integer more);     // more = 0: only some of the values, not closed
        begin
            for (i = 0; i < 64; i = i + 1) begin r = $fscanf(f, "%h", w); val[i] = w[11:0]; order[i] = i[5:0]; end
            for (i = 0; i < 64; i = i + 1) begin r = $fscanf(f, "%h", w); if (more) begin want_s[sw] = w[8:0]; sw = sw + 1'b1; end end
            for (i = 63; i > 0; i = i - 1) begin j = $unsigned($random(seed)) % (i + 1); h = order[i]; order[i] = order[j]; order[j] = h; end
            closed = 0;
            for (i = 0; i < 64; i = i + 1) if (val[order[i]] != 0 || $random(seed) % 16 == 0) begin
                pause; while (!ready) @(negedge clk);
                put = 1; at = order[i]; value = val[order[i]];
                if (more && i == 63) begin end_ = 1; closed = 1; end
                @(negedge clk); put = 0; end_ = 0;
            end
            if (more && !closed) begin pause; while (!ready) @(negedge clk); end_ = 1; @(negedge clk); end_ = 0; end
        end
    endtask

    initial begin
        if (!$value$plusargs("mcus=%s", name)) name = "build/mcu1.txt";
        if (!$value$plusargs("seed=%d", seed)) seed = 1;
        fast = $test$plusargs("fast"); slow = seed % 3 == 0;
        f = $fopen(name, "r");
        repeat (3) @(negedge clk); reset = 0;
        // a reset in the middle, at many moments: nothing may stay
        for (begun = 0; begun < (fast ? 0 : 12); begun = begun + 1) begin
            for (j = 0; j < 7; j = j + 1) r = $fscanf(f, "%h", c[j]);
            r = $fscanf(f, "%h", c[7]); h2 = 0; v2 = 0; three = 0; shrink = 0; tag = 36'h10;
            blocks = c[7];
            while (blocks > 0) begin block(begun % 3 == 0 && blocks == 1 ? 0 : 1); blocks = blocks - 1; end
            repeat ($unsigned($random(seed)) % 200) @(negedge clk);
            reset = 1; @(negedge clk); reset = 0; sr = sw;
            r = $fscanf(f, "%h", w); for (i = 0; i < w; i = i + 1) r = $fscanf(f, "%h", c[0]);
            if (!idle || !ready || s_valid || p_valid) fault("not empty after the reset");
        end
        quiet = 0; blocks = 0; t0 = ticks;
        while ($fscanf(f, "%h", c[0]) == 1) begin
            for (j = 1; j < 8; j = j + 1) r = $fscanf(f, "%h", c[j]);
            if ({h2, v2, three, rgb, shrink} != {c[0][0], c[1][0], c[2][0], c[3][0], c[4][1:0]}) begin
                drain; {h2, v2, three, rgb, shrink} = {c[0][0], c[1][0], c[2][0], c[3][0], c[4][1:0]};
            end
            for (begun = 0; begun < c[7]; begun = begun + 1) begin
                j = 1 << c[0] << c[1];
                tag = {c[6][P-1:0], c[5][0] && begun == c[7] - 1, begun == c[7] - 1, 4'b0000};
                if (begun >= j) tag[1:0] = begun - j + 1; else {tag[3], tag[2]} = c[0][0] ? begun : {begun[0], 1'b0};
                block(1); blocks = blocks + 1;
            end
            r = $fscanf(f, "%h", w);
            for (i = 0; i < w; i = i + 1) begin
                r = $fscanf(f, "%h", j);
                want_p[pw] = {i == w - 1, c[6][P-1:0], 4'd0, 4'd0, j[23:0]};
                want_p[pw][27:24] = i % ((8 << c[0]) >> c[4]); want_p[pw][31:28] = i / ((8 << c[0]) >> c[4]);
                pw = pw + 1'b1;
            end
            n = n + 1;
        end
        drain;
        if (n == 0) wrong = wrong + 1;
        if (fast && (ticks - t0) / blocks > 134) fault("too slow");
        $display("pixels: %0d MCUs, %0d blocks, %0d pixels, %0d ticks a block, %0d wrong", n, blocks, drawn, (ticks - t0) / blocks, wrong);
        $finish;
    end
endmodule
