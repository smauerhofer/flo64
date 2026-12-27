// raster.v: the timing of the five output modes (video.md, "Output modes"), on the pixel clock. mode changes only in reset.
//   After a reset it begins with the vertical blank, so that the registers are taken before the first picture.
//   A line begins with its visible pixels, a frame with its first visible line. All outputs belong to the same tick.
//   VSYNC changes together with the beginning of HSYNC, as VESA and CEA have it.
module raster (
    input  wire        pix,
    input  wire        reset,
    input  wire [2:0]  mode,
    output reg  [11:0] x,                   // counts on through the blank
    output reg  [11:0] y,
    output reg         visible,
    output wire        y_visible,           // a visible line, for all of its ticks
    output wire        y_last,              // the last line of the frame
    output reg         hsync,               // as they go out: low while on in modes 0 and 2
    output reg         vsync,
    output wire [11:0] width,
    output wire [11:0] height
);
    // the last tick of each part: visible, front porch, sync, back porch (= the line, the frame)
    reg  [11:0] h_vis, h_front, h_sync, h_last, v_vis, v_front, v_sync, v_last;
    reg         high;
    always @(posedge pix)
        case (mode)
            3'd0: begin {h_vis, h_front, h_sync, h_last} <= {12'd639,  12'd655,  12'd751,  12'd799};
                        {v_vis, v_front, v_sync, v_last} <= {12'd479,  12'd489,  12'd491,  12'd524};  high <= 1'b0; end
            3'd1: begin {h_vis, h_front, h_sync, h_last} <= {12'd799,  12'd839,  12'd967,  12'd1055};
                        {v_vis, v_front, v_sync, v_last} <= {12'd599,  12'd600,  12'd604,  12'd627};  high <= 1'b1; end
            3'd2: begin {h_vis, h_front, h_sync, h_last} <= {12'd1023, 12'd1047, 12'd1183, 12'd1343};
                        {v_vis, v_front, v_sync, v_last} <= {12'd767,  12'd770,  12'd776,  12'd805};  high <= 1'b0; end
            3'd3: begin {h_vis, h_front, h_sync, h_last} <= {12'd1279, 12'd1389, 12'd1429, 12'd1649};
                        {v_vis, v_front, v_sync, v_last} <= {12'd719,  12'd724,  12'd729,  12'd749};  high <= 1'b1; end
            default: begin {h_vis, h_front, h_sync, h_last} <= {12'd1919, 12'd2007, 12'd2051, 12'd2199};
                        {v_vis, v_front, v_sync, v_last} <= {12'd1079, 12'd1083, 12'd1088, 12'd1124}; high <= 1'b1; end
        endcase
    assign width  = h_vis + 1'b1;
    assign height = v_vis + 1'b1;

    reg  h_end, v_end, h_on, v_on;          // the last tick of the line; the last line
    reg  x_vis, y_vis;
    wire x_front = (x == h_front);
    always @(posedge pix)
        if (reset) begin
            x <= h_vis; y <= v_vis; h_end <= 1'b0; v_end <= 1'b0;        // the end of the last visible line
            x_vis <= 1'b0; y_vis <= 1'b0; h_on <= 1'b0; v_on <= 1'b0;
        end else begin
            x     <= h_end ? 12'd0 : x + 1'b1;
            h_end <= (x == h_last - 12'd1);
            if (h_end) begin
                y     <= v_end ? 12'd0 : y + 1'b1;
                y_vis <= v_end | (y_vis & (y != v_vis));
            end
            v_end <= (y == v_last);         // (a line has ticks enough)
            x_vis <= h_end | (x_vis & (x != h_vis));
            if (x_front) begin
                h_on <= 1'b1;
                v_on <= (y == v_front) | (v_on & (y != v_sync));
            end else if (x == h_sync) h_on <= 1'b0;
        end
    assign y_visible = y_vis;
    assign y_last    = v_end;
    always @(*) begin
        visible = x_vis & y_vis;
        hsync   = h_on ^ !high;
        vsync   = v_on ^ !high;
    end
endmodule
