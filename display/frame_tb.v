// frame_tb.v: two frames of a mode (+mode=n): raster and test picture. The syncs are measured against the table of video.md as a monitor
// does, every pixel is compared with the picture as pattern.v's first lines describe it. +dump=file writes the second frame (picture.py).
`timescale 1ns/1ps
module frame_tb;
    reg         pix = 0, reset = 1;
    always #5 pix = !pix;
    reg  [2:0]  mode = 0;
    wire [11:0] x, y, width, height;
    wire        visible, hsync, vsync, pv, ph, pvs;
    wire [23:0] rgb;
    raster raster (.pix(pix), .reset(reset), .mode(mode), .x(x), .y(y), .visible(visible), .hsync(hsync), .vsync(vsync), .width(width), .height(height));
    pattern pattern (.pix(pix), .reset(reset), .mode(mode), .x(x), .y(y), .width(width), .height(height), .visible(visible), .hsync(hsync),
        .vsync(vsync), .rgb(rgb), .o_visible(pv), .o_hsync(ph), .o_vsync(pvs));

    integer px = 0, py = 0, wrong = 0, W, HF, HS, HT, H, VF, VS, VT, high, dump = 0;
    task bad(input [8*30-1:0] what); begin wrong = wrong + 1; if (wrong < 20) $display("mode %0d line %0d pixel %0d: %0s   WRONG", mode, py, px, what); end endtask
    integer since_h = 0, h_wide = 0, lines = 0, v_wide = 0, v_at = 0, frame = 0, walk = 0, fall = 0;
    reg     de = 0, de_was = 0, h = 0, h_was = 0, v = 0, v_was = 0, started = 0;
    reg [23:0] want, got;
    reg  [1:0] flush = 0;                   // the picture is two ticks behind the raster
    always @(posedge pix) if (!reset & (flush != 2)) flush <= flush + 1'b1;
    always @(posedge pix) if (flush == 2) begin
        de = pv;
        {v, h} = {pvs, ph} ^ {2{!high}};
        if (de & (h | v)) bad("a sync in the picture");
        // ---- a line and a frame, from sync to sync
        if (started) since_h = since_h + 1;
        if (h & !h_was) begin
            if (started & (since_h != HT)) bad("the length of a line");
            if (de_was) bad("no front porch");
            since_h = 0; h_wide = 0; lines = lines + 1;
            if (v & !v_was) begin
                if (started & (lines != VT)) bad("the lines of a frame");
                if (started & (py != 0)) bad("the lines to see");
                lines = 0; started = 1; frame = frame + 1; v_at = 0;
                walk = (frame * 4) % W;
                if (frame == 2) begin
                    $display("mode %0d: %0d x %0d in %0d x %0d; %0d wrong", mode, W, H, HT, VT, wrong); $finish;
                end
            end
            if (!v & v_was) if (lines != VS) bad("the length of VSYNC");
        end else if (v != v_was) bad("VSYNC not with HSYNC");
        if (h) h_wide = h_wide + 1;
        if (!h & h_was & started & (h_wide != HS)) bad("the length of HSYNC");
        if (de & !de_was & started & (since_h != HT - W - HF)) bad("the back porch");
        if (de & !de_was & (py == 0) & started & (lines != VT - H - VF)) bad("the lines before the picture");
        // ---- the pixels
        if (de) begin
            got = rgb;
            case ((py / 64) % 8)
                0: want = {(px / 128) % 2 ? 8'd0 : 8'hFF, (px / 256) % 2 ? 8'd0 : 8'hFF, (px / 64) % 2 ? 8'd0 : 8'hFF};
                1: want = (px % 256) * 65536;
                2: want = (px % 256) * 256;
                3: want = px % 256;
                4: want = (px % 256) * 65793;
                5: want = (px + py) % 2 ? 24'hFFFFFF : 0;
                6: want = px % 2 ? 24'hFFFFFF : 0;
                default: want = (px / 64 <= mode && px % 64 < 32 && py % 64 < 32) ? 24'hFFFFFF : 0;
            endcase
            if (px == 0 || py == 0 || px == W - 1 || py == H - 1 || px == walk) want = 24'hFFFFFF;
            if (got !== want) bad("another colour");
            if (dump != 0 && frame == 1) $fwrite(dump, "%06x\n", got);
            px = px + 1;
        end else begin
            if (de_was) begin
                if (px != W) bad("the pixels of a line");
                px = 0; py = (py == H - 1) ? 0 : py + 1;
            end
        end
        de_was = de; h_was = h; v_was = v;
    end
    reg [8*80-1:0] name;
    initial begin
        if ($value$plusargs("mode=%d", mode)) ;
        if ($value$plusargs("dump=%s", name)) dump = $fopen(name, "w");
        case (mode)     // visible, front, sync, total
            0: begin W = 640;  HF = 16;  HS = 96;  HT = 800;  H = 480;  VF = 10; VS = 2; VT = 525;  high = 0; end
            1: begin W = 800;  HF = 40;  HS = 128; HT = 1056; H = 600;  VF = 1;  VS = 4; VT = 628;  high = 1; end
            2: begin W = 1024; HF = 24;  HS = 136; HT = 1344; H = 768;  VF = 3;  VS = 6; VT = 806;  high = 0; end
            3: begin W = 1280; HF = 110; HS = 40;  HT = 1650; H = 720;  VF = 5;  VS = 5; VT = 750;  high = 1; end
            4: begin W = 1920; HF = 88;  HS = 44;  HT = 2200; H = 1080; VF = 4;  VS = 5; VT = 1125; high = 1; end
        endcase
        repeat (6) @(posedge pix); #1 reset = 0;
        #100_000_000 $display("mode %0d: no end; 1 or more wrong", mode); $finish;
    end
endmodule
