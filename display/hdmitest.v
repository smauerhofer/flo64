// hdmitest.v: the HDMI output alone, with the test picture (video.md, "Step 1"). S2 goes to the next mode, S1 begins again with mode 0.
//   Once a second a line on the serial port, 115,200 baud: the mode, the measured pixel clock and frames, and whether a monitor is there.
module hdmitest #(
    parameter MS     = 50_000,              // ticks of a millisecond
    parameter SECOND = 1000,                // ms
    parameter DIV    = 6944                 // 115,200 baud, in 1/16 ticks
) (
    input  wire       clk,                  // 50 MHz
    input  wire       s1_n,                 // both low while pressed
    input  wire       s2_n,
    output wire       uart_tx,
    output wire [3:0] tmds_p,
    output wire [3:0] tmds_n,
    output wire       hdmi_psv,             // 1: the resistors from the eight wires to ground
    input  wire       hdmi_hpd
);
    assign hdmi_psv = 1'b1;
    // ================================================================ a millisecond, the buttons
    reg  [15:0] ticks = 0;
    reg         ms = 0;
    reg  [4:0]  quiet = 0;                  // S2 has been released for so many ms
    reg  [2:0]  s1 = 0, s2 = 0, hpd = 0;
    reg  [3:0]  wait1 = 0;
    reg         reset = 1;
    reg  [2:0]  mode = 0;
    always @(posedge clk) begin
        ms    <= (ticks == MS - 1);
        ticks <= (ticks == MS - 1) ? 16'd0 : ticks + 1'b1;
        s1    <= {s1[1:0], s1_n};
        s2    <= {s2[1:0], s2_n};
        hpd   <= {hpd[1:0], hdmi_hpd};
        if (!s1[2])            wait1 <= 4'd0;
        else if (ms & reset)   wait1 <= wait1 + 1'b1;
        reset <= !s1[2] | (reset & (wait1 != 4'd15));
        if (reset)                    quiet <= 5'd0;
        else if (!s2[2])              quiet <= 5'd0;
        else if (ms & !(&quiet))      quiet <= quiet + 1'b1;
        if (reset)                    mode <= 3'd0;
        else if (!s2[2] & (&quiet))   mode <= (mode == 3'd4) ? 3'd0 : mode + 1'b1;
    end

    // ================================================================ the picture
    wire        pix, fast, clear, locked;
    wire [2:0]  pix_mode;
    video_clocks clocks (.clk(clk), .reset(reset), .mode(mode), .pix_mode(pix_mode), .fast(fast), .pix(pix), .clear(clear), .locked(locked));
    reg  [3:0]  off = 4'hF;                 // the reset in the pixel clock; comes at once, goes in step with it
    always @(posedge pix or negedge locked)
        if (!locked) off <= 4'hF; else off <= {off[2:0], 1'b0};
    wire        pix_reset = off[3];
    wire [11:0] x, y, width, height;
    wire        visible, hsync, vsync, p_visible, p_hsync, p_vsync;
    wire [23:0] rgb;
    raster raster (.pix(pix), .reset(pix_reset), .mode(pix_mode), .x(x), .y(y), .visible(visible), .hsync(hsync), .vsync(vsync),
        .width(width), .height(height));
    pattern pattern (.pix(pix), .reset(pix_reset), .mode(pix_mode), .x(x), .y(y), .width(width), .height(height),
        .visible(visible), .hsync(hsync), .vsync(vsync), .rgb(rgb), .o_visible(p_visible), .o_hsync(p_hsync), .o_vsync(p_vsync));
    hdmi hdmi (.pix(pix), .fast(fast), .clear(clear), .reset(pix_reset), .red(rgb[23:16]), .green(rgb[15:8]), .blue(rgb[7:0]),
        .visible(p_visible), .hsync(p_hsync), .vsync(p_vsync),
        .mode(pix_mode), .sound_on(1'b0), .sample(32'd0), .sample_new(1'b0), .tmds_p(tmds_p), .tmds_n(tmds_n));

    // ================================================================ measuring: every 8th pixel in 8 ms makes kHz
    reg  [3:0]  eighth = 0;
    always @(posedge pix) eighth <= eighth + 1'b1;
    reg  [2:0]  e = 0, v = 0;
    reg  [9:0]  second = 0;                 // ms
    reg  [19:0] khz = 0, khz_shown = 0;     // decimal digits
    reg  [7:0]  frames = 0, frames_shown = 0;
    reg         say = 0;
    wire        one = e[2] ^ e[1];
    wire        frame = v[1] & !v[2];
    wire [4:0]  nine = {khz[19:16] == 4'd9, khz[15:12] == 4'd9, khz[11:8] == 4'd9, khz[7:4] == 4'd9, khz[3:0] == 4'd9};
    always @(posedge clk) begin
        e   <= {e[1:0], eighth[3]};
        v   <= {v[1:0], vsync};
        say <= 1'b0;
        if (one) begin
            khz[3:0] <= nine[0] ? 4'd0 : khz[3:0] + 1'b1;
            if (nine[0])     khz[7:4]   <= nine[1] ? 4'd0 : khz[7:4] + 1'b1;
            if (&nine[1:0])  khz[11:8]  <= nine[2] ? 4'd0 : khz[11:8] + 1'b1;
            if (&nine[2:0])  khz[15:12] <= nine[3] ? 4'd0 : khz[15:12] + 1'b1;
            if (&nine[3:0])  khz[19:16] <= khz[19:16] + 1'b1;
        end
        if (frame) begin
            frames[3:0] <= (frames[3:0] == 4'd9) ? 4'd0 : frames[3:0] + 1'b1;
            if (frames[3:0] == 4'd9) frames[7:4] <= frames[7:4] + 1'b1;
        end
        if (ms) begin
            second <= (second == SECOND - 1) ? 10'd0 : second + 1'b1;
            if (second == 10'd0) khz <= 20'd0;
            if (second == 10'd8) khz_shown <= khz;
            if (second == SECOND - 1) begin frames_shown <= frames; frames <= 8'd0; say <= 1'b1; end
        end
    end

    // ================================================================ the line on the serial port
    reg  [5:0]  at = 6'd63;                 // 63: nothing to say
    reg  [8*11-1:0] size;
    reg  [8*46-1:0] line;               // the characters still to go, then CR, LF
    wire        busy;
    always @(posedge clk) begin
        case (pix_mode)
            3'd0:    size <= " 640 x  480";
            3'd1:    size <= " 800 x  600";
            3'd2:    size <= "1024 x  768";
            3'd3:    size <= "1280 x  720";
            default: size <= "1920 x 1080";
        endcase
        if (say) begin
            at   <= 6'd0;
            line <= {"mode ", 5'b00110, pix_mode, "  ", size, "  ", 4'h3, khz_shown[19:16], 4'h3, khz_shown[15:12], 4'h3, khz_shown[11:8],
                     4'h3, khz_shown[7:4], 4'h3, khz_shown[3:0], " kHz  ", 4'h3, frames_shown[7:4], 4'h3, frames_shown[3:0], " Hz ",
                     hpd[2] ? " monitor" : " nothing"};
        end else if ((at != 6'd63) & !busy) begin
            line <= {line[8*45-1:0], (at == 6'd0) ? 8'h0D : 8'h0A};
            at   <= (at == 6'd47) ? 6'd63 : at + 1'b1;
        end
        if (reset) at <= 6'd63;
    end
    uart_tx sender (.clk(clk), .reset(reset), .div(DIV[19:0]), .send(at != 6'd63), .data(line[8*46-1 -: 8]), .tx(uart_tx), .busy(busy));
endmodule
