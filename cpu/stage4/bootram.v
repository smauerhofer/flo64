// bootram.v: the boot RAM of the flo64 computer: 64 KB of block RAM (32 blocks), loaded with
// the FPGA. ../../computer/address-map.md.
//   Port a reads lines of code: a_ready one tick after a_sel.
//   Port b is stage 4's data port (memaccess.v): b_ready one tick after b_sel. A store of less
//   than a cell reads the cell in the first tick and writes it back whole in the second:
//   the block RAM's byte enables are not used.
//   Four banks, one a cell of the line. INIT0 .. INIT3: "" or files for
//   $readmemh, 2048 cells each.
module bootram #(
    parameter INIT0 = "", parameter INIT1 = "", parameter INIT2 = "", parameter INIT3 = ""
) (
    input  wire         clk,
    input  wire         reset,
    input  wire         a_sel,
    input  wire [15:5]  a_addr,
    output wire [255:0] a_rdata,
    output reg          a_ready,
    input  wire         b_sel,
    input  wire         b_we,
    input  wire         b_line,
    input  wire [15:3]  b_addr,
    input  wire [7:0]   b_be,
    input  wire [255:0] b_wdata,
    output wire [255:0] b_rdata,
    output reg          b_ready
);
    always @(posedge clk) begin
        a_ready <= !reset & a_sel & !a_ready;
        b_ready <= !reset & b_sel & !b_ready;
    end
    wire [255:0] mask = b_line ? {256{1'b1}} : {4{{{8{b_be[7]}}, {8{b_be[6]}}, {8{b_be[5]}}, {8{b_be[4]}},
                                                   {8{b_be[3]}}, {8{b_be[2]}}, {8{b_be[1]}}, {8{b_be[0]}}}}};
    wire [255:0] din = (b_wdata & mask) | (b_rdata & ~mask);
    wire         w   = b_sel & b_ready & b_we;
    bootbank #(.INIT(INIT0)) k0 (clk, a_addr, a_rdata[63:0],    w & (b_line | (b_addr[4:3] == 2'd0)), b_addr[15:5], din[63:0],    b_rdata[63:0]);
    bootbank #(.INIT(INIT1)) k1 (clk, a_addr, a_rdata[127:64],  w & (b_line | (b_addr[4:3] == 2'd1)), b_addr[15:5], din[127:64],  b_rdata[127:64]);
    bootbank #(.INIT(INIT2)) k2 (clk, a_addr, a_rdata[191:128], w & (b_line | (b_addr[4:3] == 2'd2)), b_addr[15:5], din[191:128], b_rdata[191:128]);
    bootbank #(.INIT(INIT3)) k3 (clk, a_addr, a_rdata[255:192], w & (b_line | (b_addr[4:3] == 2'd3)), b_addr[15:5], din[255:192], b_rdata[255:192]);
endmodule

module bootbank #(parameter INIT = "") (
    input  wire        clk,
    input  wire [10:0] a_addr,
    output reg  [63:0] a_q,
    input  wire        b_we,
    input  wire [10:0] b_addr,
    input  wire [63:0] b_d,
    output reg  [63:0] b_q
);
    reg [63:0] ram [0:2047] /* synthesis syn_ramstyle = "block_ram" */;
    generate
        if (INIT != "") begin : file
            initial $readmemh(INIT, ram);
        end
`ifdef FLO64_SIM
        else begin : zero                  // (on the chip it is 0 anyway)
            integer i;
            initial for (i = 0; i < 2048; i = i + 1) ram[i] = 64'h0;
        end
`endif
    endgenerate
    always @(posedge clk) a_q <= ram[a_addr];
    always @(posedge clk)
        if (b_we) ram[b_addr] <= b_d;
        else      b_q <= ram[b_addr];
endmodule
