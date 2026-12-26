// spi.v: an SPI master of the flo64 computer: the microSD card, the SPI buses, the flash. spi.md.
//
// The device's side of the I/O as in ../uart/uart.v: io_sel and the rest hold until io_ready; io_full = 1 with it if
// there was no room (exception 7). DATA, DATA32 and DATA64 move a byte a tick between the FIFOs and the bus, so
// they take 3, 6 and 10 ticks; all others take 2.
//
// One bit has two halves of DIV + 1 ticks. MOSI changes at its start. SCLK differs from CPOL in the second half
// (CPHA = 0) or in the first (CPHA = 1). MISO is taken at the very end of the bit, a whole period after the device
// got the edge to send it: that leaves the wires and the device the most time.
module spi #(
    parameter CLK_HZ = 50_000_000,
    parameter DEVS   = 8                    // 1: no DEV, only a chip select
) (
    input  wire        clk,
    input  wire        reset,

    input  wire        io_sel,
    input  wire        io_we,
    input  wire [1:0]  io_size,
    input  wire [11:0] io_addr,
    input  wire [63:0] io_wdata,
    output reg  [63:0] io_rdata,
    output reg         io_ready,
    output reg         io_full,

    output wire        irq,

    output reg         sclk,
    output reg         mosi,
    input  wire        miso,
    output reg         cs_n,                // the 74HC138's enable, or the one device's chip select
    output reg  [2:0]  dev                  // the 74HC138's address
);
    localparam [15:0] DIV_INIT = (CLK_HZ + 799_999) / 800_000 - 1;        // 400 kHz at most

    // ================================================================ the access
    reg         moving;                     // bytes go between the bus and a FIFO
    reg         run;                        // a byte is going out
    wire        first = io_sel & !io_ready & !moving;                     // its first tick
    wire        w32   = first & (io_size == 2'd2) & (io_addr[11:6] == 6'd0) & (io_addr[1:0] == 2'd0);
    wire        w64   = first & (io_size == 2'd3) & (io_addr == 12'h008);
    wire [3:0]  reg_  = io_addr[5:2];
    wire        data  = (w32 & (reg_ == 4'd0 | reg_ == 4'd1)) | w64;
    wire [3:0]  n     = (io_size == 2'd3) ? 4'd8 : io_addr[2] ? 4'd4 : 4'd1;
    wire        ctrl_ = w32 & io_we & ((reg_ == 4'd5) | (reg_ == 4'd6) | (reg_ == 4'd7));      // CTRL, DIV, READ
    reg  [2:0]  k, last;

    // ================================================================ the FIFOs
    wire [7:0]  tx_head, rx_head;
    wire        tx_ready, rx_ready, tx_no_room, rx_no_room, tx_take, rx_put;
    wire [4:0]  tx_used, rx_used;
    reg  [7:0]  rx;
    reg         miso_q;
    fifo #(.BITS(4)) tx_fifo (.clk(clk), .reset(reset), .put(moving & io_we), .data(io_wdata[{k, 3'd0} +: 8]), .take(tx_take),
        .head(tx_head), .ready(tx_ready), .full(tx_no_room), .used(tx_used));
    fifo #(.BITS(4)) rx_fifo (.clk(clk), .reset(reset), .put(rx_put), .data({rx[6:0], miso_q}), .take(moving & !io_we),
        .head(rx_head), .ready(rx_ready), .full(rx_no_room), .used(rx_used));
    wire        room   = {1'b0, tx_used} + {2'd0, n} <= 6'd16;
    wire        enough = rx_used >= {1'b0, n};

    // ================================================================ the registers
    reg         cs, cpha, cpol, rxoff, rxie, doneie, done;
    reg  [2:0]  want;                       // DEV
    reg  [15:0] div, left;                  // left: of READ
    wire        rx8  = rx_used[4] | rx_used[3];
    wire        busy, idle;                 // idle: no byte is under way or waits
    reg         was;
    assign      irq  = (rxie & rx8) | (doneie & done);
    always @(posedge clk) begin
        io_ready <= 1'b0;
        io_full  <= 1'b0;
        if (first) begin
            io_ready <= !(data & (io_we ? room : enough));
            io_full  <= io_we & ((data & !room) | (ctrl_ & busy));
            io_rdata <= 64'd0;
            moving   <= data & (io_we ? room : enough);
            k        <= 3'd0;
            last     <= n[2:0] - 3'd1;
            if (w32 & !io_we)
                case (reg_)
                    4'd4: io_rdata[31:0] <= {11'd0, tx_used, 3'd0, rx_used, 3'd0, rx8, done, busy, tx_no_room, rx_ready};
                    4'd5: io_rdata[31:0] <= {25'd0, rxoff, cpol, cpha, cs, want};
                    4'd6: io_rdata[31:0] <= {16'd0, div};
                    4'd7: io_rdata[31:0] <= {16'd0, left};
                    4'd8: io_rdata[31:0] <= {30'd0, doneie, rxie};
                    default: ;
                endcase
        end
        if (moving) begin
            if (!io_we) io_rdata[{k, 3'd0} +: 8] <= rx_head;
            if (!io_we & (last == 3'd0)) io_rdata[8] <= 1'b1;             // DATA: VALID
            k <= k + 1'b1;
            if (k == last) begin moving <= 1'b0; io_ready <= 1'b1; end
        end
        if (ctrl_ & !busy)
            case (reg_[1:0])
                2'd1:    begin {rxoff, cpol, cpha, cs} <= io_wdata[6:3]; want <= (DEVS == 1) ? 3'd0 : io_wdata[2:0]; end
                2'd2:    div <= io_wdata[15:0];
                default: ;
            endcase
        if (w32 & io_we & (reg_ == 4'd8)) {doneie, rxie} <= io_wdata[1:0];
        was  <= !idle;
        done <= (was & idle) | (done & !(w32 & io_we & (reg_ == 4'd4) & io_wdata[3]));          // the end wins
        if (reset) begin
            io_ready <= 1'b0; io_full <= 1'b0; moving <= 1'b0; {rxoff, cpol, cpha, cs} <= 4'd0; want <= 3'd0;
            div <= DIV_INIT; {doneie, rxie} <= 2'd0; done <= 1'b0; was <= 1'b0;
        end
    end

    // ================================================================ the chip select
    // One step at a time, half an SCLK period between two: the enable off, the address, the enable on. SCLK's
    // level at rest (CPOL) counts as a step, too. Bytes wait until all is settled.
    reg  [15:0] pause;
    wire        still   = (pause == 16'd0);
    wire        off     = !cs_n & (!cs | (dev != want));
    wire        move    = cs_n & (dev != want);
    wire        on      = cs_n & cs & (dev == want);
    wire        level   = !run & (sclk != cpol);
    wire        settled = still & !off & !move & !on & !level;
    always @(posedge clk) begin
        if (!still) pause <= pause - 1'b1;
        else if (off | level | move | on) begin
            pause <= div;
            if (off) cs_n <= 1'b1;
            else if (!level) begin
                if (move) dev <= want; else cs_n <= 1'b0;
            end
        end
        if (reset) begin pause <= 16'd0; cs_n <= 1'b1; dev <= 3'd0; end
    end

    // ================================================================ the bytes
    reg         half, take, take_last;
    reg  [2:0]  bit_;
    reg  [15:0] count;
    reg  [6:0]  tx;
    wire        end_half = run & (count == 16'd0);
    wire        end_byte = end_half & half & (bit_ == 3'd7);
    // room for the byte that starts, and for one that is just coming in
    wire        rx_ok    = rxoff | !(rx_no_room | ((&rx_used[3:0]) & (end_byte | take_last)));
    wire        start    = (tx_ready | (left != 16'd0)) & rx_ok & settled & (!run | end_byte);
    wire [7:0]  byte_    = tx_ready ? tx_head : 8'hFF;                    // the send FIFO first, then READ
    assign      tx_take  = start;
    assign      rx_put   = take_last & !rxoff;
    assign      idle     = !run & !tx_ready & (left == 16'd0) & !take_last;
    assign      busy     = !idle | !settled;
    always @(posedge clk) begin
        miso_q    <= miso;
        take      <= end_half & half;
        take_last <= end_byte;
        if (take) rx <= {rx[6:0], miso_q};
        count <= (start | end_half) ? div : count - 1'b1;
        if (end_half) begin
            half <= !half;
            if (half) begin bit_ <= bit_ + 1'b1; tx <= {tx[5:0], 1'b1}; mosi <= tx[6]; end
        end
        if (end_byte) begin run <= 1'b0; mosi <= 1'b1; end
        if (start) begin
            run <= 1'b1; half <= 1'b0; bit_ <= 3'd0; {mosi, tx} <= byte_;
        end
        if (start)                           sclk <= cpha ^ cpol;
        else if (end_byte | (!run & still))  sclk <= cpol;
        else if (end_half)                   sclk <= (half ? cpha : !cpha) ^ cpol;
        if (ctrl_ & !busy & (reg_ == 4'd7)) left <= io_wdata[15:0];
        else if (start & !tx_ready) left <= left - 1'b1;
        if (reset) begin run <= 1'b0; half <= 1'b0; take <= 1'b0; take_last <= 1'b0; left <= 16'd0; sclk <= 1'b0; mosi <= 1'b1; end
    end
endmodule
