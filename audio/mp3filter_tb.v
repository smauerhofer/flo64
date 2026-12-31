// mp3filter_tb.v: the filters against mp3model.c: the values of build/BLOCKS go in, and what comes out must be the same, bit for bit
`timescale 1ns / 1ns
module mp3filter_tb;
    reg clk = 0; always #10 clk = !clk;
    reg reset = 1, start = 0, clear = 0, x_we = 0;
    reg [6:0] go; reg [10:0] x_at = 0; reg [31:0] x_d;
    wire busy, pcm_we; wire [31:0] x_q; wire [9:0] pcm_at; wire [15:0] pcm;
    mp3filter dut (.clk(clk), .reset(reset), .clear(clear), .start(start), .go(go), .busy(busy), .x_we(x_we), .x_at(x_at), .x_d(x_d), .x_q(x_q),
        .pcm_we(pcm_we), .pcm_at(pcm_at), .pcm(pcm));
    integer f, i, r, n = 0, wrong = 0, ticks, most = 0, seen;
    reg [31:0] v, want [0:575], out [0:575];
    reg [255:0] name;
    always @(posedge clk) if (pcm_we) begin
        if (pcm_at !== seen) wrong = wrong + 1;
        out[pcm_at] = pcm; seen = seen + 1;
    end
    initial begin
        if (!$value$plusargs("blocks=%s", name)) name = "build/blocks.txt";
        f = $fopen(name, "r");
        repeat (3) @(negedge clk);
        reset = 0;
        while (busy) @(negedge clk);
        // both channels get a past, which clear must take away again: the model begins with nothing
        for (i = 0; i < 2048; i = i + 1) begin x_at = i[10:0]; x_d = 32'h0123_4567 * i; x_we = 1; @(negedge clk); end
        x_we = 0; @(negedge clk);
        for (i = 0; i < 2; i = i + 1) begin
            go = 7'h70 + i[6:0]; seen = 0; start = 1; @(negedge clk); start = 0;
            while (busy) @(negedge clk);
            repeat (3) @(negedge clk);
        end
        clear = 1; @(negedge clk); clear = 0;
        while (busy) @(negedge clk);
        while ($fscanf(f, "%h", v) == 1) begin
            go = v[6:0];
            for (i = 0; i < 576; i = i + 1) begin r = $fscanf(f, "%h", x_d); x_at = {go[0], i[9:0]}; x_we = 1; @(negedge clk); end
            x_we = 0; repeat (2) @(negedge clk);
            seen = 0; start = 1; @(negedge clk); start = 0; ticks = 1;
            while (busy) begin @(negedge clk); ticks = ticks + 1; end
            if (ticks > most) most = ticks;
            repeat (3) @(negedge clk);
            for (i = 0; i < 576; i = i + 1) begin
                r = $fscanf(f, "%h", v); x_at = {go[0], i[9:0]}; @(negedge clk); @(negedge clk);
                if (x_q !== v) begin wrong = wrong + 1; if (wrong < 9) $display("WRONG: block %0d go %h value %0d: %h, not %h", n, go, i, x_q, v); end
            end
            for (i = 0; i < 576; i = i + 1) begin
                r = $fscanf(f, "%h", v);
                if (go[6] && out[i] !== v) begin wrong = wrong + 1; if (wrong < 9) $display("WRONG: block %0d go %h sample %0d: %h, not %h", n, go, i, out[i], v); end
            end
            if (seen != (go[6] ? 576 : 0)) begin wrong = wrong + 1; $display("WRONG: block %0d go %h: %0d samples", n, go, seen); end
            n = n + 1;
        end
        $display("mp3filter: %0d blocks, %0d ticks at most, %0d wrong", n, most, wrong);
        $finish;
    end
endmodule
