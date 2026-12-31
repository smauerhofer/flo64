// jpegstream_tb.v: jpegstream.v against jpegmodel.c: a file's bytes go in, and headers, blocks, errors and ends must come in the model's order, bit for bit.
//   +jpg=FILE +trace=FILE +skip=N (as given to the model) +seed=N; +fast: no pauses, to measure
`timescale 1ns / 1ns
module jpegstream_tb;
    reg clk = 0; always #10 clk = !clk;
    reg reset = 1, b_valid = 0, b_end = 0, go = 0, skip = 0;
    reg [7:0] b = 0;
    wire b_take, head, h2, v2, three, rgb, done, bad_header, empty, busy, put, end_;
    wire [15:0] width, height, restart; wire [1:0] error; wire [26:0] bad; wire [5:0] at; wire signed [11:0] value; wire [31:0] tag;
    reg [1:0] held = 0;                                         // the blocks in the transform's two places
    wire ready = held < 2;
    reg quiet = 0;                                              // idle comes late
    wire idle = held == 0 & !quiet;
    jpegstream d (.clk(clk), .reset(reset), .b_valid(b_valid), .b(b), .b_end(b_end), .b_take(b_take), .head(head), .go(go), .skip(skip),
        .width(width), .height(height), .h2(h2), .v2(v2), .three(three), .rgb(rgb), .restart(restart), .done(done), .bad_header(bad_header),
        .error(error), .bad(bad), .empty(empty), .busy(busy), .idle(idle), .ready(ready), .put(put), .at(at), .value(value), .end_(end_), .tag(tag));

    integer jpg, trace, seed, fast, every, wrong = 0, r, c, i, heads = 0, blocks = 0, ends = 0, faults = 0, still = 0, ticks = 0, drawing = 0, slow, values = 0, most = 0, begun = 0;
    reg [31:0] kind, x [0:3], w; reg [11:0] got [0:63]; reg finished = 0; reg live = 0;
    reg [1023:0] name;
    task fault(input [255:0] what); if (!finished) begin
        wrong = wrong + 1; $display("WRONG: %0s, picture %0d, block %0d", what, heads, blocks);
        if (wrong > 8) begin $display("jpegstream: stopped, %0d wrong", wrong); finished = 1; $finish; end
    end endtask
    task next(input integer k, input integer n);                // the model's next line
        begin
            r = $fscanf(trace, "%h", kind);
            if (r != 1 || kind !== k) begin fault("something else"); $display("   %0d, the model has %0d", k, kind); wrong = 8; fault("end"); end
            for (i = 0; i < n; i = i + 1) r = $fscanf(trace, "%h", x[i]);
        end
    endtask
    initial for (i = 0; i < 64; i = i + 1) got[i] = 0;
    always @(posedge clk) if (live & !finished) begin
        ticks = ticks + 1; if (busy) drawing = drawing + 1;
        still = b_take | go | skip | end_ | done ? 0 : still + 1;
        if (still === 700000 || ^{b_take, head, done, busy, put, end_} === 1'bx) begin fault("it stands still"); wrong = 8; fault("end"); end
        if ((put | end_) & !ready) fault("a value without a place");
        if (put) begin got[at] = value; values = values + 1; end
        if (end_) begin
            next(3, 3);
            if (tag !== {x[2][12:0], x[1][12:0], x[0][5:0]}) begin fault("tag"); $display("   %h, not %h %h %h", tag, x[2], x[1], x[0]); end
            if (!x[0][5]) for (i = 0; i < 64; i = i + 1) begin
                r = $fscanf(trace, "%h", w);
                if (got[i] !== w[11:0]) begin fault("value"); $display("   at %0d: %h, not %h", i, got[i], w[11:0]); end
            end
            for (i = 0; i < 64; i = i + 1) got[i] = 0;
            blocks = blocks + 1;
        end
        if (bad_header) begin next(2, 1); if (error !== x[0][1:0]) begin fault("the header's error"); $display("   %0d, not %0d", error, x[0]); end faults = faults + 1; end
        if (done) begin next(4, 2); if (error !== x[0][1:0] || bad !== x[1][26:0]) begin fault("the picture's error"); $display("   %0d %0d, not %0d %0d", error, bad, x[0], x[1]); end ends = ends + 1; if (error != 0) faults = faults + 1; end
        if (empty) begin
            next(5, 0);
            if (heads + faults == 0) fault("nothing");
            $display("jpegstream: %0d headers, %0d pictures, %0d blocks, %0d values, %0d errors, %0d ticks a block, %0d wrong", heads, ends, blocks, values, faults, drawing / (blocks + 1), wrong);
            finished = 1; $finish;
        end
    end

    // ---- the transform's places: a block needs some time
    integer wait_ = 0;
    always @(negedge clk) begin
        if (!live) held = 0;
        else begin
            if (held != 0) begin if (wait_ == 0) begin held = held - 1'b1; wait_ = fast ? 0 : slow ? $unsigned($random(seed)) % 300 : $unsigned($random(seed)) % 30; end else wait_ = wait_ - 1; end
            quiet = fast ? 1'b0 : $random(seed) % 4 == 0;
        end
    end
    always @(posedge clk) if (end_ & live) held <= #1 held + 1'b1;

    // ---- the bytes
    task feed; begin
        c = $fgetc(jpg);
        if (c < 0) begin b_valid = 0; if (!fast) repeat ($random(seed) & 7) @(negedge clk); b_end = 1; end else begin b = c; b_valid = 1; end
    end endtask
    reg taken;
    always @(posedge clk) taken <= b_take & b_valid;
    reg feeding = 0;
    always @(negedge clk) if (feeding) begin
        if (taken) b_valid = 0;
        if (!b_valid & !b_end & (fast != 0 || (slow ? $random(seed) % 4 != 0 : $random(seed) % 16 != 0))) feed;
        if (!b_valid) b = $random(seed);
    end
    // ---- the program
    always @(negedge clk) begin
        go = 0; skip = 0;
        if (live & head & !finished && (fast != 0 || $random(seed) % 8 == 0)) begin
            heads = heads + 1; next(1, 3);
            if ({width, height, restart} !== {x[0][15:0], x[1][15:0], x[2][31:16]} || {rgb, three, v2, h2} !== x[2][3:0]) begin fault("the header"); $display("   %0d x %0d", width, height); end
            if (every != 0 && heads % every == 0) skip = 1; else go = 1;
        end
    end
    initial begin
        if (!$value$plusargs("seed=%d", seed)) seed = 1;
        if (!$value$plusargs("skip=%d", every)) every = 0;
        fast = $test$plusargs("fast"); slow = seed % 3 == 0;
        r = $value$plusargs("trace=%s", name); trace = $fopen(name, "r");
        r = $value$plusargs("jpg=%s", name); jpg = $fopen(name, "rb");
        // some of the file, up to a moment in it, and then a reset: nothing may stay
        repeat (3) @(negedge clk); reset = 0; feeding = 1;
        if (!fast) begin repeat ($unsigned($random(seed)) % 4000) begin @(negedge clk); go = head; end end
        feeding = 0; b_valid = 0; b_end = 0; go = 0; reset = 1; @(negedge clk); r = $rewind(jpg); @(negedge clk);
        reset = 0; live = 1; feeding = 1;
    end
endmodule
