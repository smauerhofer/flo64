// rmii_tx.v: sending, on the PHY's REF_CLK (net.md). After flo32's net/rmii_tx.v.
//   7 x 55, D5, the frame, zeros up to 60 bytes, the FCS, then nothing for 12 bytes. Full duplex only: nobody listens for collisions.
//   go and done count frames, and are Gray codes on their way: while they differ there is one to send, in the buffer that done names.
module rmii_tx (
    input  wire        clk,                 // REF_CLK
    input  wire        reset,               // done stays where it is
    input  wire        speed100,
    input  wire [2:0]  go_gray,             // from the processor's clock
    output reg  [2:0]  done_gray,
    output wire [1:0]  buffer,
    input  wire [10:0] length,              // of the frame in that buffer: written before go counted
    output wire [7:0]  at,                  // a cell of it; there a tick later
    input  wire [63:0] cell_,
    output reg         tx_en,
    output reg  [1:0]  txd
);
    initial begin done_gray = 0; tx_en = 0; txd = 0; end
    reg  [2:0]  go1 = 0, go2 = 0, done = 0;
    always @(posedge clk) begin go1 <= go_gray; go2 <= go1; done_gray <= done ^ (done >> 1); end
    wire        waits = (go2 != (done ^ (done >> 1)));
    assign      buffer = done[1:0];

    reg  [3:0]  div = 0;
    wire        tick = speed100 | (div == 4'd9);
    always @(posedge clk) div <= tick ? 4'd0 : div + 1'b1;

    localparam [2:0] IDLE = 0, PRE = 1, DATA = 2, FCS = 3, GAP = 4;
    reg  [2:0]  st = IDLE;
    reg  [1:0]  pair = 0;
    reg  [7:0]  now = 0;                    // the byte that goes out
    reg  [31:0] crc = 0;                    // in FCS: what is left of it
    reg  [5:0]  left = 0;                   // bytes behind this one; in DATA: up to 60
    reg  [10:0] more = 0, pos = 0;          // the frame's bytes that are not yet taken; where the next one is
    assign      at = pos[10:3];
    wire [7:0]  next = (more != 11'd0) ? cell_[8 * pos[2:0] +: 8] : 8'd0;
    wire [31:0] crc_next;
    crc32 fcs (.crc(crc), .d(now[1:0]), .next(crc_next));
    always @(posedge clk) begin
        if (tick) begin
            tx_en <= (st == PRE) | (st == DATA) | (st == FCS);
            txd   <= (st == FCS) ? ~crc[1:0] : (st == PRE | st == DATA) ? now[1:0] : 2'b00;
            now   <= now >> 2;
            pair  <= pair + 1'b1;
            if (st == DATA) crc <= crc_next;
            if (st == FCS)  crc <= crc >> 2;
            if (st == IDLE) begin
                pair <= 2'd0; more <= length; pos <= 11'd2; crc <= 32'hFFFF_FFFF; now <= 8'h55; left <= 6'd7;
                if (waits) st <= PRE;
            end else if (pair == 2'd3) begin
                if (left != 6'd0) left <= left - 1'b1;
                case (st)
                    PRE:
                        if (left != 6'd0) now <= (left == 6'd1) ? 8'hD5 : 8'h55;
                        else begin st <= DATA; left <= 6'd59; end
                    DATA: if ((left == 6'd0) & (more == 11'd0)) begin st <= FCS; left <= 6'd3; end
                    FCS:  if (left == 6'd0) begin st <= GAP; left <= 6'd11; end
                    default: if (left == 6'd0) begin st <= IDLE; done <= done + 1'b1; end
                endcase
                if (((st == PRE) & (left == 6'd0)) | ((st == DATA) & ((left != 6'd0) | (more != 11'd0)))) begin
                    now <= next;
                    if (more != 11'd0) begin more <= more - 1'b1; pos <= pos + 1'b1; end
                end
            end
        end
        if (reset) begin st <= IDLE; tx_en <= 1'b0; txd <= 2'b00; done <= done; end
    end
endmodule
