// phy_model.v: as much of a LAN8720 module as the computer's test program needs: the clock, the registers on MDIO, and the loopback of
// register 0, bit 14: what is sent comes back. present = 0: no module. (The unit's own bench, eth_tb.v, has its own PHY.)
`timescale 1ns/1ps
module phy_model #(parameter ADDRESS = 1) (output reg ref_clk, output reg crs_dv, output reg [1:0] rxd, input wire tx_en, input wire [1:0] txd, input wire mdc, inout wire mdio);
    reg         present = 1, drive = 0, bit_ = 1;
    integer     frames = 0;
    assign      mdio = drive ? bit_ : 1'bz;
    initial begin ref_clk = 0; crs_dv = 0; rxd = 0; #1 if (present) forever #9.97 ref_clk = !ref_clk; end
    reg  [15:0] regs [0:31];
    integer     i;
    initial begin for (i = 0; i < 32; i = i + 1) regs[i] = 0; regs[0] = 16'h3100; regs[1] = 16'h782D; regs[2] = 16'h0007; regs[3] = 16'hC0F1; regs[31] = 16'h1058; end
    reg  [2:0]  late [0:7];
    initial for (i = 0; i < 8; i = i + 1) late[i] = 0;
    always @(posedge ref_clk) begin
        late[0] <= {tx_en, txd} & {3{regs[0][14]}};
        for (i = 1; i < 8; i = i + 1) late[i] <= late[i-1];
        {crs_dv, rxd} <= #4 late[7];
        if (late[7][2] & !late[6][2]) frames = frames + 1;
    end
    reg  [31:0] ones = 0;
    reg  [31:0] in = 0;
    integer     n = 0;                      // bits of the access so far; 0: the preamble
    reg         reads = 0, us = 0;
    reg  [4:0]  which = 0;
    always @(posedge mdc) if (present) begin
        ones <= {ones[30:0], mdio !== 1'b0};
        in   <= {in[30:0], mdio !== 1'b0};
        if (n == 0) begin if (&ones & mdio === 1'b0) n <= 1; end
        else n <= (n == 31) ? 0 : n + 1;
        if (n == 13) begin                  // the 14th bit: in holds 01, the operation, the address and 4 of the register's 5 bits
            reads <= (in[10:9] == 2'b10); us <= (in[8:4] == ADDRESS); which <= {in[3:0], mdio !== 1'b0};
        end
        if (n == 14 & reads & us) begin drive <= #250 1; bit_ <= #250 0; end
        if (n >= 15 & n < 31) bit_ <= #250 regs[which][30 - n];
        if (n == 31) drive <= #250 0;
        if (n == 31) begin ones <= 0; if (us & !reads) regs[which] <= {in[14:0], mdio !== 1'b0}; end
    end
endmodule
