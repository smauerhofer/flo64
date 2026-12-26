// fifo.v: a queue of 2^BITS bytes (or words of WIDTH bits) in LUT RAM, first in, first out (from flo32's uart/fifo.v).
//   head is the first byte, there at once while ready = 1; take removes it. put while full is
//   ignored, unless take comes in the same tick; take while empty is ignored.
module fifo #(parameter BITS = 4, parameter WIDTH = 8) (
    input  wire          clk,
    input  wire          reset,
    input  wire          put,
    input  wire [WIDTH-1:0] data,
    input  wire          take,
    output wire [WIDTH-1:0] head,
    output wire          ready,
    output wire          full,
    output reg  [BITS:0] used               // how many bytes wait
);
    reg [WIDTH-1:0] bytes [0:(1<<BITS)-1] /* synthesis syn_ramstyle = "distributed_ram" */;
    reg [BITS-1:0] in, out;
    assign ready = (used != 0);
    assign full  = used[BITS];
    assign head  = bytes[out];
    wire   do_take = take & ready;
    wire   do_put  = put & (!full | do_take);
    always @(posedge clk) if (do_put) bytes[in] <= data;
    always @(posedge clk)
        if (reset) begin in <= 0; out <= 0; used <= 0; end
        else begin
            if (do_put)  in  <= in + 1'b1;
            if (do_take) out <= out + 1'b1;
            if (do_put & !do_take) used <= used + 1'b1;
            if (do_take & !do_put) used <= used - 1'b1;
        end
endmodule
