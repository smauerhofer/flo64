// board.v: the board's registers (board.md). So far VERSION, CLK_HZ, BUTTONS and LED; the others read
// as 0. S1 is always the reset (top.v).
module board #(
    parameter [31:0] VERSION = 32'h0,
    parameter        CLK_HZ  = 50_000_000
) (
    input  wire        clk,
    input  wire        reset,
    input  wire        io_sel,
    input  wire        io_we,
    input  wire [1:0]  io_size,
    input  wire [11:0] io_addr,
    input  wire        io_led,              // bit 0 of what is written
    output reg  [31:0] io_rdata,
    output reg         io_ready,
    output reg         led,                 // 1: the green LED is on
    input  wire [1:0]  buttons              // S2, S1: 1 while pressed, not in step with clk
);
    localparam [31:0] CLOCK = CLK_HZ;
    reg [1:0] b0, b1;
    always @(posedge clk) begin
        b0 <= buttons; b1 <= b0;
        if (io_sel & !io_ready & io_we & (io_size == 2'd2) & (io_addr == 12'h014)) led <= io_led;
        if (reset) led <= 1'b0;
        io_ready <= !reset & io_sel & !io_ready;
        io_rdata <= (io_size != 2'd2)    ? 32'd0 :
                    (io_addr == 12'h000) ? VERSION :
                    (io_addr == 12'h004) ? CLOCK :
                    (io_addr == 12'h008) ? {30'd0, b1} :
                    (io_addr == 12'h014) ? {31'd0, led} : 32'd0;
    end
endmodule
