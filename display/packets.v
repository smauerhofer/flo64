// packets.v: what HDMI has and DVI has not: the sound, in packets in the blank of each line (video.md, "Step 6"). After flo32's hdmi.v.
//
//   With on = 1:
//   - before each line of pixels a preamble (8 ticks) and a guard band (2). They must come before the pixels, so hdmi.v holds the picture back
//     for 11 ticks, and soon says that a line of pixels has come in at its other end;
//   - in every line an island, counted from the beginning of HSYNC (t), as that is there in the vertical blank, too:
//       t = 1 .. 4     up to 4 samples are taken from the queue       5   what else is to be sent
//           12 .. 19   the preamble     20, 21   a guard band     22 .. 53   a packet     (54 .. 85   a second one)     2 more   a guard band
//     The shortest way from there to the next pixels are the 144 ticks of mode 0.
//   A packet: a header of 3 bytes and four parts of 7, each with a BCH byte behind it; one bit of the header and two of each part a tick.
//     sound          whenever there are samples: up to 4, 16 bits left and right, with IEC 60958's bits beside them
//     clock (ACR)    after every 48 samples: N = 6144 and CTS, the pixel clocks that these 48 took. From that the monitor makes 48 kHz
//     AVI, audio     the InfoFrames, once a frame, from VSYNC's first line on, one a line
//   on is taken at the beginning of VSYNC. Without it all is DVI, as before.
module packets (
    input  wire        pix,
    input  wire        reset,
    input  wire [2:0]  mode,
    input  wire        hsync, vsync,        // of the tick whose codes are asked for
    input  wire        soon,                // 11 ticks before a line's first pixel
    // ---- from the processor's clock
    input  wire        on,
    input  wire [31:0] sample,              // right, left; stands from one change of sample_new to the next
    input  wire        sample_new,
    // ---- for this tick
    output reg         pre_video, pre_island,       // control codes, and these preambles
    output reg         own,                 // the encoders' codes do not count, but these:
    output wire [9:0]  own0, own1, own2
);
    wire        low = (mode == 3'd0) | (mode == 3'd2);      // the syncs are low while on
    // ================================================================ the samples come, and are measured
    reg  [1:0]  on_ = 0;
    reg  [2:0]  new_ = 0;
    reg         hdmi = 0;
    wire        came = new_[2] ^ new_[1];
    reg  [19:0] ticks = 0, cts = 0;
    reg  [5:0]  nth = 0;
    reg         known = 0;                  // since the clock runs one has come
    reg         acr = 0;                    // cts is to be sent
    reg  [7:0]  frame = 0;                  // IEC 60958's: 192 samples are a block
    wire        first = (frame == 8'd0);
    // the bits that go with them, one a sample: consumer, PCM; channel 1, 2; 48 kHz; 16 bits
    localparam [63:0] BITS_L = 64'h02_02_10_00_04, BITS_R = 64'h02_02_20_00_04;
    wire        c_l = (frame[7:6] == 2'd0) & BITS_L[frame[5:0]], c_r = (frame[7:6] == 2'd0) & BITS_R[frame[5:0]];
    reg  [34:0] queue [0:7] /* synthesis syn_ramstyle = "distributed_ram" */;
    reg  [2:0]  q_in = 0, q_out = 0;
    reg  [3:0]  used = 0;
    wire        pop;
    wire        put = came & hdmi & !used[3];
    always @(posedge pix) if (put) queue[q_in] <= {first, c_r, c_l, sample};
    wire        sent_acr;
    always @(posedge pix) begin
        on_   <= {on_[0], on};
        new_  <= {new_[1:0], sample_new};
        ticks <= ticks + 1'b1;
        if (sent_acr) acr <= 1'b0;
        if (came) begin
            known <= 1'b1;
            nth   <= (nth == 6'd47) ? 6'd0 : nth + 1'b1;
            if (nth == 6'd0) begin
                ticks <= 20'd1;
                if (known) begin cts <= ticks; acr <= 1'b1; end
            end
        end
        if (put) begin q_in <= q_in + 1'b1; frame <= (frame == 8'd191) ? 8'd0 : frame + 1'b1; end
        if (pop) q_out <= q_out + 1'b1;
        used <= used + put - pop;
        if (!hdmi) begin q_in <= 0; q_out <= 0; used <= 0; frame <= 0; end
        if (reset) begin known <= 1'b0; nth <= 6'd0; acr <= 1'b0; end
    end

    // ================================================================ where we are
    wire        hs = hsync ^ low, vs = vsync ^ low;
    reg         was_hs = 0, was_vs = 0;
    reg  [6:0]  t = 0;
    reg         avi = 0, aif = 0;           // are to be sent
    reg         two = 0, some = 0;          // the island's packets
    reg  [1:0]  kind = 0;                   // the one that is not sound: 1 clock, 2 AVI, 3 audio InfoFrame
    reg         sound = 0;                  // the first one is
    reg         guard = 0, data = 0;
    wire [1:0]  other = acr ? 2'd1 : avi ? 2'd2 : aif ? 2'd3 : 2'd0;
    wire        pops  = (t >= 7'd1) & (t <= 7'd4);
    reg         popped = 0;                 // one after the other: none behind a gap
    assign      pop   = pops & (used != 4'd0) & hdmi & (popped | (t == 7'd1));
    wire        choose = (t == 7'd5) & hdmi;
    assign      sent_acr = choose & acr;
    always @(posedge pix) begin
        popped <= pop;
        was_hs <= hs;
        was_vs <= vs;
        t      <= (hs & !was_hs) ? 7'd1 : (t == 7'd0) ? 7'd0 : t + 1'b1;   // (ends by itself)
        if (vs & !was_vs) begin hdmi <= on_[1]; {avi, aif} <= 2'b11; end
        if (t == 7'd1) sound <= pop;
        if (choose) begin
            kind <= other;
            some <= sound | (other != 2'd0);
            two  <= sound & (other != 2'd0);
            if (!acr) begin if (avi) avi <= 1'b0; else aif <= 1'b0; end
        end
        // each is 1 in the ticks that begin with the number + 1
        if (t == 7'd11) pre_island <= some;
        if (t == 7'd19) begin pre_island <= 1'b0; guard <= some; end
        if (t == 7'd21) begin guard <= 1'b0; data <= some; end
        if (t == (two ? 7'd85 : 7'd53)) begin data <= 1'b0; guard <= some; end
        if (t == (two ? 7'd87 : 7'd55)) begin guard <= 1'b0; some <= 1'b0; end
        if (reset | !hdmi) begin some <= 1'b0; pre_island <= 1'b0; guard <= 1'b0; data <= 1'b0; end
        if (reset) begin hdmi <= 1'b0; t <= 7'd0; end
    end
    // ---- before the pixels: 1 .. 8 the preamble, 9, 10 the guard band
    reg  [3:0]  v = 0;
    reg         v_guard = 0;
    always @(posedge pix) begin
        v <= (soon & hdmi) ? 4'd1 : (v == 4'd0 | v == 4'd10) ? 4'd0 : v + 1'b1;
        pre_video <= (soon & hdmi) | (pre_video & (v != 4'd8));
        v_guard   <= (v == 4'd8) | (v_guard & (v != 4'd10));
        if (reset) begin v <= 4'd0; pre_video <= 1'b0; v_guard <= 1'b0; end
    end

    // ================================================================ a packet, bit by bit
    // the sound's first one is put together while its samples are taken; the other one in the tick before it begins
    reg  [23:0] h;
    reg  [55:0] part [0:3];
    reg  [7:0]  h_e;
    reg  [7:0]  p_e [0:3];
    wire [4:0]  at = t[4:0] - 5'd22;        // the packet's tick
    function [7:0] bch(input [7:0] e, input b); bch = (e >> 1) ^ ((e[0] ^ b) ? 8'h83 : 8'h00); endfunction
    // one sample: 24 bits left, 24 right, then parity, channel bit, 0, 0 of the right and of the left
    function [55:0] both(input [34:0] s);
        both = {^{s[31:16], s[33]}, s[33], 2'b00, ^{s[15:0], s[32]}, s[32], 2'b00, s[31:16], 8'h00, s[15:0], 8'h00};
    endfunction
    wire [34:0] q = queue[q_out];
    wire        load = hdmi & (((t == 7'd21) & !sound) | ((t == 7'd53) & two));
    // the AVI InfoFrame: RGB, all 256 values, the picture's shape, and the number that CTA-861 has for the mode. The first byte makes the sum 0
    reg  [31:0] shape;
    always @(posedge pix)
        case (mode)                         // number, range, shape, sum
            3'd0:    shape <= {8'd1,  8'h08, 8'h18, 8'h4E};
            3'd3:    shape <= {8'd4,  8'h08, 8'h28, 8'h3B};
            3'd4:    shape <= {8'd34, 8'h08, 8'h28, 8'h1D};
            default: shape <= {8'd0,  8'h08, 8'h18, 8'h4F};
        endcase
    integer i;
    always @(posedge pix) begin
        if (pops) begin
            for (i = 0; i < 4; i = i + 1) if (t[1:0] == ((i + 1) & 3)) begin
                part[i] <= pop ? both(q) : 56'd0;
                h[8+i]  <= pop;
                h[20+i] <= pop & q[34];                         // a block begins
            end
            {h[19:12], h[7:0]} <= {8'h00, 8'h02};
        end
        if (data) begin
            h   <= {1'b0, h[23:1]};
            h_e <= (at < 5'd24) ? bch(h_e, h[0]) : h_e >> 1;
            for (i = 0; i < 4; i = i + 1) begin
                part[i] <= {2'b00, part[i][55:2]};
                p_e[i]  <= (at < 5'd28) ? bch(bch(p_e[i], part[i][0]), part[i][1]) : p_e[i] >> 2;
            end
        end
        if (load) begin
            h <= (kind == 2'd1) ? 24'h00_00_01 : (kind == 2'd2) ? 24'h0D_02_82 : 24'h0A_01_84;
            for (i = 0; i < 4; i = i + 1)
                part[i] <= (kind == 2'd1) ? {8'h00, 8'h18, 8'h00, cts[7:0], cts[15:8], 4'd0, cts[19:16], 8'd0}
                         : (i != 0) ? 56'd0 : (kind == 2'd2) ? {16'd0, shape[31:8], 8'h00, shape[7:0]} : 56'h01_70;
        end
        if ((t == 7'd21) | (t == 7'd53)) begin h_e <= 8'd0; for (i = 0; i < 4; i = i + 1) p_e[i] <= 8'd0; end
    end

    // ================================================================ the codes, two ticks later, as the encoders'
    wire        h_bit = (at < 5'd24) ? h[0] : h_e[0];
    wire [3:0]  even, odd;
    genvar      g;
    generate for (g = 0; g < 4; g = g + 1) begin : bits
        assign even[g] = (at < 5'd28) ? part[g][0] : p_e[g][0];
        assign odd[g]  = (at < 5'd28) ? part[g][1] : p_e[g][1];
    end endgenerate
    reg         own_, video_, data_;
    reg  [3:0]  d0, d1, d2;
    reg  [9:0]  c0, c1, c2;
    function [9:0] terc4(input [3:0] d);
        case (d)
            4'h0: terc4 = 10'b1010011100;    4'h1: terc4 = 10'b1001100011;    4'h2: terc4 = 10'b1011100100;    4'h3: terc4 = 10'b1011100010;
            4'h4: terc4 = 10'b0101110001;    4'h5: terc4 = 10'b0100011110;    4'h6: terc4 = 10'b0110001110;    4'h7: terc4 = 10'b0100111100;
            4'h8: terc4 = 10'b1011001100;    4'h9: terc4 = 10'b0100111001;    4'hA: terc4 = 10'b0110011100;    4'hB: terc4 = 10'b1011000110;
            4'hC: terc4 = 10'b1010001110;    4'hD: terc4 = 10'b1001110001;    4'hE: terc4 = 10'b0101100011;    4'hF: terc4 = 10'b1011000011;
        endcase
    endfunction
    always @(posedge pix) begin
        own_   <= v_guard | guard | data;
        video_ <= v_guard;
        data_  <= data;
        d0     <= data ? {(t != 7'd22), h_bit, vsync, hsync} : {2'b11, vsync, hsync};
        d1     <= even;
        d2     <= odd;
        own    <= own_;
        c0     <= video_ ? 10'b1011001100 : terc4(d0);
        c1     <= data_ ? terc4(d1) : 10'b0100110011;
        c2     <= video_ ? 10'b1011001100 : data_ ? terc4(d2) : 10'b0100110011;
        if (reset) begin own <= 1'b0; own_ <= 1'b0; end
    end
    assign own0 = c0, own1 = c1, own2 = c2;
endmodule
