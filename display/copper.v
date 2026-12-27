// copper.v: the copper (video.md, "The copper"): a list of commands in block RAM that writes registers and colours at given lines.
//   It is on the processor's clock and takes 2 ticks for a command: 0 the command comes out of the RAM into cmd, 1 it is done.
//   A colour goes into the palette when the processor leaves its port free, which it does in 3 of 4 ticks. A register goes through a queue
//   of 8 to the pixel clock, where they come out one a tick.
module copper (
    input  wire         clk,
    input  wire         reset,
    // ---- the processor: a store, and what a load reads a tick later (the list) or at once (the registers)
    input  wire         w_reg,              // 100 .. 1FF
    input  wire         w_list,             // 2000 .. 3FFF
    input  wire [12:2]  addr,
    input  wire [31:0]  wdata,
    output wire [31:0]  list_q,
    output reg  [31:0]  reg_q,
    // ---- the picture
    input  wire         stop,               // the vertical blank begins
    input  wire         start,              // the shadows are taken
    input  wire         line_over,          // a visible line is over, and its last pixel has its colour
    output reg          on,
    output reg          irq,
    // ---- the palette
    output reg          pal_w,
    output reg  [7:0]   pal_a,
    output reg  [31:0]  d,
    input  wire         pal_busy,           // not in this tick
    // ---- the registers, on the pixel clock
    output wire         empty,              // (clk) all are taken
    input  wire         pix,
    output reg          p_w,
    output reg  [5:0]   p_reg,
    output reg  [31:0]  p_data
);
    localparam MOVE = 2'd0, WAIT_ = 2'd1, IRQ = 2'd2;
    // ================================================================ the list and the registers
    reg  [9:0]  first = 0, pc = 0;
    wire [31:0] low_q, high_q, c_low, c_high;
    reg         high = 0;
    vram #(.BITS(10), .WIDTH(32)) low_  (clk, w_list & !addr[2], addr[12:3], wdata, low_q,  clk, pc, c_low);
    vram #(.BITS(10), .WIDTH(32)) high_ (clk, w_list &  addr[2], addr[12:3], wdata, high_q, clk, pc, c_high);
    assign      list_q = high ? high_q : low_q;
    always @(posedge clk) begin
        high <= addr[2];
        if (w_reg & (addr[7:2] == 6'd0)) on    <= wdata[0];
        if (w_reg & (addr[7:2] == 6'd1)) first <= wdata[9:0];
        if (reset) begin on <= 1'b0; first <= 10'd0; end
    end
    reg  [9:0]  now = 0;                    // the entry in cmd
    always @(*)
        case (addr[7:2])
            6'd0:    reg_q = {31'd0, on};
            6'd1:    reg_q = {22'd0, first};
            6'd2:    reg_q = {22'd0, now};
            default: reg_q = 32'd0;
        endcase

    // ================================================================ running
    // pc is the entry after now, so the RAM has it ready. After start one tick more
    reg         run = 0, begins = 0, phase = 0, last = 0;
    reg  [31:0] cmd_low;
    reg  [1:0]  what;
    reg  [13:2] where;                      // for WAIT: bits 11..0
    reg  [1:0]  where_low;
    reg  [11:0] passed = 0;                 // visible lines that are over in this frame
    reg         reached;                    // the line of WAIT is over
    wire [11:0] until_ = {where[11:2], where_low};
    wire [5:0]  r = where[7:2];
    wire        to_pal = (where[13:10] == 4'd1);
    wire        to_reg = (where[13:8] == 6'd0) & ((r == 6'd5) | ((r >= 6'd16) & (r <= 6'd24)) | (r[5:3] == 3'd4));
    reg         q_w = 0;                    // into the queue
    reg  [5:0]  q_r;
    wire        full;
    reg         fresh = 0;                  // cmd is new: reached does not count yet
    wire        done = (what == MOVE)  ? !(to_reg & full) & !pal_w :          // (d is still the colour's until it is stored)
                       (what == WAIT_) ? reached & !fresh : 1'b1;
    always @(posedge clk) begin
        irq     <= 1'b0;
        q_w     <= 1'b0;
        fresh   <= 1'b0;
        begins  <= 1'b0;
        reached <= (passed > until_);
        if (pal_w & !pal_busy) pal_w <= 1'b0;
        if (stop) passed <= 12'd0; else if (line_over) passed <= passed + 1'b1;
        if (begins) begin run <= 1'b1; phase <= 1'b0; end
        if (run & !phase) begin
            cmd_low <= c_low; {what, where, where_low} <= {c_high[31:30], c_high[13:0]};
            now     <= pc; last <= (pc == 10'd1023);
            pc      <= pc + 1'b1;
            phase   <= 1'b1; fresh <= 1'b1;
        end
        if (run & phase & done) begin
            phase <= 1'b0;
            if (what == MOVE) begin
                d <= cmd_low;
                if (to_pal) begin pal_w <= 1'b1; pal_a <= where[9:2]; end
                if (to_reg) begin q_w <= 1'b1; q_r <= r; end
            end
            if (what == IRQ) irq <= 1'b1;
            if ((what == 2'd3) | last) run <= 1'b0;
        end
        if (start & on) begin pc <= first; begins <= 1'b1; end
        if (reset | stop | !on) begin run <= 1'b0; begins <= 1'b0; end
        if (reset) pal_w <= 1'b0;
    end

    // ================================================================ the queue
    reg  [37:0] queue [0:7] /* synthesis syn_ramstyle = "distributed_ram" */;
    reg  [3:0]  wp = 0, wg = 0, rp = 0, rg = 0;         // the pointers, and in Gray code, one of them changes a bit at a time
    reg  [3:0]  wg1 = 0, wg2 = 0, rg1 = 0, rg2 = 0;
    wire [3:0]  wp_1 = wp + 1'b1, rp_1 = rp + 1'b1;
    wire [3:0]  taken = {rg2[3], ^rg2[3:2], ^rg2[3:1], ^rg2};
    wire [3:0]  held  = wp - taken;
    assign      full  = q_w | (held >= 4'd7);
    assign      empty = !q_w & (held == 4'd0);
    always @(posedge clk) begin
        rg1 <= rg; rg2 <= rg1;
        if (q_w) begin queue[wp[2:0]] <= {q_r, d}; wp <= wp_1; wg <= wp_1 ^ (wp_1 >> 1); end
    end
    always @(posedge pix) begin
        wg1 <= wg; wg2 <= wg1;
        p_w <= (wg2 != rg);
        {p_reg, p_data} <= queue[rp[2:0]];
        if (wg2 != rg) begin rp <= rp_1; rg <= rp_1 ^ (rp_1 >> 1); end
    end
    initial begin on = 0; irq = 0; pal_w = 0; p_w = 0; end
endmodule
