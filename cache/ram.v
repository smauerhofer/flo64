// ram.v: a block RAM of 512 places with a port to read and one to write, for the caches. What is read in
// the tick in which the same place is written is not defined: dcache.v and icache.v never use it.
module cacheram #(parameter WIDTH = 64) (
    input  wire             clk,
    input  wire [8:0]       ra,
    output reg  [WIDTH-1:0] q,
    input  wire             we,
    input  wire [8:0]       wa,
    input  wire [WIDTH-1:0] d
);
    reg [WIDTH-1:0] ram [0:511] /* synthesis syn_ramstyle = "block_ram" */;
`ifdef FLO64_SIM
    integer i;
    initial for (i = 0; i < 512; i = i + 1) ram[i] = {WIDTH{1'b0}};
`endif
    always @(posedge clk) begin
        if (we) ram[wa] <= d;
        q <= ram[ra];
`ifdef FLO64_SIM
        if (we & (ra == wa)) q <= {WIDTH{1'bx}};
`endif
    end
endmodule
