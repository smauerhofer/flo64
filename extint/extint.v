// extint.v: the interrupt inputs XINT0 .. XINT17, page 7000_C000 (extint.md). 32 bits each, LDRW and STRW only:
//   0x0 PINS    0x4 FILTER    0x8 INVERT
//
//   pin -> two flip-flops -> now (FILTER: only when it differs for 10 ms) -> INVERT -> the interrupt controller
//
// FILTER counts one common tick of 1 ms: at the 11th in a row at which the pin still differs, at least 10 ms and at most 11
// have gone by. As soon as the pin is as before, the count begins anew.
module extint #(
    parameter CLK_HZ = 50_000_000
) (
    input  wire        clk,
    input  wire        reset,
    input  wire        io_sel,
    input  wire        io_we,
    input  wire [1:0]  io_size,
    input  wire [11:0] io_addr,
    input  wire [17:0] io_wdata,
    output reg  [17:0] io_rdata,
    output reg         io_ready,
    input  wire [17:0] pins,
    output wire [17:0] lines                // 1: it asks
);
    localparam MS = CLK_HZ / 1000;
    reg  [17:0] s0, s1, now, filter, invert;
    reg  [16:0] count;
    reg         ms;
    assign      lines = now ^ ~invert;
    wire        good  = io_sel & !io_ready & (io_size == 2'd2) & (io_addr[11:4] == 8'd0) & (io_addr[1:0] == 2'd0);
    always @(posedge clk) begin
        s0    <= pins;
        s1    <= s0;
        ms    <= (count == MS - 1);
        count <= (count == MS - 1) ? 17'd0 : count + 1'b1;
        io_ready <= !reset & io_sel & !io_ready;
        io_rdata <= !good ? 18'd0 : (io_addr[3:2] == 2'd0) ? now : (io_addr[3:2] == 2'd1) ? filter : (io_addr[3:2] == 2'd2) ? invert : 18'd0;
        if (good & io_we & (io_addr[3:2] == 2'd1)) filter <= io_wdata;
        if (good & io_we & (io_addr[3:2] == 2'd2)) invert <= io_wdata;
        if (reset) begin filter <= 18'd0; invert <= 18'd0; count <= 17'd0; ms <= 1'b0; s0 <= ~18'd0; s1 <= ~18'd0; end
    end
    genvar k;
    generate for (k = 0; k < 18; k = k + 1) begin : x
        reg [3:0] lasted;                   // how many ms ticks
        wire      differs = (s1[k] != now[k]);
        wire      enough  = ms & (lasted == 4'd10);
        always @(posedge clk) begin
            lasted <= (!differs | !filter[k]) ? 4'd0 : lasted + {3'd0, ms};
            if (!filter[k] | enough) now[k] <= s1[k];
            if (reset) begin lasted <= 4'd0; now[k] <= 1'b1; end
        end
    end endgenerate
endmodule
