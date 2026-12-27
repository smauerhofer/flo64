// vram.v: the video unit's block RAMs, each with one side on the processor's clock (or the DDR3 controller's) and one on the pixel clock.
//   What is read in the tick in which the same place is written may be anything: a wrong dot for a moment, no more.

// a RAM with two sides: a reads and writes, b reads. INIT: a file for $readmemh, or ""
module vram #(parameter BITS = 8, parameter WIDTH = 32, parameter INIT = "") (
    input  wire             a_clk,
    input  wire             a_we,
    input  wire [BITS-1:0]  a_addr,
    input  wire [WIDTH-1:0] a_d,
    output reg  [WIDTH-1:0] a_q,
    input  wire             b_clk,
    input  wire [BITS-1:0]  b_addr,
    output reg  [WIDTH-1:0] b_q
);
    reg [WIDTH-1:0] ram [0:(1 << BITS)-1] /* synthesis syn_ramstyle = "block_ram" */;
    generate if (INIT != "") begin : file initial $readmemh(INIT, ram); end endgenerate
    always @(posedge a_clk)
        if (a_we) ram[a_addr] <= a_d;
        else      a_q <= ram[a_addr];
    always @(posedge b_clk) b_q <= ram[b_addr];
endmodule

// a line buffer: 2 ** BITS lines of 32 bytes, written and read whole
module linebuffer #(parameter BITS = 7) (
    input  wire         w_clk,
    input  wire         we,
    input  wire [BITS-1:0] wa,
    input  wire [255:0] d,
    input  wire         r_clk,
    input  wire [BITS-1:0] ra,
    output reg  [255:0] q
);
    reg [255:0] ram [0:(1 << BITS)-1] /* synthesis syn_ramstyle = "block_ram" */;
`ifdef FLO64_SIM
    integer i;
    initial for (i = 0; i < (1 << BITS); i = i + 1) ram[i] = {8{32'h5A5A_A5A5}};
`endif
    always @(posedge w_clk) if (we) ram[wa] <= d;
    always @(posedge r_clk) q <= ram[ra];
endmodule
