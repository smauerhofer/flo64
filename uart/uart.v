// uart.v: a serial port of the flo64 computer. The registers, the FIFOs and the interrupt: uart.md.
//
// The device's side of the I/O (cpu/stage4/memaccess.v): io_sel and the rest hold until
// io_ready. The access is done in its first tick; the answer is in registers in the second:
// io_ready, io_rdata, and io_full = 1 if DATA had no room (exception 7). Only accesses of 32
// bits count (io_size = 2).
module uart #(
    parameter CLK_HZ = 50_000_000,
    parameter BAUD   = 115_200              // after reset
) (
    input  wire        clk,
    input  wire        reset,

    input  wire        io_sel,
    input  wire        io_we,
    input  wire [1:0]  io_size,
    input  wire [11:0] io_addr,
    input  wire [31:0] io_wdata,
    output reg  [31:0] io_rdata,
    output reg         io_ready,
    output reg         io_full,

    output wire        irq,

    input  wire        uart_rx,
    output wire        uart_tx
);
    // 16 * CLK_HZ / BAUD, rounded, without a number above 32 bits
    localparam [19:0] DIV_INIT = (CLK_HZ / BAUD) * 16 + ((CLK_HZ % BAUD) * 16 + BAUD / 2) / BAUD;

    // ================================================================ the access
    wire go     = io_sel & !io_ready & (io_size == 2'd2) & (io_addr[11:4] == 8'd0) & (io_addr[1:0] == 2'd0);
    wire data   = go & (io_addr[3:2] == 2'd0);
    wire write  = go & io_we;

    reg  [19:0] div;
    reg         rxie, txie, ovr, ferr, quiet;

    // ================================================================ receiving
    wire [7:0]  rx_byte, rx_head;
    wire        rx_valid, rx_ferr, rx_busy, rx_ready, rx_no_room;
    wire [6:0]  rx_used;
    wire        rx_take = data & !io_we;
    uart_rx receiver (.clk(clk), .reset(reset), .div(div), .rx(uart_rx), .data(rx_byte), .valid(rx_valid),
        .frame_err(rx_ferr), .busy(rx_busy));
    fifo #(.BITS(6)) rx_fifo (.clk(clk), .reset(reset), .put(rx_valid), .data(rx_byte), .take(rx_take),
        .head(rx_head), .ready(rx_ready), .full(rx_no_room), .used(rx_used));

    // quiet: a byte waits, and for 40 bits (40 * div / 16 ticks) no other came
    reg  [21:0] still;
    wire [21:0] pause = {1'b0, div, 1'b0} + {3'd0, div[19:1]};
    always @(posedge clk) begin
        if (reset | !rx_ready | rx_busy) still <= 0;
        else if (still != pause)         still <= still + 1'b1;
        quiet <= !reset & rx_ready & (quiet | (!rx_busy & (still == pause)));
    end

    // ================================================================ sending
    wire [7:0]  tx_head;
    wire        tx_ready, tx_full, tx_busy;
    wire [4:0]  tx_used;
    fifo #(.BITS(4)) tx_fifo (.clk(clk), .reset(reset), .put(data & io_we & !tx_full), .data(io_wdata[7:0]),
        .take(!tx_busy), .head(tx_head), .ready(tx_ready), .full(tx_full), .used(tx_used));
    uart_tx sender (.clk(clk), .reset(reset), .div(div), .send(tx_ready), .data(tx_head), .tx(uart_tx),
        .busy(tx_busy));

    // ================================================================ the registers
    always @(posedge clk) begin
        io_ready <= !reset & io_sel & !io_ready;
        io_full  <= data & io_we & tx_full;
        io_rdata <= 32'd0;
        if (go & !io_we)
            case (io_addr[3:2])
                2'd0:    io_rdata <= rx_ready ? {23'd0, 1'b1, rx_head} : 32'd0;
                2'd1:    io_rdata <= {11'd0, tx_used, 1'b0, rx_used, 2'd0, quiet, ferr, ovr,
                                      !tx_ready & !tx_busy, tx_full, rx_ready};
                2'd2:    io_rdata <= {12'd0, div};
                default: io_rdata <= {30'd0, txie, rxie};
            endcase
        if (reset) begin div <= DIV_INIT; rxie <= 0; txie <= 0; ovr <= 0; ferr <= 0; end
        else begin
            if (write & (io_addr[3:2] == 2'd2)) div <= io_wdata[19:0];
            if (write & (io_addr[3:2] == 2'd3)) {txie, rxie} <= io_wdata[1:0];
            if (write & (io_addr[3:2] == 2'd1)) begin
                if (io_wdata[3]) ovr  <= 0;
                if (io_wdata[4]) ferr <= 0;
            end
            if (rx_valid & rx_no_room & !rx_take) ovr  <= 1;     // wins over a clear
            if (rx_ferr)                          ferr <= 1;
        end
    end
    assign irq = (rxie & (rx_used[6] | rx_used[5] | quiet)) | (txie & !tx_ready);
endmodule
