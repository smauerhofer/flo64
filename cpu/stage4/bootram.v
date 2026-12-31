// bootram.v: the boot RAM of the flo64 computer: 16 KB of block RAM (8 blocks), loaded with
// the FPGA. ../../computer/address-map.md.
//   A block RAM has 16 bits a port, so 8 of them give half a line a tick: the first half
//   (bytes 0 .. 15), then the second.
//   Port a reads lines of code: a_ready two ticks after a_sel.
//   Port b is stage 4's data port (memaccess.v). A load brings the whole line, b_ready two ticks
//   after b_sel. A store takes one tick: of a line, its first half goes in the first tick, the second
//   with b_ready; of a cell or less, the cell is read in the first tick and written back whole with
//   b_ready: the block RAM's byte enables are not used.
//   All of an access stands still from its sel until its ready.
//   Two banks, the even and the odd cells. INIT0, INIT1: "" or files for $readmemh, 1024 cells each.
module bootram #(
    parameter INIT0 = "", parameter INIT1 = ""
) (
    input  wire         clk,
    input  wire         reset,
    input  wire         a_sel,
    input  wire [13:5]  a_addr,
    output wire [255:0] a_rdata,
    output reg          a_ready,
    input  wire         b_sel,
    input  wire         b_we,
    input  wire         b_line,
    input  wire [13:3]  b_addr,
    input  wire [7:0]   b_be,
    input  wire [255:0] b_wdata,
    output wire [255:0] b_rdata,
    output reg          b_ready
);
    reg          a_second, b_second;               // the second half is being read
    reg  [127:0] a_first, b_first;
    wire [127:0] a_q, b_q;
    always @(posedge clk) begin
        a_second <= !reset & a_sel & !a_second & !a_ready;
        a_ready  <= !reset & a_sel & a_second;
        b_second <= !reset & b_sel & !b_we & !b_second & !b_ready;
        b_ready  <= !reset & b_sel & !b_ready & (b_we | b_second);
        if (a_second) a_first <= a_q;
        if (b_second) b_first <= b_q;
    end
    assign a_rdata = {a_q, a_first};
    assign b_rdata = {b_q, b_first};

    wire         b_half = !b_we ? b_second : b_line ? b_ready : b_addr[4];
    wire [63:0]  bits   = {{8{b_be[7]}}, {8{b_be[6]}}, {8{b_be[5]}}, {8{b_be[4]}}, {8{b_be[3]}}, {8{b_be[2]}}, {8{b_be[1]}}, {8{b_be[0]}}};
    wire [127:0] mask   = b_line ? {128{1'b1}} : {2{bits}};
    wire [127:0] half   = b_half ? b_wdata[255:128] : b_wdata[127:0];
    wire [127:0] din    = (half & mask) | (b_q & ~mask);
    wire         w      = b_sel & b_we & (b_line | b_ready);
    bootbank #(.INIT(INIT0)) k0 (clk, {a_addr, a_second}, a_q[63:0],   w & (b_line | !b_addr[3]), {b_addr[13:5], b_half}, din[63:0],   b_q[63:0]);
    bootbank #(.INIT(INIT1)) k1 (clk, {a_addr, a_second}, a_q[127:64], w & (b_line |  b_addr[3]), {b_addr[13:5], b_half}, din[127:64], b_q[127:64]);
endmodule

module bootbank #(parameter INIT = "") (
    input  wire        clk,
    input  wire [9:0]  a_addr,
    output reg  [63:0] a_q,
    input  wire        b_we,
    input  wire [9:0]  b_addr,
    input  wire [63:0] b_d,
    output reg  [63:0] b_q
);
    reg [63:0] ram [0:1023] /* synthesis syn_ramstyle = "block_ram" */;
    generate
        if (INIT != "") begin : file
            initial $readmemh(INIT, ram);
        end
`ifdef FLO64_SIM
        else begin : zero                  // (on the chip it is 0 anyway)
            integer i;
            initial for (i = 0; i < 1024; i = i + 1) ram[i] = 64'h0;
        end
`endif
    endgenerate
    always @(posedge clk) a_q <= ram[a_addr];
    always @(posedge clk)
        if (b_we) ram[b_addr] <= b_d;
        else      b_q <= ram[b_addr];
endmodule
