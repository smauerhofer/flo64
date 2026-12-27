// videofetch.v: reads runs of lines of 32 bytes from the DDR3 into the line buffers, on the DDR3 controller's clock.
//   Three may ask: the graphics (g_) first, as they have the least time, then the sprites (s_), then the text (t_). An order of the graphics or
//   the text is addr, lines (1 or more) and place (where in the buffer). The sprites' is a list of count orders, each addr and lines - 1; row
//   n of the list goes to place {n, line}, and gray says how many rows ever came. All of it stands still when go turns over, until done has
//   turned over, too. The next one begins when everything of the last is here; within the list nobody waits.
module videofetch (
    input  wire         d_clk,
    // ---- the orders, from the pixel clock
    input  wire         g_go,
    input  wire [29:5]  g_addr,
    input  wire [8:0]   g_lines,
    input  wire [8:0]   g_place,
    output reg          g_done,
    input  wire         t_go,
    input  wire [29:5]  t_addr,
    input  wire [6:0]   t_lines,
    input  wire [6:0]   t_place,
    output reg          t_done,
    input  wire         s_go,
    input  wire [5:0]   s_count,
    output reg          s_done,
    output reg  [5:0]   s_gray,
    output reg  [4:0]   s_a,                // the order that is asked for
    input  wire [27:0]  s_order,
    output wire [4:0]   s_b,                // the one after the order whose lines come
    input  wire [2:0]   s_last,
    // ---- the DDR3's port (../ddr3/ddr3.v)
    output reg          v_sel,
    output reg  [29:5]  v_addr,
    input  wire         v_take,
    input  wire         v_valid,
    input  wire [255:0] v_data,
    // ---- the buffers
    output wire         g_we, t_we, s_we,
    output reg  [8:0]   wa,
    output reg  [1:0]   any                 // for each half of the text's buffer: one of its cells has the flag GFX
);
    initial begin g_done = 0; t_done = 0; s_done = 0; s_gray = 0; s_a = 0; v_sel = 0; any = 0; end
    localparam [1:0] GFX = 0, TEXT = 1, SPR = 2;
    reg  [2:0] g = 0, t = 0, s = 0;
    reg  [1:0] who = 0;
    reg        busy = 0, begins = 0, more = 0;
    reg  [29:15] above;                     // the address's upper part + 1: an order has at most 512 lines, so it is needed once at most
    reg  [8:0] ask, get;                    // how many are to be asked for after this one; to come after this one (the sprites: rows)
    reg  [8:0] at /* synthesis syn_preserve = 1 */;     // the same as wa, for the counting here: wa goes to block RAMs far away
    reg        ones = 0;                    // v_addr[14:5] is all ones
    reg  [2:0] row_last;                    // the sprites: the last line of the row that comes
    reg  [5:0] rows = 0;                    // how many ever came
    reg  [4:0] b_next = 0;
    reg  [4:0] s_end = 0;                   // the list's last place
    wire [5:0] rows_1 = rows + 1'b1;
    wire       g_new = (g[2] != g_done), t_new = (t[2] != t_done), s_new = (s[2] != s_done);
    wire       flags = v_data[13] | v_data[45] | v_data[77] | v_data[109] | v_data[141] | v_data[173] | v_data[205] | v_data[237];
    assign     g_we = v_valid & (who == GFX), t_we = v_valid & (who == TEXT), s_we = v_valid & (who == SPR);
    assign     s_b  = b_next;
    always @(posedge d_clk) begin
        g <= {g[1:0], g_go};
        t <= {t[1:0], t_go};
        s <= {s[1:0], s_go};
        above  <= v_addr[29:15] + 1'b1;     // there a tick after v_addr, as v_sel
        ones   <= v_take ? (v_addr[14:5] == 10'h3FE) : (&v_addr[14:5]);
        begins <= 1'b0;
        more   <= 1'b0;
        if (begins) v_sel <= 1'b1;
        if (more) begin                     // the sprites' next order
            begins <= 1'b1; v_addr <= s_order[27:3]; ask <= {6'd0, s_order[2:0]};
        end
        if (!busy) begin
            s_a <= 5'd0; b_next <= 5'd0;
            if (g_new | t_new | s_new) begin
                busy   <= 1'b1; begins <= 1'b1;
                who    <= g_new ? GFX : s_new ? SPR : TEXT;
                v_addr <= g_new ? g_addr : s_new ? s_order[27:3] : t_addr;
                wa     <= g_new ? g_place : s_new ? 9'd0 : {2'd0, t_place};
                at     <= g_new ? g_place : s_new ? 9'd0 : {2'd0, t_place};
                ask    <= g_new ? g_lines - 1'b1 : s_new ? {6'd0, s_order[2:0]} : {2'd0, t_lines} - 1'b1;
                get    <= (g_new ? g_lines : s_new ? {3'd0, s_count} : {2'd0, t_lines}) - 1'b1;
                row_last <= s_last; if (!g_new & s_new) b_next <= 5'd1;
                if (!g_new & !s_new & t_place[5:0] == 6'd0) any[t_place[6]] <= 1'b0;     // a new row
            end
        end else begin
            if (v_take) begin
                v_sel  <= (ask != 9'd0);
                ask    <= ask - 1'b1;
                v_addr[14:5] <= v_addr[14:5] + 1'b1;
                if (ones) v_addr[29:15] <= above;
                if ((who == SPR) & (ask == 9'd0) & (s_a != s_end)) begin s_a <= s_a + 1'b1; more <= 1'b1; end
            end
            if (v_valid) begin
                if (who == SPR) begin
                    wa[2:0] <= at[2:0] + 1'b1;
                    at[2:0] <= at[2:0] + 1'b1;
                    if (at[2:0] == row_last) begin
                        wa <= {1'b0, at[7:3] + 1'b1, 3'd0};
                        at <= {1'b0, at[7:3] + 1'b1, 3'd0};
                        get <= get - 1'b1;
                        row_last <= s_last; b_next <= b_next + 1'b1;
                        rows <= rows_1;
                        if (get == 9'd0) begin busy <= 1'b0; s_done <= !s_done; end
                    end
                end else begin
                    wa  <= at + 1'b1;
                    at  <= at + 1'b1;
                    get <= get - 1'b1;
                    if ((who == TEXT) & flags) any[at[6]] <= 1'b1;
                    if (get == 9'd0) begin
                        busy <= 1'b0;
                        if (who == TEXT) t_done <= !t_done; else g_done <= !g_done;
                    end
                end
            end
        end
        s_gray <= rows ^ (rows >> 1);
        s_end  <= s_count[4:0] - 1'b1;
    end
endmodule
