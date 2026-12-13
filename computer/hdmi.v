// hdmi.v: the picture as HDMI, with the sound in it; or as DVI, as before.
// flo64: flo32's hdmi.v, unchanged.
//
//   The three TMDS encoders (the book's tmds.v) make the codes of the pixels and of
//   the control periods. With hdmi_on (the sound's CTRL.HDMI, ../audio/audio.v) this
//   adds what HDMI has and DVI does not:
//
//   - before each line of pixels a video preamble (8 pixels of control codes with
//     CTL0 = 1) and a video guard band (2 fixed codes);
//   - in the horizontal blank of every line a data island: a preamble (CTL0 = CTL2 = 1),
//     a guard band, one or two packets of 32 pixels, a guard band. Its characters are
//     TERC4 codes, 4 bits each: on channel 0 HSYNC, VSYNC, a bit of the packet's
//     header and a 0 in the island's first pixel; on channels 1 and 2 two bits of each
//     of the packet's four subpackets.
//
//   A packet: a header of 3 bytes and 4 subpackets of 7 bytes, each with a BCH byte
//   (x^8 + x^7 + x^6 + 1), the bits sent the lowest first. The packets sent:
//
//     audio sample    every line that has samples: up to 4, stereo (left and right),
//                     16 bits in the top of 24, IEC 60958 with its channel status
//                     (48 kHz, 16 bits, channel 1 left, 2 right)
//     clock (ACR)     every 32nd line (984 a second): N = 6144, CTS = 25,200, so the
//                     sink makes 128 * 48 kHz from the 25.2 MHz pixel clock
//     AVI InfoFrame   line 500 of each frame: RGB, full range, 4:3, VIC 1 (640 x 480)
//     audio InfoFrame line 502: PCM, 2 channels
//
//   The line, in pixels of the picture as it comes out (9 behind the raster: x - 9):
//     0 .. 639     pixels
//     640 .. 651   control                    (640 .. 643: the samples are taken,
//                                              644: the packets chosen)
//     652 .. 659   data island preamble
//     660 .. 661   guard band
//     662 ..       1 or 2 packets (32 each)
//     then         guard band (2), control (at least 62)
//     790 .. 797   video preamble             (when the next line has pixels)
//     798 .. 799   video guard band
//
//   The samples: hdmi.v toggles tick 48,000 times a second (every 525 pixels: 25.2 MHz
//   / 48 kHz exactly); audio.v makes a stereo sample for each (right in bits 31..16,
//   left in 15..0) and toggles sample_new with it.
//   They wait here in a queue of 8 until their line's blank. hdmi_on is taken at the
//   start of the vertical blank, so a frame is all HDMI or all DVI.
//
//   Without hdmi_on the codes are exactly the book's: DVI.
//
//   Small on purpose (the chip is nearly full): the position along the line is a
//   counter of its own and the stretches of the line are flags set and cleared at
//   fixed pixels (equality, no comparators); a sample's channel status bits and its
//   block-start flag are worked out when it arrives and wait with it in the queue; a
//   packet goes out of shift registers, its BCH bytes made bit by bit as it goes.

module hdmi #(
    parameter DELAY = 9                 // the video unit's delay behind the raster
) (
    input  wire        clk,             // the pixel clock, 25.2 MHz
    input  wire [9:0]  x,               // the raster (not delayed)
    input  wire [9:0]  y,
    input  wire [7:0]  red,             // the picture, DELAY ticks behind the raster
    input  wire [7:0]  green,
    input  wire [7:0]  blue,
    input  wire        visible,
    input  wire        hsync,
    input  wire        vsync,

    // ---- the sound (../audio/audio.v, on the processor's clock)
    input  wire        hdmi_on,         // CTRL.HDMI
    output reg         tick = 0,        // toggles: a sample is due
    input  wire [31:0] sample,          // right 31..16, left 15..0
    input  wire        sample_new,      // toggles with each new sample

    output wire [9:0]  code_blue,       // channel 0
    output wire [9:0]  code_green,      // channel 1
    output wire [9:0]  code_red         // channel 2
);
    // ================================================================ where we are
    // px, py: the pixel of the picture as it comes out (the raster DELAY ticks back):
    // px is 0 when x is DELAY, and counts on through the wrap.
    reg [9:0] px = 0, py = 0;
    always @(posedge clk) begin
        if (x == DELAY - 1) begin
            px <= 10'd0;
            py <= y;
        end else
            px <= px + 10'd1;
    end

    // ================================================================ HDMI or DVI
    reg [1:0] on_sync = 2'b00;
    reg       mode    = 1'b0;           // 1: HDMI
    always @(posedge clk) begin
        on_sync <= {on_sync[0], hdmi_on};
        if (px == 10'd0 && py == 10'd480)
            mode <= on_sync[1];
    end

    // ================================================================ the stretches of the line
    // Each flag is 1 while px is in its stretch: set in the tick before its first
    // pixel, cleared in the tick before the pixel after it.
    localparam T_NONE = 3'd0, T_AUDIO = 3'd1, T_ACR = 3'd2, T_AVI = 3'd3, T_AIF = 3'd4;

    reg  [1:0] packets = 0;             // this line's island: 0, 1 or 2 packets
    wire [9:0] data_last  = packets[1] ? 10'd725 : 10'd693;  // its last packet pixel
    wire [9:0] trail_last = packets[1] ? 10'd727 : 10'd695;  // its last guard pixel

    reg f_take = 0, f_choose = 0, f_ipre = 0, f_ilead = 0, f_data = 0, f_itrail = 0;
    reg f_first = 0, f_load0 = 0, f_load1 = 0, f_vpre = 0, f_vguard = 0;
    reg next_has_pixels = 0;            // the next line has pixels: the video preamble
    always @(posedge clk) begin
        if (px == 10'd639) f_take <= 1'b1; else if (px == 10'd643) f_take <= 1'b0;
        f_choose <= (px == 10'd643);
        if (px == 10'd651) f_ipre <= 1'b1; else if (px == 10'd659) f_ipre <= 1'b0;
        if (px == 10'd659) f_ilead <= 1'b1; else if (px == 10'd661) f_ilead <= 1'b0;
        f_load0  <= (px == 10'd660);
        f_first  <= (px == 10'd661);
        if (px == 10'd661) f_data <= 1'b1; else if (px == data_last) f_data <= 1'b0;
        f_load1  <= (px == 10'd692);
        if (px == data_last) f_itrail <= 1'b1;
        else if (px == trail_last) f_itrail <= 1'b0;
        if (px == 10'd789) f_vpre <= 1'b1; else if (px == 10'd797) f_vpre <= 1'b0;
        if (px == 10'd797) f_vguard <= 1'b1; else if (px == 10'd799) f_vguard <= 1'b0;
        if (px == 10'd0) next_has_pixels <= (py == 10'd524) | (py < 10'd479);
    end

    // ================================================================ the samples
    reg [9:0] tick_count = 0;
    always @(posedge clk) begin
        if (tick_count == 10'd524) begin
            tick_count <= 0;
            tick       <= ~tick;
        end else
            tick_count <= tick_count + 10'd1;
    end

    // The channel status: bit f of the block for frame f (the rest 0)
    //   byte 0  $04  consumer, PCM, no copyright asserted, no pre-emphasis
    //   byte 2  $10  left: channel 1; $20 right: channel 2
    //   byte 3  $02  48 kHz
    //   byte 4  $02  16 bits (of at most 20)
    localparam [63:0] STATUS_L = 64'h02_02_10_00_04;
    localparam [63:0] STATUS_R = 64'h02_02_20_00_04;

    // The queue: 8 samples, each with its frame's bits: {B, C right, C left, sample}.
    // frame: the frame (0 .. 191) of the next sample put in.
    reg  [2:0]  new_sync = 3'b000;
    wire        arrived  = new_sync[2] ^ new_sync[1];
    reg  [34:0] queue [0:7];
    reg  [2:0]  q_in = 0, q_out = 0;
    reg  [3:0]  used = 0;
    reg  [7:0]  frame = 0;

    // this line's samples, taken one a tick in 640 .. 643 (while there are any)
    reg  [34:0] smp [0:3];
    reg  [3:0]  present = 0;
    wire [1:0]  k    = px[1:0];         // 640 .. 643: 0 .. 3
    wire        pop  = mode & f_take & (used != 4'd0) & (k == 2'd0 | present[k - 2'd1]);
    wire        put  = arrived & mode & (used != 4'd8);

    wire        c_l  = (frame[7:6] == 2'b00) & STATUS_L[frame[5:0]];
    wire        c_r  = (frame[7:6] == 2'b00) & STATUS_R[frame[5:0]];

    always @(posedge clk) begin
        new_sync <= {new_sync[1:0], sample_new};
        if (!mode) begin
            q_in  <= 0;
            q_out <= 0;
            used  <= 0;
            frame <= 0;
        end else begin
            if (put) begin
                queue[q_in] <= {frame == 8'd0, c_r, c_l, sample};
                q_in        <= q_in + 3'd1;
                frame       <= (frame == 8'd191) ? 8'd0 : frame + 8'd1;
            end
            if (pop)
                q_out <= q_out + 3'd1;
            used <= used + put - pop;
        end
        if (f_take) begin
            smp[k]     <= queue[q_out];
            present[k] <= pop;
        end
    end

    // ================================================================ the packets
    // chosen at 644 for the line's island
    reg  [2:0] type0 = T_NONE, type1 = T_NONE;
    wire [2:0] other = (py[4:0] == 5'd0) ? T_ACR :
                       (py == 10'd500)   ? T_AVI :
                       (py == 10'd502)   ? T_AIF : T_NONE;
    always @(posedge clk) begin
        if (f_choose) begin
            if (!mode) begin
                type0   <= T_NONE;
                type1   <= T_NONE;
                packets <= 0;
            end else if (present[0]) begin
                type0   <= T_AUDIO;
                type1   <= other;
                packets <= (other == T_NONE) ? 2'd1 : 2'd2;
            end else begin
                type0   <= other;
                type1   <= T_NONE;
                packets <= (other == T_NONE) ? 2'd0 : 2'd1;
            end
        end
    end

    // one subpacket of the audio packet: s = {B, C right, C left, right, left}
    function [55:0] audio_sub(input [34:0] s, input here);
        reg pl, pr;
        begin
            pl = ^s[15:0]  ^ s[32];     // even parity over sample, V, U, C
            pr = ^s[31:16] ^ s[33];
            audio_sub = here ? {pr, s[33], 2'b00, pl, s[32], 2'b00,
                                s[31:16], 8'h00, s[15:0], 8'h00} : 56'd0;
        end
    endfunction

    // ACR: SB0 0, SB1..3 CTS, SB4..6 N, each big-endian (the highest byte first)
    localparam [19:0] CTS = 20'd25200, N = 20'd6144;
    localparam [55:0] ACR_SUB = {N[7:0], N[15:8], 4'd0, N[19:16],
                                 CTS[7:0], CTS[15:8], 4'd0, CTS[19:16], 8'd0};
    // AVI InfoFrame: type $82, version 2, 13 bytes. PB0 the checksum ($4E: the sum of
    // HB0..HB2 and all PB is 0), PB1 $00 RGB, PB2 $18 4:3, PB3 $08 full range, PB4 1
    localparam [55:0] AVI_SUB0 = {8'h00, 8'h00, 8'h01, 8'h08, 8'h18, 8'h00, 8'h4E};
    // audio InfoFrame: type $84, version 1, 10 bytes. PB0 the checksum ($70), PB1 $01:
    // 2 channels, the rest from the stream
    localparam [55:0] AIF_SUB0 = {8'h00, 8'h00, 8'h00, 8'h00, 8'h00, 8'h01, 8'h70};

    // ================================================================ the packet, bit by bit
    // A packet is loaded into shift registers in the tick before its first pixel (661
    // for the first, 693 for the second) and goes out from the lowest bits: each
    // pixel one bit of the header and two of each subpacket. The BCH bytes are made
    // as the bits go out (an LFSR each) and follow them: the header's in pixels
    // 24 .. 31, the subpackets' in 28 .. 31.
    wire       load0 = f_load0 & mode;
    wire       load1 = f_load1 & mode;
    wire [2:0] ltype = load0 ? type0 : type1;

    // the packet of ltype: header (HB2, HB1, HB0) and the four subpackets
    reg [23:0] l_hdr;
    reg [55:0] l_s0, l_s1, l_s2, l_s3;
    always @* begin
        l_hdr = 24'd0;
        l_s0  = 56'd0;
        l_s1  = 56'd0;
        l_s2  = 56'd0;
        l_s3  = 56'd0;
        case (ltype)
            T_AUDIO: begin
                // HB1: layout 0, the samples present; HB2: B (a block starts), flat 0
                l_hdr = {smp[3][34] & present[3], smp[2][34] & present[2],
                         smp[1][34] & present[1], smp[0][34] & present[0],
                         4'b0000, 4'b0000, present, 8'h02};
                l_s0  = audio_sub(smp[0], present[0]);
                l_s1  = audio_sub(smp[1], present[1]);
                l_s2  = audio_sub(smp[2], present[2]);
                l_s3  = audio_sub(smp[3], present[3]);
            end
            T_ACR: begin
                l_hdr = 24'h00_00_01;
                l_s0  = ACR_SUB;
                l_s1  = ACR_SUB;
                l_s2  = ACR_SUB;
                l_s3  = ACR_SUB;
            end
            T_AVI: begin
                l_hdr = 24'h0D_02_82;
                l_s0  = AVI_SUB0;
            end
            T_AIF: begin
                l_hdr = 24'h0A_01_84;
                l_s0  = AIF_SUB0;
            end
            default: ;
        endcase
    end

    // BCH: one bit into the ECC byte (x^8 + x^7 + x^6 + 1, the bits the lowest first)
    function [7:0] bch(input [7:0] e, input b);
        bch = (e >> 1) ^ ((e[0] ^ b) ? 8'b1000_0011 : 8'd0);
    endfunction

    reg [23:0] h_sr = 0;                // the header's bits still to go
    reg [55:0] s_sr [0:3];              // the subpackets'
    reg [7:0]  h_ecc = 0;
    reg [7:0]  s_ecc [0:3];
    reg [4:0]  bit_n = 0;               // the pixel of the packet: 0 .. 31

    wire       h_data = (bit_n < 5'd24);
    wire       s_data = (bit_n < 5'd28);
    wire       h_bit  = h_data ? h_sr[0] : h_ecc[0];
    wire [3:0] s_even, s_odd;           // the two bits of each subpacket this pixel
    genvar g;
    generate
        for (g = 0; g < 4; g = g + 1) begin : sub
            assign s_even[g] = s_data ? s_sr[g][0] : s_ecc[g][0];
            assign s_odd[g]  = s_data ? s_sr[g][1] : s_ecc[g][1];
        end
    endgenerate

    integer j;
    always @(posedge clk) begin
        if (load0 | load1) begin
            h_sr    <= l_hdr;
            s_sr[0] <= l_s0;
            s_sr[1] <= l_s1;
            s_sr[2] <= l_s2;
            s_sr[3] <= l_s3;
            h_ecc   <= 8'd0;
            for (j = 0; j < 4; j = j + 1)
                s_ecc[j] <= 8'd0;
            bit_n   <= 5'd0;
        end else begin
            bit_n <= bit_n + 5'd1;
            if (h_data) begin
                h_sr  <= h_sr >> 1;
                h_ecc <= bch(h_ecc, h_sr[0]);
            end else
                h_ecc <= h_ecc >> 1;
            for (j = 0; j < 4; j = j + 1)
                if (s_data) begin
                    s_sr[j]  <= s_sr[j] >> 2;
                    s_ecc[j] <= bch(bch(s_ecc[j], s_sr[j][0]), s_sr[j][1]);
                end else
                    s_ecc[j] <= s_ecc[j] >> 2;
        end
    end

    wire island    = mode & (packets != 2'd0);
    wire isl_pre   = island & f_ipre;
    wire isl_guard = island & (f_ilead | f_itrail);
    wire isl_data  = island & f_data;
    wire vid_pre   = mode & next_has_pixels & f_vpre;
    wire vid_guard = mode & next_has_pixels & f_vguard;
    wire first     = f_first;
    wire [3:0] d0 = {~first, h_bit, vsync, hsync};
    wire [3:0] d1 = s_even;
    wire [3:0] d2 = s_odd;

    // TERC4: 4 bits in 10, bit 0 sent first
    function [9:0] terc4(input [3:0] d);
        case (d)
            4'h0: terc4 = 10'b1010011100;
            4'h1: terc4 = 10'b1001100011;
            4'h2: terc4 = 10'b1011100100;
            4'h3: terc4 = 10'b1011100010;
            4'h4: terc4 = 10'b0101110001;
            4'h5: terc4 = 10'b0100011110;
            4'h6: terc4 = 10'b0110001110;
            4'h7: terc4 = 10'b0100111100;
            4'h8: terc4 = 10'b1011001100;
            4'h9: terc4 = 10'b0100111001;
            4'hA: terc4 = 10'b0110011100;
            4'hB: terc4 = 10'b1011000110;
            4'hC: terc4 = 10'b1010001110;
            4'hD: terc4 = 10'b1001110001;
            4'hE: terc4 = 10'b0101100011;
            4'hF: terc4 = 10'b1011000011;
        endcase
    endfunction

    // ================================================================ the codes
    // The preambles are control codes: the encoders make them, from CTL0..CTL3.
    wire [1:0] ctl_green = (vid_pre | isl_pre) ? 2'b01 : 2'b00;  // CTL1, CTL0
    wire [1:0] ctl_red   = isl_pre             ? 2'b01 : 2'b00;  // CTL3, CTL2

    wire [9:0] enc_blue, enc_green, enc_red;

    tmds blue_encoder (
        .clk(clk), .data(blue), .control({vsync, hsync}), .visible(visible),
        .code(enc_blue)
    );
    tmds green_encoder (
        .clk(clk), .data(green), .control(ctl_green), .visible(visible),
        .code(enc_green)
    );
    tmds red_encoder (
        .clk(clk), .data(red), .control(ctl_red), .visible(visible),
        .code(enc_red)
    );

    // The guard bands and the island's TERC4 codes take the encoders' place, in the
    // same tick (the encoders' codes are registers too).
    reg       own = 1'b0;
    reg [9:0] own_blue = 0, own_green = 0, own_red = 0;
    always @(posedge clk) begin
        own <= vid_guard | isl_guard | isl_data;
        if (vid_guard) begin
            own_blue  <= 10'b1011001100;
            own_green <= 10'b0100110011;
            own_red   <= 10'b1011001100;
        end else if (isl_guard) begin
            own_blue  <= terc4({2'b11, vsync, hsync});
            own_green <= 10'b0100110011;
            own_red   <= 10'b0100110011;
        end else begin
            own_blue  <= terc4(d0);
            own_green <= terc4(d1);
            own_red   <= terc4(d2);
        end
    end

    assign code_blue  = own ? own_blue  : enc_blue;
    assign code_green = own ? own_green : enc_green;
    assign code_red   = own ? own_red   : enc_red;
endmodule
