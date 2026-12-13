// bram.v: the block RAM mapped into the address space of the flo64 processor.
//
// flo64: flo32's block RAM, one 32-byte line (256 bits) wide, and 16 KB by default.
//
//   2^BITS bytes (16 KB by default), 256 bits (one 32-byte line) wide, so the fetch
//   stage reads a whole line in one access and can run a program from it, e.g. the
//   boot loader after reset.
//
// The same handshake as the cache: sel, we, be, addr and wdata are held until ready
// is 1. ready comes 1 tick after sel (the block RAM reads at the edge); rline is
// valid in that tick. be has one bit for each byte of the line, bit k for the byte
// at offset k (bits 8k+7..8k).
//
// On the GW2AR a line 256 bits wide takes 8 block RAMs (512 x 32 each, with byte
// enables) at any depth up to 512 lines: 8 KB would take the same 8 blocks, so the
// default is the 16 KB they hold.
// INIT, if not empty, is a $readmemh file loaded with the FPGA: one 256-bit line per
// row, as 64 hex digits.

module bram #(
    parameter BITS = 14,               // 2^BITS bytes
    parameter INIT = ""
) (
    input  wire              clk,
    input  wire              reset,
    input  wire              sel,
    input  wire              we,
    input  wire [31:0]       be,
    input  wire [BITS-1:5]   addr,     // the line
    input  wire [255:0]      wdata,
    output reg  [255:0]      rline,
    output reg               ready
);
    localparam LINES = 1 << (BITS - 5);

    reg [255:0] ram [0:LINES-1];

    integer i;
    initial begin
        // The zero fill is for simulation only: in yosys, a loop that writes the
        // memory before $readmemh in the same initial block throws the file's
        // contents away (flo32: the block RAM came up empty on the board). yosys
        // defines SYNTHESIS; lines the file does not give are 0 on the chip anyway.
`ifndef SYNTHESIS
        for (i = 0; i < LINES; i = i + 1) ram[i] = 256'h0;
`endif
        if (INIT != "") $readmemh(INIT, ram);
    end

    always @(posedge clk) begin
        if (sel & ~ready & we)
            for (i = 0; i < 32; i = i + 1)
                if (be[i]) ram[addr][8*i +: 8] <= wdata[8*i +: 8];
        rline <= ram[addr];
    end

    // ready in the tick after sel, for one tick
    always @(posedge clk)
        if (reset) ready <= 1'b0;
        else       ready <= sel & ~ready;
endmodule
