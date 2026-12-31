// mp3_tb.v: the whole MP3 device against mp3model.c, as a program sees it: through its registers and its interrupt.
//   +stream +pcm +info   a file is decoded: the bytes go in when the interrupt asks for them, the samples are read (+sound: the sound takes them)
//   +blocks              filter mode: values in, GO, the interrupt, the values and the samples back
`timescale 1ns / 1ns
module mp3_tb;
    reg clk = 0; always #10 clk = !clk;
    reg reset = 1, io_sel = 0, io_we = 0, snd_take = 0;
    reg [1:0] io_size = 0; reg [13:0] io_addr = 0; reg [63:0] io_wdata = 0;
    wire [31:0] io_rdata, snd; wire io_ready, io_full, irq, snd_ready;
    mp3 dut (.clk(clk), .reset(reset), .io_sel(io_sel), .io_we(io_we), .io_size(io_size), .io_addr(io_addr), .io_wdata(io_wdata), .io_rdata(io_rdata),
        .io_ready(io_ready), .io_full(io_full), .irq(irq), .snd_ready(snd_ready), .snd(snd), .snd_take(snd_take));
    localparam CTRL = 14'h00, STATUS = 14'h04, ROOM = 14'h08, FORMAT = 14'h0C, FRAMES = 14'h10, BAD = 14'h14, GO = 14'h18, COUNT = 14'h1C, SAMPLE = 14'h20;
    integer wrong = 0, seed = 1, checks = 0, f, p, r, i, k, n, samples = 0, sound = 0, blocks = 0, fulls = 0, ends, c0, c1, had_left;
    integer frames, bads, hz, stereo, mpeg2, kbits;
    reg [31:0] got, ctrl, st, v; reg full;
    reg [1023:0] name;
    reg [63:0] d;
    task check(input [31:0] is, input [31:0] want, input [8*24-1:0] what);
        begin checks = checks + 1; if (is !== want) begin wrong = wrong + 1; if (wrong < 12) $display("WRONG: %0s: %h, not %h (block %0d, sample %0d, %0t)", what, is, want, blocks, samples, $time); end end
    endtask
    task access(input we, input [1:0] sz, input [13:0] a, input [63:0] x);
        integer t;
        begin
            @(posedge clk); #1 {io_sel, io_we, io_size, io_addr, io_wdata} = {1'b1, we, sz, a, x}; t = 0;
            @(posedge clk); #1; while (!io_ready && t < 30) begin @(posedge clk); #1; t = t + 1; end
            if (t > 12) begin wrong = wrong + 1; $display("WRONG: an access of %0d ticks", t); end
            got = io_rdata; full = io_full;
            @(posedge clk); #1 io_sel = 0; io_addr = $random(seed); io_wdata = {$random(seed), $random(seed)}; io_we = $random(seed);
        end
    endtask
    task load(input [13:0] a); access(0, 2, a, 0); endtask
    task store(input [13:0] a, input [31:0] x); begin access(1, 2, a, {32'hDEAD_BEEF, x}); if (a == CTRL) ctrl = x; end endtask
    task status;                            // and the interrupt is what the enabled bits say
        begin
            load(STATUS); st = got; load(STATUS);
            if (got === st) check(irq, |(got[3:0] & ctrl[7:4]), "irq");
            st = got;
        end
    endtask
    reg [31:0] want, last_bad, last_format;
    task next_want; begin want[7:0] = $fgetc(p); want[15:8] = $fgetc(p); want[23:16] = $fgetc(p); want[31:24] = $fgetc(p); samples = samples + 1; end endtask
    // ---- the sound takes one every 200 ticks
    always @(posedge clk) if (sound) begin
        snd_take <= 1'b0;
        if ($time % 4000 < 20 && ctrl[2] && snd_ready) begin snd_take <= 1'b1; next_want; check(snd, want, "to the sound"); end
    end
    // ================================================================ a file
    integer at, size, left_, sz, had, errs;
    reg [7:0] file [0:65535];
    task feed(input integer most);          // stores of all sizes, as long as there is room
        begin
            left_ = most;
            while (left_ > 0 && at < size) begin
                sz = $random(seed) & 3; while ((1 << sz) > size - at || (1 << sz) > left_) sz = sz - 1;
                for (k = 0; k < 8; k = k + 1) d[8*k +: 8] = (k < (1 << sz)) ? file[at + k] : 8'hEE;
                if (most > 4096) begin load(ROOM); had = got; end
                access(1, sz, 14'h1000 | (($random(seed) & 14'hFFF) >> sz << sz), d);
                if (full) begin fulls = fulls + 1; check(most > 4096 && had < (1 << sz), 1, "refused"); left_ = 0; end
                else begin at = at + (1 << sz); left_ = left_ - (1 << sz); end
            end
        end
    endtask
    task a_file;
        begin
            f = $fopen(name, "rb"); size = $fread(file, f); at = 0;
            r = $value$plusargs("pcm=%s", name); p = $fopen(name, "rb");
            r = $value$plusargs("info=%s", name); f = $fopen(name, "r"); r = $fscanf(f, "%d %d %d %d %d %d", frames, bads, hz, stereo, mpeg2, kbits);
            load(ROOM); check(got, 0, "ROOM while off");
            access(1, 0, 14'h1000, 8'hFF); check(full, 1, "a byte while off");
            // a first try, which CLEAR ends in the middle
            store(CTRL, 32'h01); load(ROOM); check(got, 4096, "ROOM");
            access(1, 3, 14'h1008, 0); load(ROOM); check(got, 4088, "ROOM behind a store");
            feed(100000); if (size > 7000) check(fulls, 1, "a full input"); repeat ($random(seed) & 65535) @(posedge clk);
            store(CTRL, 32'h101); at = 0;
            load(CTRL); check(got, 1, "CTRL"); load(ROOM); check(got, 4096, "ROOM after CLEAR"); load(FRAMES); check(got, 0, "FRAMES after CLEAR");
            load(COUNT); check(got, 0, "COUNT after CLEAR"); load(FORMAT); check(got, 0, "FORMAT after CLEAR"); status; check(st[6:0] & 7'h6E, 0, "STATUS after CLEAR");
            store(CTRL, 32'hB1 | (sound ? 4 : 0));
            ends = 0; errs = 0; last_bad = 0; last_format = 0;
            while (!ends) begin
                i = 0; while (!irq && i < 3000) begin @(posedge clk); i = i + 1; end
                status;
                if (st[0]) begin
                    load(ROOM); check(got >= 2048, 1, "IN with little room");
                    feed(($random(seed) & 3) ? got : 5000);
                    if (at >= size) store(CTRL, ctrl | 8);
                end
                if (st[3]) begin errs = errs + 1; store(STATUS, 8); end
                // more frames left out or another format: ERR says so
                load(BAD); v = got; load(FORMAT); got[31:19] = 0;     // (not another bit rate)
                if ((v !== last_bad || got !== last_format) && !st[3]) begin last_bad = v; last_format = got; load(STATUS); check(got[3], 1, "ERR"); end
                else begin last_bad = v; last_format = got; end
                load(COUNT); n = got;
                if (st[1] && !sound) check(n >= 512 || ctrl[3], 1, "OUT too early");
                if ($random(seed) & 1) n = n - n / 3;   // not always all of them
                if (!sound && (st[1] || (!ctrl[3] && ($random(seed) & 7) == 0)))
                    for (i = 0; i < n; i = i + 1) begin load(SAMPLE); next_want; check(got, want, "sample"); end
                else if (sound) begin load(SAMPLE); check(got, 0, "SAMPLE with PLAY"); end
                if (st[6]) begin check(ctrl[3], 1, "EMPTY without END"); ends = 1; end
            end
            check(errs > 0 && errs <= bads + 9, 1, "ERR came"); store(STATUS, 8); status; check(st[3:0], 0, "STATUS at the end");
            load(COUNT); check(got, 0, "COUNT at the end");
            r = $fgetc(p); check(r, -1, "all samples came");
            load(FRAMES); check(got, frames, "FRAMES"); load(BAD); check(got, bads, "BAD");
            load(FORMAT); check(got, {4'd0, kbits[8:0], mpeg2[0], stereo[0], hz[16:0]}, "FORMAT");
            store(CTRL, 0); load(FRAMES); check(got, 0, "FRAMES while off");
        end
    endtask
    // ================================================================ filter mode
    reg [31:0] x [0:575], y [0:575], s [0:575]; reg [15:0] old [0:575]; reg [31:0] go; integer both, queued, m;
    reg [15:0] ql [0:4095], qr [0:4095]; reg skip [0:4095]; integer qi, qo;
    task drain(input integer many);
        for (m = 0; m < many; m = m + 1) begin
            load(SAMPLE); check(got[31:16], qr[qo], "right"); if (!skip[qo]) check(got[15:0], ql[qo], "left"); qo = qo + 1; samples = samples + 1;
        end
    endtask
    task filter_blocks;
        begin
            f = $fopen(name, "r"); had_left = 0;
            store(CTRL, 32'h43); status; check(st[4], 1, "BUSY while emptied");
            access(1, 2, 14'h2000, 1); check(full, 1, "a value while emptied");
            access(1, 3, 14'h1000, 1); check(full, 1, "a stream in filter mode");
            while (st[4]) status;
            while ($fscanf(f, "%h", go) == 1) begin
                for (i = 0; i < 576; i = i + 1) begin r = $fscanf(f, "%h", x[i]); store(14'h2000 | go[0] << 12 | i << 2, x[i]); check(full, 0, "a value's store"); end
                for (i = 0; i < 576; i = i + 1) r = $fscanf(f, "%h", y[i]);
                for (i = 0; i < 576; i = i + 1) r = $fscanf(f, "%h", s[i]);
                i = $random(seed) & 511; load(14'h2000 | go[0] << 12 | i << 2); check(got, x[i], "a value as written");
                both = $random(seed) & 1; qi = 0; qo = 0;
                store(GO, go | both << 7); check(full, 0, "GO");
                status; if (go[6:5]) check(st[4], 1, "BUSY");
                if (go[5] | go[6]) begin
                    access(1, 2, 14'h2010, 32'h123); check(full, 1, "a value while BUSY");
                    access(1, 2, GO, 32'h0); check(full, 1, "GO while BUSY");
                    load(14'h2004 | go[0] << 12); check(got, 0, "a value read while BUSY");
                end
                i = 0; while (!irq && i < 60000) begin @(posedge clk); i = i + 1; end
                check(irq, 1, "DONE's interrupt"); status; check(st[4] , 0, "BUSY after DONE"); check(st[2], 1, "DONE");
                store(STATUS, 4); status; check(st[2], 0, "DONE after its 1"); check(irq, 0, "irq after that");
                for (i = 0; i < 576; i = i + 1) begin load(14'h2000 | go[0] << 12 | i << 2); check(got, y[i], "a value"); end
                load(COUNT);
                if (go[6]) begin
                    if (both | go[0]) begin
                        check(got, 576, "COUNT");
                        for (i = 0; i < 576; i = i + 1) begin qr[i] = s[i]; ql[i] = both ? s[i] : old[i]; skip[i] = !both && !had_left; end
                        drain(576); had_left = 0;
                        load(SAMPLE); check(got, 0, "SAMPLE from nothing");
                    end else begin check(got, 0, "COUNT with one side"); for (i = 0; i < 576; i = i + 1) old[i] = s[i]; had_left = 1; end
                end else check(got, 0, "COUNT without bank");
                blocks = blocks + 1;
            end
            // no room for the samples: the GO waits
            for (i = 0; i < 2; i = i + 1) begin
                store(STATUS, 4); store(GO, 32'hC0); r = 0; status;
                while (st[4] && r < 800) begin repeat (100) @(posedge clk); status; r = r + 1; end
                check(st[4], i, "a GO without room");
            end
            check(st[1], 1, "OUT"); load(COUNT); check(got, 576, "COUNT, full");
            for (i = 0; i < 128; i = i + 1) load(SAMPLE);
            i = 0; while (!irq && i < 60000) begin @(posedge clk); i = i + 1; end
            load(COUNT); check(got, 1024, "COUNT, both");
            for (i = 0; i < 512; i = i + 1) load(SAMPLE);
            status; check(st[1], 1, "OUT at 512"); load(SAMPLE); status; check(st[1], 0, "OUT at 511");
            store(CTRL, 32'h01); load(COUNT); check(got, 0, "COUNT, FILTER changed"); load(ROOM); check(got, 4096, "ROOM, FILTER changed");
        end
    endtask
    initial begin
        r = $value$plusargs("seed=%d", seed); sound = $test$plusargs("sound"); ctrl = 0;
        repeat (4) @(posedge clk); #1 reset = 0;
        load(CTRL); check(got, 0, "CTRL after reset"); status; check(st, 0, "STATUS after reset");
        if ($value$plusargs("stream=%s", name)) a_file;
        if ($value$plusargs("blocks=%s", name)) filter_blocks;
        $display("mp3: %0d blocks, %0d samples, %0d stores refused, %0d checks, %0d ticks, %0d wrong", blocks, samples, fulls, checks, $time / 20, wrong);
        $finish;
    end
    initial begin #400_000_000 $display("WRONG: hangs, %0d wrong", wrong + 1); $finish; end
endmodule
