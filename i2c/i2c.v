// i2c.v: an I2C master of the flo64 computer. i2c.md. After flo32's rtc/i2c.v, with FIFOs and with devices that stretch SCL.
//
// The device's side of the I/O as in ../uart/uart.v: the access is done in its first tick, the answer comes in the second;
// io_full = 1 with it: not done (exception 7).
//
// Everything on the bus goes in quarters of DIV ticks: a bit sets SDA in quarter 0, lets SCL go in 1 and pulls it low
// in 3; SDA is read at the end of 1. Quarter 1 begins to count when SCL is really high, so a device can hold it low.
//   START: SDA high, SCL high, SDA low, SCL low.      STOP: SCL and SDA low, SCL high, SDA high, a pause.
module i2c #(
    parameter CLK_HZ   = 50_000_000,
    parameter DIV_INIT = (CLK_HZ + 399_999) / 400_000,      // 100 kHz
    parameter TIMEOUT  = CLK_HZ / 40                        // 25 ms, below 2^22 ticks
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

    output reg         scl_low,             // 1: pull the line low, 0: let it go
    output reg         sda_low,
    input  wire        scl_in,              // the pins
    input  wire        sda_in
);
    // ================================================================ the access
    wire        first = io_sel & !io_ready;
    wire        w32   = first & (io_size == 2'd2) & (io_addr[11:5] == 7'd0) & (io_addr[1:0] == 2'd0);
    wire [2:0]  reg_  = io_addr[4:2];
    wire        cmd   = w32 & io_we & (reg_ == 3'd0);
    wire        data  = w32 & !io_we & (reg_ == 3'd1);
    wire        flags = w32 & io_we & (reg_ == 3'd2);
    wire        ctrl  = w32 & io_we & (reg_ == 3'd3);
    wire        div_  = w32 & io_we & (reg_ == 3'd4);
    wire        clear = ctrl & io_wdata[8];

    // ================================================================ the FIFOs
    wire [12:0] c;                          // the next command: STOP, NACK, READ, XFER, START, the byte
    wire [7:0]  rx_head;
    wire        c_ready, c_full, rx_ready, rx_full;
    wire [4:0]  c_used, rx_used;
    reg  [8:0]  in;                         // what came in, the acknowledge last
    wire        c_take, rx_put;
    fifo #(.BITS(4), .WIDTH(13)) commands (.clk(clk), .reset(reset | clear), .put(cmd & !c_full), .data(io_wdata[12:0]),
        .take(c_take), .head(c), .ready(c_ready), .full(c_full), .used(c_used));
    fifo #(.BITS(4)) received (.clk(clk), .reset(reset | clear), .put(rx_put), .data(in[8:1]),
        .take(data), .head(rx_head), .ready(rx_ready), .full(rx_full), .used(rx_used));

    // ================================================================ the bus
    localparam IDLE = 3'd0, START = 3'd1, BITS = 3'd2, STOP = 3'd3;
    localparam SKIP = 3'd4;                 // after a NAK: commands go away up to the next STOP
    localparam FREE = 3'd5;                 // CLEAR: nine clocks
    reg  [2:0]  state;
    reg  [1:0]  q;                          // the quarter
    reg  [15:0] div, count;
    reg  [3:0]  n;                          // the bit, 8: the acknowledge
    reg  [8:0]  out;                        // the bits to send, out[8] now
    reg         xfer, read, stop;           // the command that runs
    reg         ours;                       // from START to STOP
    reg         held;                       // SCL is let go and not high yet
    reg  [21:0] waited;
    reg  [1:0]  scl, sda;                   // the pins, on clk
    always @(posedge clk) begin scl <= {scl[0], scl_in}; sda <= {sda[0], sda_in}; end

    wire        runs   = (state == START) | (state == BITS) | (state == STOP) | (state == FREE);
    wire        end_q  = runs & !held & (count <= 16'd1);
    wire        end_n  = end_q & (q == 2'd3);                      // of a bit, a START, a STOP
    wire        end_b  = end_n & (state == BITS) & (n == 4'd8);    // of a byte
    wire        no_ack = end_b & !read & in[0];
    wire        stuck  = end_q & (state == START) & (q == 2'd1) & !sda[1];        // somebody holds SDA: no START is possible
    wire        late   = runs & held & !scl[1] & (waited == TIMEOUT);
    wire        gives_up = late & (state == STOP | state == FREE);
    wire        failed = no_ack | stuck | (late & !gives_up);
    wire        over   = (end_n & (state == STOP)) | gives_up;
    assign      c_take = c_ready & ((state == SKIP) | ((state == IDLE) & !(c[9] & c[10] & rx_full)));
    assign      rx_put = end_b & read;
    wire        busy   = (state != IDLE) | c_ready | ours;

    // where it goes on, always with quarter 0
    reg         go;
    reg  [2:0]  to;
    always @* begin
        go = 1'b1;
        to = IDLE;
        if (over)                         to = IDLE;
        else if (failed)                  to = stop ? STOP : SKIP;
        else if (state == IDLE & c_take)  to = c[8] ? START : c[9] ? BITS : c[12] ? STOP : IDLE;
        else if (state == SKIP & c_take)  to = c[12] ? STOP : SKIP;
        else if (end_n)
            case (state)
                START:   to = xfer ? BITS : stop ? STOP : IDLE;
                BITS:    to = (n != 4'd8) ? BITS : stop ? STOP : IDLE;
                default: to = (n != 4'd8) ? FREE : STOP;
            endcase
        else begin go = 1'b0; to = state; end
    end
    wire [8:0]  out_next = (state == IDLE) ? (c[10] ? {8'hFF, c[11]} : {c[7:0], 1'b1}) :
                           (end_n & (state == BITS)) ? {out[7:0], 1'b1} : out;
    always @(posedge clk) begin
        out    <= out_next;
        count  <= (go | end_q | held) ? div : count - 1'b1;
        waited <= held ? waited + 1'b1 : 22'd0;
        if (held & scl[1]) held <= 1'b0;
        if (state == IDLE & c_take) begin {stop, read, xfer} <= {c[12], c[10], c[9]}; n <= 4'd0; end
        if (end_n) n <= n + 1'b1;
        if (end_q & (q == 2'd1)) in <= {in[7:0], sda[1]};
        if (go) begin
            state <= to;
            q     <= 2'd0;
            held  <= 1'b0;
            case (to)
                START:   begin ours <= 1'b1; sda_low <= 1'b0; n <= 4'd0; end
                BITS:    begin ours <= 1'b1; scl_low <= 1'b1; sda_low <= !out_next[8]; if (state != BITS) n <= 4'd0; end
                STOP:    begin ours <= 1'b1; scl_low <= 1'b1; sda_low <= 1'b1; end
                default: ;
            endcase
            if (over) begin ours <= 1'b0; scl_low <= 1'b0; sda_low <= 1'b0; end
        end else if (end_q) begin
            q <= q + 1'b1;
            case (q)
                2'd0: begin scl_low <= 1'b0; held <= 1'b1; end
                2'd1: if (state == START) sda_low <= 1'b1; else if (state == STOP) sda_low <= 1'b0;
                2'd2: if (state != STOP) scl_low <= 1'b1;
                default: ;
            endcase
        end
        if (clear) begin
            state <= FREE; q <= 2'd0; n <= 4'd0; held <= 1'b0; count <= div; ours <= 1'b1; scl_low <= 1'b1; sda_low <= 1'b0;
        end
        if (reset) begin
            state <= IDLE; q <= 2'd0; n <= 4'd0; held <= 1'b0; ours <= 1'b0; scl_low <= 1'b0; sda_low <= 1'b0;
        end
    end

    // ================================================================ the registers
    reg         rxie, doneie, nak, timeout, done;
    assign      irq = (rxie & (rx_used[4] | rx_used[3])) | (doneie & done);
    always @(posedge clk) begin
        io_ready <= first & !reset;
        io_full  <= (cmd & c_full) | (div_ & busy);
        io_rdata <= 32'd0;
        if (w32 & !io_we)
            case (reg_)
                3'd1:    io_rdata <= rx_ready ? {24'd1, rx_head} : 32'd0;
                3'd2:    io_rdata <= {11'd0, c_used, 3'd0, rx_used, sda[1], scl[1], done, timeout, nak, busy, c_full, rx_ready};
                3'd3:    io_rdata <= {30'd0, doneie, rxie};
                3'd4:    io_rdata <= {16'd0, div};
                default: ;
            endcase
        // an event wins over its clear
        nak     <= no_ack | stuck    | (nak     & !(flags & io_wdata[3]));
        timeout <= late              | (timeout & !(flags & io_wdata[4]));
        done    <= (over & !c_ready & !cmd) | (done & !(flags & io_wdata[5]));
        if (ctrl) {doneie, rxie} <= io_wdata[1:0];
        if (div_ & !busy) div <= io_wdata[15:0];
        if (reset) begin {doneie, rxie, nak, timeout, done} <= 5'd0; div <= DIV_INIT; end
    end
endmodule
