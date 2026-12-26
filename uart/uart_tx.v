// uart_tx.v: the sender of a serial port: a start bit 0, eight bits, the lowest first, a stop bit 1.
//   send = 1 while busy = 0 starts a byte; busy is 1 from the next tick to the end of the stop bit.
//   div is the length of a bit in 1/16 ticks. What is left of a tick is added to the next bit, so
//   a byte takes 10 * div / 16 ticks, to a tick.
module uart_tx (
    input  wire        clk,
    input  wire        reset,
    input  wire [19:0] div,
    input  wire        send,
    input  wire [7:0]  data,
    output wire        tx,
    output wire        busy
);
    reg  [9:0]  bits;                       // still to go; the one on the wire is bit 0
    reg  [3:0]  left;
    reg  [15:0] count;                      // ticks before the next bit
    reg  [3:0]  part;                       // sixteenths of a tick not used yet
    wire [20:0] sum = {1'b0, div} + (busy ? part : 4'd0);
    assign tx   = bits[0];
    assign busy = (left != 0);
    always @(posedge clk)
        if (reset) begin bits <= 10'h3FF; left <= 0; count <= 0; part <= 0; end
        else if (busy ? (count == 0) : send) begin
            bits  <= busy ? {1'b1, bits[9:1]} : {1'b1, data, 1'b0};
            left  <= busy ? left - 1'b1 : 4'd10;
            count <= sum[19:4] - 1'b1;
            part  <= sum[3:0];
        end else if (busy) count <= count - 1'b1;
endmodule
