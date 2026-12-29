// hdmi.v: the picture onto the HDMI socket: three TMDS encoders, and Gowin's serializers and pairs of pins. With the sound (packets.v) it is
//   HDMI, else DVI. The picture goes through 11 ticks of delay, so that packets.v knows before that a line begins.
module hdmi (
    input  wire       pix,
    input  wire       fast,                 // 5 x pix, from the same divider
    input  wire       clear,                // the serializers' reset, which ends while the clocks stand (clocks.v)
    input  wire       reset,                // no signal: all wires stand still
    input  wire [7:0] red, green, blue,
    input  wire       visible, hsync, vsync,
    input  wire [2:0] mode,
    input  wire       sound_on,             // the sound, on the processor's clock (../audio/sound.v)
    input  wire [31:0] sample,
    input  wire       sample_new,
    output wire [3:0] tmds_p,               // 0 blue and the syncs, 1 green, 2 red, 3 the clock
    output wire [3:0] tmds_n
);
    // ---- the delay: written at at, read 10 places behind it into a register
    reg  [26:0] ring [0:15] /* synthesis syn_ramstyle = "distributed_ram" */;
    reg  [3:0]  at = 0;
    reg  [26:0] d = 0;
    reg         was = 0;
    wire [3:0]  back = at - 4'd10;
    always @(posedge pix) begin
        at       <= at + 1'b1;
        ring[at] <= {visible & !reset, hsync, vsync, red, green, blue};
        d        <= ring[back];
        was      <= visible;
    end
    wire        pre_video, pre_island, own;
    wire [9:0]  own0, own1, own2;
    packets packets (.pix(pix), .reset(reset), .mode(mode), .hsync(d[25]), .vsync(d[24]), .soon(visible & !was), .on(sound_on),
        .sample(sample), .sample_new(sample_new), .pre_video(pre_video), .pre_island(pre_island), .own(own), .own0(own0), .own1(own1), .own2(own2));
    wire [9:0] enc [0:2];
    wire [9:0] code [0:3];
    tmds b (.pix(pix), .data(d[7:0]),   .control({d[24], d[25]}), .visible(d[26]), .code(enc[0]));
    tmds g (.pix(pix), .data(d[15:8]),  .control({1'b0, pre_video | pre_island}), .visible(d[26]), .code(enc[1]));
    tmds r (.pix(pix), .data(d[23:16]), .control({1'b0, pre_island}),             .visible(d[26]), .code(enc[2]));
    reg         on = 0;
    always @(posedge pix) on <= !reset;
    assign code[0] = {10{on}} & (own ? own0 : enc[0]);
    assign code[1] = {10{on}} & (own ? own1 : enc[1]);
    assign code[2] = {10{on}} & (own ? own2 : enc[2]);
    assign code[3] = {10{on}} & 10'b0000011111;
    genvar i;
    generate for (i = 0; i < 4; i = i + 1) begin : pair
        wire serial;
        OSER10 ser (.PCLK(pix), .FCLK(fast), .RESET(clear),
            .D0(code[i][0]), .D1(code[i][1]), .D2(code[i][2]), .D3(code[i][3]), .D4(code[i][4]),
            .D5(code[i][5]), .D6(code[i][6]), .D7(code[i][7]), .D8(code[i][8]), .D9(code[i][9]), .Q(serial));
        ELVDS_OBUF pins (.I(serial), .O(tmds_p[i]), .OB(tmds_n[i]));
    end endgenerate
endmodule
