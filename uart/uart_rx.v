// uart_rx.v: the receiver of a serial port (from flo32's uart/uart_rx.v).
//   When the wire falls, it waits half a bit and looks again: back at 1, it was a glitch. Then it
//   looks in the middle of each bit. div is the length of a bit in 1/16 ticks, added up from bit to
//   bit; a new one counts from the next byte on.
module uart_rx (
    input  wire        clk,
    input  wire        reset,
    input  wire [19:0] div,
    input  wire        rx,                  // the wire, not in step with clk
    output reg  [7:0]  data,
    output reg         valid,               // 1 for a tick: data has arrived
    output reg         frame_err,           // 1 for a tick: a byte without its stop bit
    output wire        busy                 // a byte is on its way
);
    reg rx_meta = 1, rx_sync = 1;
    always @(posedge clk) begin rx_meta <= rx; rx_sync <= rx_meta; end

    reg  [3:0]  which;                      // 0 waiting, 1 the start bit, 2 .. 9 the bits, 10 the stop bit
    reg  [15:0] count;                      // ticks before the middle of the bit
    reg  [3:0]  part;
    reg  [19:0] len;                        // div for this byte
    reg  [7:0]  bits;
    wire [20:0] sum = busy ? {1'b0, len} + part : {2'b0, div[19:1]};
    assign busy = (which != 0);
    always @(posedge clk) begin
        valid     <= 0;
        frame_err <= 0;
        if (reset) which <= 0;
        else if (busy ? (count == 0) : !rx_sync) begin
            count <= sum[19:4] - 1'b1;
            part  <= sum[3:0];
            if (!busy) begin which <= 1; len <= div; end
            else if (which == 1) which <= rx_sync ? 4'd0 : 4'd2;
            else if (which != 10) begin bits <= {rx_sync, bits[7:1]}; which <= which + 1'b1; end
            else begin
                which     <= 0;
                data      <= bits;
                valid     <= rx_sync;
                frame_err <= !rx_sync;
            end
        end else if (busy) count <= count - 1'b1;
    end
endmodule
