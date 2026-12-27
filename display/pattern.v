// pattern.v: the test picture. A white frame one pixel wide at the very edge, a white line that walks to the right, and bands of 64 lines:
//   0 eight colours   1 red   2 green   3 blue   4 grey (each 0 .. 255, again after 256 pixels)   5 single pixels black and white
//   6 single lines, upright   7 as many white squares as the mode's number + 1. Below line 512 again from band 0.
module pattern (
    input  wire        pix,
    input  wire        reset,
    input  wire [2:0]  mode,
    input  wire [11:0] x, y, width, height,
    input  wire        visible, hsync, vsync,
    output reg  [23:0] rgb,
    output reg         o_visible, o_hsync, o_vsync
);
    reg  [11:0] walk, last_x, last_y;       // where the walking line is
    reg         vsync_was, edge_now, walk_now, vis1, hs1, vs1;
    reg  [23:0] band;
    always @(posedge pix) begin
        vsync_was <= vsync;
        last_x    <= width - 1'b1;
        last_y    <= height - 1'b1;
        if (reset)                    walk <= 12'd0;
        else if (vsync & !vsync_was)  walk <= (walk >= last_x - 12'd4) ? 12'd0 : walk + 12'd4;
        // ---- the first tick
        case (y[8:6])
            3'd0:    band <= {{8{!x[7]}}, {8{!x[8]}}, {8{!x[6]}}};
            3'd1:    band <= {x[7:0], 16'd0};
            3'd2:    band <= {8'd0, x[7:0], 8'd0};
            3'd3:    band <= {16'd0, x[7:0]};
            3'd4:    band <= {3{x[7:0]}};
            3'd5:    band <= {24{x[0] ^ y[0]}};
            3'd6:    band <= {24{x[0]}};
            default: band <= {24{(x[11:6] <= {3'd0, mode}) & !x[5] & !y[5]}};
        endcase
        edge_now <= (x == 12'd0) | (x == last_x) | (y == 12'd0) | (y == last_y);
        walk_now <= (x == walk);
        {vis1, hs1, vs1} <= {visible, hsync, vsync};
        // ---- the second
        rgb <= band | {24{edge_now | walk_now}};
        {o_visible, o_hsync, o_vsync} <= {vis1, hs1, vs1};
    end
endmodule
