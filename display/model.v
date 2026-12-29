// model.v: for the simulation of the video unit and the computer, in place of clocks.v and hdmi.v (those: pins_tb.v, tmds_tb.v).
//   The pixel clock begins 5 us after a new mode. A bench may stop it (still = 1) if it does not look at the picture.
`timescale 1ns/1ps
module video_clocks (input wire clk, reset, input wire [2:0] mode, output reg [2:0] pix_mode, output wire fast, output reg pix, output wire clear, output reg locked);
    reg     still = 0;
    real    half = 6.74;
    integer n = 0;
    initial begin pix = 0; locked = 0; pix_mode = 0; end
    assign  fast = 1'b0, clear = !locked;
    always @(posedge clk) begin
        if (reset | (mode != pix_mode)) begin n = 0; locked <= 0; end else if (n < 250) n = n + 1; else locked <= 1;
        pix_mode <= mode;
        half = (mode == 0) ? 19.83 : (mode == 1) ? 12.5 : (mode == 2) ? 7.69 : 6.74;
    end
    always if (locked & !still) #(half) pix = !pix; else @(posedge clk);
endmodule
// the coding and the pins: left out
module hdmi (input wire pix, fast, clear, reset, input wire [7:0] red, green, blue, input wire visible, hsync, vsync,
    input wire [2:0] mode, input wire sound_on, input wire [31:0] sample, input wire sample_new, output wire [3:0] tmds_p, tmds_n);
    assign tmds_p = 4'd0, tmds_n = 4'd0;
endmodule
