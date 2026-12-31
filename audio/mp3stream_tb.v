// mp3stream_tb.v: the stream's part against mp3model.c: the bytes of +stream go in, with pauses, and what the filters get must be what stands in
//   +trace, bit for bit. The filters are only a memory here, which is busy for a while; with +real they are the real ones (REAL) and the samples
//   are compared with +pcm
`timescale 1ns / 1ns
module mp3stream_tb;
    reg clk = 0; always #10 clk = !clk;
    reg reset = 1, in_we = 0, ended = 0, out_ready = 0;
    reg [7:0] in_d;
    wire [12:0] room; wire done, synced, good, bad, f_clear, f_start, x_we; wire [31:0] header, x_d, x_q; wire [6:0] f_go; wire [10:0] x_at;
    wire f_busy;
    mp3stream dut (.clk(clk), .reset(reset), .in_we(in_we), .in_d(in_d), .room(room), .ended(ended), .done(done), .synced(synced), .header(header),
        .good(good), .bad(bad), .out_ready(out_ready), .f_clear(f_clear), .f_start(f_start), .f_go(f_go), .f_busy(f_busy), .x_we(x_we), .x_at(x_at),
        .x_d(x_d), .x_q(x_q));
    integer f, t, r, i, n = 0, wrong = 0, goods = 0, bads = 0, cleared = 0, byte_, seed = 1, ticks = 0, from = 0, most = 0, fast, i_;
    reg [31:0] v, w;
    reg [1023:0] name;
    reg on = 0;                                         // what comes out counts
`ifdef REAL
    wire pcm_we; wire [9:0] pcm_at; wire [15:0] pcm;
    mp3filter filter (.clk(clk), .reset(reset), .clear(f_clear), .start(f_start), .go(f_go), .busy(f_busy), .x_we(x_we), .x_at(x_at), .x_d(x_d), .x_q(x_q),
        .pcm_we(pcm_we), .pcm_at(pcm_at), .pcm(pcm));
    integer p, samples = 0;
    reg [15:0] out [0:1151];
    always @(posedge clk) begin
        if (pcm_we) out[{pcm_at, 1'b0} + f_go[0]] = pcm;
        if (pcm_we && pcm_at == 575 && (f_go[0] || header[7:6] == 2'd3))
            for (i = 0; i < 1152; i = i + 1) if (!(header[7:6] == 2'd3 && i % 2)) begin
                w[7:0] = $fgetc(p); w[15:8] = $fgetc(p); samples = samples + 1;
                if (w[15:0] !== out[i]) begin wrong = wrong + 1; if (wrong < 9) $display("WRONG: sample %0d: %h, not %h", samples, out[i], w[15:0]); end
            end
    end
    initial begin r = $value$plusargs("pcm=%s", name); p = $fopen(name, "rb"); end
`else
    reg [31:0] x [0:2047]; reg [31:0] q; reg [6:0] busy = 0; reg we1; reg [10:0] at1; reg [31:0] d1;
    assign f_busy = (busy != 0); assign x_q = q;
    always @(posedge clk) begin                         // as the memory of the filters
        we1 <= x_we & !f_busy; at1 <= x_at; d1 <= x_d;
        if (we1) x[at1] <= d1;
        q <= x[x_at];
        if (f_busy && x_we) begin wrong = wrong + 1; $display("WRONG: a value while the filters work"); end
        busy <= (f_start | f_clear) ? 7'd100 : busy ? busy - 1 : 0;
        if (f_clear) cleared = 1;
        if (reset) busy <= 0;
        if (f_start && on) begin
            r = $fscanf(t, "%h", v);
            if (v !== {cleared[0], 1'b0, f_go}) begin wrong = wrong + 1; if (wrong < 9) $display("WRONG: block %0d: go %h, not %h", n, {cleared[0], 1'b0, f_go}, v); end
            cleared = 0;
            for (i = 0; i < 576; i = i + 1) begin
                r = $fscanf(t, "%h", v); w = x[{f_go[0], i[9:0]}];
                if (w !== v) begin wrong = wrong + 1; if (wrong < 9) $display("WRONG: block %0d go %h value %0d: %h, not %h", n, f_go, i, w, v); end
            end
            n = n + 1;
        end
        // the granule's own work, without the waiting for bytes and for room
        if (!f_busy && dut.st != dut.LOOK && dut.st != dut.FREE1 && dut.st != dut.FIT && dut.st != dut.FILT) from = from + 1;
        if (f_start && !f_go[0]) begin if (from > most) most = from; from = 0; end
    end
`endif
    always @(posedge clk) begin ticks <= ticks + 1; if (!reset && on) begin goods <= goods + good; bads <= bads + bad; end out_ready <= ($random(seed) & 3) == 0; end
    initial begin
        r = $value$plusargs("seed=%d", seed);
        r = $value$plusargs("stream=%s", name); f = $fopen(name, "rb");
        if ($value$plusargs("trace=%s", name)) t = $fopen(name, "r");
        repeat (5) @(negedge clk);
        reset = 0;
`ifndef REAL
        // a part of the stream, then everything is emptied in the middle of the work: nothing of it may be seen afterwards
        for (i_ = 0; i_ < 2000 + ($random(seed) & 4095); i_ = i_ + 1) begin
            in_we = (room != 0); if (in_we) in_d = $fgetc(f);
            @(negedge clk);
        end
        repeat ($random(seed) & 32767) @(negedge clk);
        in_we = 0; reset = 1; repeat (2) @(negedge clk); reset = 0;
        r = $rewind(f); cleared = 0; goods = 0; bads = 0; from = 0; most = 0;
`endif
        on = 1;
        fast = $random(seed) & 1;
        byte_ = $fgetc(f);
        while (byte_ >= 0) begin
            in_we = (room != 0) && (fast || ($random(seed) & 31) == 0);
            in_d = byte_;
            if (in_we) byte_ = $fgetc(f);
            @(negedge clk);
        end
        in_we = 0; ended = 1;
        repeat (5) @(negedge clk);
        while (!done) @(negedge clk);
        repeat (300) @(negedge clk);
`ifdef REAL
        $display("mp3stream: %0d samples, %0d frames, %0d left out, %0d ticks, %0d wrong", samples, goods, bads, ticks, wrong);
`else
        r = $fscanf(t, "%h", v); if (v !== 32'hfff) begin wrong = wrong + 1; $display("WRONG: the model has more blocks"); end
        r = $fscanf(t, "%h", v); r = $fscanf(t, "%h", w);
        if (goods != v || bads != w) begin wrong = wrong + 1; $display("WRONG: %0d frames, %0d left out, not %0d, %0d", goods, bads, v, w); end
        $display("mp3stream: %0d blocks, %0d frames, %0d left out, %0d ticks at most for a granule, %0d wrong", n, goods, bads, most, wrong);
`endif
        $finish;
    end
endmodule
