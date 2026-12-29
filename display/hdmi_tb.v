// hdmi_tb.v: hdmi.v with the sound, read as a monitor does it: the ten bits of each pair, tick by tick. Checked are the pixels and the syncs in every tick,
// the preambles, guard bands and their lengths, each packet with its BCH bytes, the samples one by one, N and CTS, the InfoFrames.
//   build/vl_hdmi/run +mode=0      DVI, then two frames with sound, then DVI again
`timescale 1ns/1ps
module OSER10 (input PCLK, FCLK, RESET, D0, D1, D2, D3, D4, D5, D6, D7, D8, D9, output Q); assign Q = D0; endmodule
module ELVDS_OBUF (input I, output O, OB); assign O = I, OB = !I; endmodule
module hdmi_tb;
    integer     mode = 0, wrong = 0, i, j, k;
    real        half;
    reg         pix = 0, reset = 1, on = 0, new_ = 0;
    reg  [31:0] sample = 0;
    initial begin
        if ($value$plusargs("mode=%d", mode)) ;
        half = (mode == 0) ? 19.834 : (mode == 1) ? 12.5 : (mode == 2) ? 7.692 : 6.742;
        #1 forever #(half) pix = !pix;
    end
    task bad(input [8*30-1:0] what); begin wrong = wrong + 1; if (wrong < 20) $display("mode %0d, %0t: %0s   WRONG", mode, $time, what); end endtask
    wire [11:0] x, y, width, height;
    wire        visible, hsync, vsync, y_visible, y_last;
    wire [2:0]  m = mode;
    raster raster (.pix(pix), .reset(reset), .mode(m), .x(x), .y(y), .visible(visible), .y_visible(y_visible), .y_last(y_last), .hsync(hsync), .vsync(vsync), .width(width), .height(height));
    reg  [23:0] rgb = 0;
    always @(posedge pix) rgb <= $random;
    wire [3:0]  p, n;
    hdmi dut (.pix(pix), .fast(1'b0), .clear(1'b0), .reset(reset), .red(rgb[23:16]), .green(rgb[15:8]), .blue(rgb[7:0]), .visible(visible), .hsync(hsync), .vsync(vsync),
        .mode(m), .sound_on(on), .sample(sample), .sample_new(new_), .tmds_p(p), .tmds_n(n));
    // ---- 48,000 samples a second, on a clock of their own; what was sent
    reg  [31:0] sent [0:65535];
    integer     n_sent = 0;
    always begin #20833.3 sample = $random; sent[n_sent] = sample; n_sent = n_sent + 1; #300 new_ = !new_; end
    // ---- what went in 13 ticks ago
    reg  [26:0] past [0:12];
    wire [26:0] was = past[12];
    always @(posedge pix) begin past[0] <= {visible, hsync, vsync, rgb}; for (i = 1; i < 13; i = i + 1) past[i] <= past[i-1]; end
    function [7:0] pixel(input [9:0] c); reg [7:0] q; begin q = c[7:0] ^ {8{c[9]}}; pixel = {q[7:1] ^ q[6:0] ^ {7{!c[8]}}, q[0]}; end endfunction
    function [2:0] control(input [9:0] c);                      // 4 .. 7: control code 0 .. 3
        control = (c == 10'b1101010100) ? 4 : (c == 10'b0010101011) ? 5 : (c == 10'b0101010100) ? 6 : (c == 10'b1010101011) ? 7 : 0;
    endfunction
    function [4:0] nibble(input [9:0] c);                       // 16 + the four bits; from the HDMI specification, table 5-4
        case (c)
            10'b1010011100: nibble = 16; 10'b1001100011: nibble = 17; 10'b1011100100: nibble = 18; 10'b1011100010: nibble = 19;
            10'b0101110001: nibble = 20; 10'b0100011110: nibble = 21; 10'b0110001110: nibble = 22; 10'b0100111100: nibble = 23;
            10'b1011001100: nibble = 24; 10'b0100111001: nibble = 25; 10'b0110011100: nibble = 26; 10'b1011000110: nibble = 27;
            10'b1010001110: nibble = 28; 10'b1001110001: nibble = 29; 10'b0101100011: nibble = 30; 10'b1011000011: nibble = 31;
            default: nibble = 0;
        endcase
    endfunction
    // the remainder by x^8 + x^7 + x^6 + 1, the first bit the highest power: 0 if the BCH byte is right
    function [8:0] rest(input [63:0] v, input integer bits);
        integer z; begin rest = 0; for (z = 0; z < bits; z = z + 1) begin rest = {rest[7:0], v[z]}; if (rest[8]) rest = rest ^ 9'h1C1; end end
    endfunction
    // ================================================================ the monitor
    localparam CTL = 0, VGUARD = 1, VIDEO = 2, IGUARD = 3, ISLAND = 4, IEND = 5;
    integer     state = CTL, quiet = 0, pre_v = 0, pre_i = 0, at = 0, since = 0, hdmi = 0, started = 0;
    integer     packets = 0, sounds = 0, acrs = 0, avis = 0, aifs = 0, lines = 0, islands = 0, next = -1, block = -1, frames = 0;
    reg  [31:0] head;
    reg  [63:0] part [0:3];
    reg  [191:0] st_l, st_r;
    reg  [9:0]  c0, c1, c2;
    reg  [3:0]  ctl;
    reg  [4:0]  n0, n1, n2;
    real        ideal;
    reg  [7:0]  sum;
    reg         vs_was = 0;
    wire        vs_on = was[24] ^ (mode == 0 | mode == 2);
    task packet;
        integer q; reg [31:0] got; integer cts;
        begin
            packets = packets + 1;
            if (rest(head, 32) != 0) bad("a header's BCH");
            for (q = 0; q < 4; q = q + 1) if (rest(part[q], 64) != 0) bad("a part's BCH");
            case (head[7:0])
                8'h02: for (q = 0; q < 4; q = q + 1) if (head[8+q]) begin
                    sounds = sounds + 1;
                    if (head[19:12] != 0) bad("the sound's header");
                    if (q > 0) if (!head[7+q]) bad("a gap in the samples");
                    got = {part[q][47:32], part[q][23:8]};
                    if (part[q][7:0] != 0 | part[q][31:24] != 0) bad("16 bits of 24");
                    if (^{part[q][23:0], part[q][51:48]} | ^{part[q][47:24], part[q][55:52]}) bad("the parity");
                    if (part[q][49:48] != 0 | part[q][53:52] != 0) bad("validity, user bit");
                    if (next < 0) begin for (k = n_sent - 12; k < n_sent; k = k + 1) if (k >= 0) if (sent[k] === got) next = k; if (next < 0) bad("the first sample"); end
                    else begin next = next + 1; if (sent[next] !== got) bad("a sample"); end
                    if (head[20+q]) begin
                        if (block >= 0 & block != 191) bad("a block of 192");
                        if (block == 191) begin
                            if (st_l !== 192'h02_02_10_00_04 | st_r !== 192'h02_02_20_00_04) bad("the channel's bits");
                        end
                        block = 0; st_l = 0; st_r = 0;
                    end else if (block < 0) bad("the first block"); else block = block + 1;
                    st_l[block] = part[q][50]; st_r[block] = part[q][54];
                end else if (part[q] != 0 | head[20+q]) bad("a part without a sample");
                8'h01: begin
                    acrs = acrs + 1;
                    for (q = 1; q < 4; q = q + 1) if (part[q] !== part[0]) bad("the clock's four parts");
                    cts = {part[0][11:8], part[0][23:16], part[0][31:24]}; ideal = 48 * 21133.3 / (2 * half);
                    if ({part[0][35:32], part[0][47:40], part[0][55:48]} != 6144) bad("N");
                    if (cts > ideal + 3 | cts < ideal - 3) begin bad("CTS"); $display("%0d, not %0.1f", cts, ideal); end
                end
                8'h82, 8'h84: begin
                    sum = head[7:0] + head[15:8] + head[23:16];
                    for (q = 0; q < 7; q = q + 1) sum = sum + part[0][8*q +: 8];
                    if (sum != 0 | part[1] != 0 | part[2] != 0 | part[3] != 0) bad("an InfoFrame's sum");
                    if (y_visible) bad("an InfoFrame's place");
                    if (head[7:0] == 8'h82) begin avis = avis + 1;
                        if (head[23:8] != 16'h0D02 | part[0][15:8] != 0 | part[0][31:24] != 8 | part[0][23:16] != ((mode >= 3) ? 8'h28 : 8'h18)
                            | part[0][39:32] != ((mode == 0) ? 1 : (mode == 3) ? 4 : (mode == 4) ? 34 : 0)) bad("the AVI InfoFrame"); end
                    else begin aifs = aifs + 1; if (head[23:8] != 16'h0A01 | part[0][55:8] != 1) bad("the audio InfoFrame"); end
                end
                default: bad("another packet");
            endcase
        end
    endtask
    always @(negedge pix) if (started) begin
        c0 = dut.code[0]; c1 = dut.code[1]; c2 = dut.code[2];
        n0 = nibble(c0); n1 = nibble(c1); n2 = nibble(c2);
        // ---- the syncs wherever they can be seen
        if (control(c0) != 0 & !was[26]) if (control(c0) != {1'b1, was[24], was[25]}) bad("the syncs");
        if (vs_on & !vs_was) begin
            if (frames > 0 & hdmi & (avis != 1 | aifs != 1)) bad("one InfoFrame of each");
            frames = frames + 1; avis = 0; aifs = 0;
        end
        vs_was = vs_on;
        since = since + 1;
        case (state)
            CTL, IEND: begin
                if (was[26]) begin                              // pixels: DVI has nothing before them
                    if (hdmi) bad("pixels without a guard band");
                    state = VIDEO; if (pixel(c0) !== was[7:0] | pixel(c1) !== was[15:8] | pixel(c2) !== was[23:16]) bad("a pixel");
                end else if (state == CTL & control(c0) != 0) begin
                    if (control(c1) == 0 | control(c2) == 0) bad("a control code");
                    ctl = {control(c2) - 3'd4, 2'b00} | (control(c1) & 3);
                    if (ctl == 4'b0000) quiet = quiet + 1;
                    if (ctl != 0 & quiet < 4) bad("a preamble too soon");
                    pre_v = (ctl == 4'b0001) ? pre_v + 1 : 0; pre_i = (ctl == 4'b0101) ? pre_i + 1 : 0;
                    if (ctl != 0 & ctl != 1 & ctl != 5) bad("another preamble");
                end else if (state == CTL) begin
                    if (pre_v == 8) begin
                        if (c0 != 10'b1011001100 | c1 != 10'b0100110011 | c2 != 10'b1011001100) bad("the video guard band");
                        state = VGUARD;
                    end else if (pre_i == 8) begin
                        if (n0 != {3'b111, was[24], was[25]} | c1 != 10'b0100110011 | c2 != 10'b0100110011) bad("the island's guard band");
                        state = IGUARD; hdmi = 1; islands = islands + 1;
                    end else bad("a code out of place");
                    if (quiet < 4) bad("12 ticks of control");
                    quiet = 0; pre_v = 0; pre_i = 0;
                end else begin                                  // IEND: the second guard tick behind an island
                    if (n0 != {3'b111, was[24], was[25]} | c1 != 10'b0100110011 | c2 != 10'b0100110011) bad("the end of an island");
                    state = CTL; quiet = 0;
                end
            end
            VGUARD: begin
                if (c0 != 10'b1011001100 | c1 != 10'b0100110011 | c2 != 10'b1011001100) bad("the video guard band");
                state = VIDEO; hdmi = 1;
            end
            VIDEO: if (was[26]) begin
                if (pixel(c0) !== was[7:0] | pixel(c1) !== was[15:8] | pixel(c2) !== was[23:16]) bad("a pixel");
            end else begin state = CTL; quiet = 1; lines = lines + 1; if (control(c0) == 0 | control(c1) != 4 | control(c2) != 4) bad("no control behind the pixels"); end
            IGUARD: begin
                if (n0 != {3'b111, was[24], was[25]} | c1 != 10'b0100110011 | c2 != 10'b0100110011) bad("the island's guard band");
                state = ISLAND; at = 0;
            end
            ISLAND: if (at % 32 == 0 & at > 0 & c1 == 10'b0100110011 & c2 == 10'b0100110011) begin
                    if (n0 != {3'b111, was[24], was[25]}) bad("the end of an island");
                    state = IEND;
                end else begin
                    if (n0 < 16 | n1 < 16 | n2 < 16) bad("no TERC4 code");
                    if (n0[1:0] != {was[24], was[25]}) bad("the syncs in an island");
                    if (n0[3] != (at != 0)) bad("the island's first tick");
                    head[at % 32] = n0[2];
                    for (j = 0; j < 4; j = j + 1) begin part[j][2 * (at % 32)] = n1[j]; part[j][2 * (at % 32) + 1] = n2[j]; end
                    if (at % 32 == 31) packet;
                    at = at + 1;
                    if (at > 18 * 32) bad("an island without end");
                end
        endcase
        if (was[26] & state != VIDEO) bad("pixels in the wrong place");
    end
    integer     n_on, l_on;
    initial begin
        #2000 reset = 0; #2000 started = 1;
        @(negedge vs_on); if (islands != 0) bad("an island without sound");
        n_on = 0; #1500_000 if (hdmi != 0) bad("HDMI without sound");
        #37_000 on = 1; frames = 0;
        repeat (3) @(posedge vs_on);
        l_on = sounds; if (n_sent - next > 4) bad("samples left behind");
        on = 0; @(posedge vs_on); repeat (200) @(posedge pix); hdmi = 0; islands = 0; packets = packets;
        @(posedge vs_on); if (islands != 0 | hdmi != 0) bad("sound that was switched off");
        if (sounds < 1500 | acrs < 30 | lines < height) bad("too little");
        $display("HDMI, mode %0d: %0d lines, %0d packets, %0d samples, %0d times the clock; %0d wrong", mode, lines, packets, sounds, acrs, wrong);
        $finish;
    end
    initial begin #250_000_000 $display("HDMI, mode %0d: no end; 1 or more wrong", mode); $finish; end
endmodule
