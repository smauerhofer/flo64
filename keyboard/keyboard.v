// keyboard.v: the USB keyboard and the USB mouse of the flo64 computer, through a CH9350 module on a serial line.
// The registers and the wiring: keyboard.md. After flo32's keyboard/keyboard.v.
//
// Every frame from the module begins 57 AB, then its kind, then as many bytes as that kind has:
//   01 + 8  a keyboard report: modifiers, 0, six key codes        80 + 1  status: FF at its start, 3N: N the lock keys held
//   02 + 4  a mouse report: buttons, dx, dy, wheel (signed)       86      a device was plugged in or out
//   04 + 7, 10 + 4, 12 + 8, 82 + 1, 87, 89                        nothing for us
// Frames are cut by their length: a mouse's bytes can be 57 AB. A frame of another kind, one that stops for TIMEOUT ticks
// and one with a byte without its stop bit are dropped. The module sends each keyboard report 3 or 4 times; one that is
// equal to the last one is dropped, too.
//
// To the module, while TXEN = 1: 57 AB 12, 00 00, 00 00, the LEDs, 07 AC 20, after each write of LEDS and every KEEP
// ticks. So does the module of a real pair (kvm-serial, CH9350L_PROTO.md).
//
// The device's side of the I/O as in ../uart/uart.v: the access is done in its first tick, the answer comes in the second.
module keyboard #(
    parameter CLK_HZ  = 50_000_000,
    parameter BAUD    = 115_200,
    parameter TIMEOUT = CLK_HZ / 200,       // 5 ms, below 2^20 ticks
    parameter KEEP    = CLK_HZ              // 1 s, below 2^28 ticks
) (
    input  wire        clk,
    input  wire        reset,

    input  wire        io_sel,
    input  wire        io_we,
    input  wire [1:0]  io_size,
    input  wire [11:0] io_addr,
    input  wire [31:0] io_wdata,
    output reg  [63:0] io_rdata,
    output reg         io_ready,

    output wire        irq,

    input  wire        kbd_rx,              // from the module's TX
    output wire        kbd_tx               // to the module's RX
);
    localparam [19:0] DIV = (CLK_HZ / BAUD) * 16 + ((CLK_HZ % BAUD) * 16 + BAUD / 2) / BAUD;

    // ================================================================ the access
    wire first  = io_sel & !io_ready;
    wire w64    = first & (io_size == 2'd3) & (io_addr[11:4] == 8'd0) & (io_addr[2:0] == 3'd0);
    wire w32    = first & (io_size == 2'd2) & (io_addr[11:4] == 8'd1) & (io_addr[1:0] == 2'd0);
    wire keys   = w64 & !io_we & !io_addr[3];
    wire mouse  = w64 & !io_we & io_addr[3];
    wire status = w32 & (io_addr[3:2] == 2'd0);
    wire ctrl   = w32 & (io_addr[3:2] == 2'd1);
    wire lamps  = w32 & (io_addr[3:2] == 2'd2);

    // ================================================================ the frames
    wire [7:0]  rx;
    wire        rx_valid, rx_ferr;
    uart_rx receiver (.clk(clk), .reset(reset), .div(DIV), .rx(kbd_rx), .data(rx), .valid(rx_valid), .frame_err(rx_ferr), .busy());

    localparam F_57 = 2'd0, F_AB = 2'd1, F_KIND = 2'd2, F_DATA = 2'd3;      // what must come next
    reg  [1:0]  where;
    reg  [7:0]  kind;
    reg  [3:0]  need;                       // bytes of the frame still to come
    reg  [63:0] bytes;                      // the frame, the last byte in 7..0
    reg  [19:0] quiet;                      // ticks since the last byte
    reg         kbd_frame, mouse_frame, status_frame, plug_frame, junk;         // each for one tick, bytes is there
    reg  [3:0]  length;                     // of the kind that comes in; 15: unknown
    always @*
        case (rx)
            8'h01, 8'h12:        length = 4'd8;
            8'h02, 8'h10:        length = 4'd4;
            8'h04:               length = 4'd7;
            8'h80, 8'h82:        length = 4'd1;
            8'h86, 8'h87, 8'h89: length = 4'd0;
            default:             length = 4'd15;
        endcase
    always @(posedge clk) begin
        {kbd_frame, mouse_frame, status_frame, plug_frame, junk} <= 5'd0;
        quiet <= (rx_valid | (where == F_57)) ? 20'd0 : quiet + 1'b1;
        if (rx_valid)
            case (where)
                F_57:    if (rx == 8'h57) where <= F_AB; else junk <= 1'b1;
                F_AB:    if (rx == 8'hAB) where <= F_KIND;
                         else begin junk <= 1'b1; where <= (rx == 8'h57) ? F_AB : F_57; end
                F_KIND:  begin
                             kind  <= rx;
                             need  <= length;
                             where <= (rx == 8'h57) ? F_AB : (length == 4'd0 | length == 4'd15) ? F_57 : F_DATA;
                             junk  <= (length == 4'd15);
                             plug_frame <= (rx == 8'h86);
                         end
                default: begin
                             bytes <= {bytes[55:0], rx};
                             need  <= need - 1'b1;
                             if (need == 4'd1) begin
                                 where        <= F_57;
                                 kbd_frame    <= (kind == 8'h01);
                                 mouse_frame  <= (kind == 8'h02);
                                 status_frame <= (kind == 8'h80);
                             end
                         end
            endcase
        else if (rx_ferr) where <= F_57;
        else if (quiet == TIMEOUT) begin where <= F_57; junk <= 1'b1; end
        if (reset) begin where <= F_57; quiet <= 20'd0; {kbd_frame, mouse_frame, status_frame, plug_frame, junk} <= 5'd0; end
    end

    // ================================================================ the keyboard's reports
    // 8 of 56 bits. When all are taken, a new one replaces the last one waiting.
    reg  [55:0] queue [0:7] /* synthesis syn_ramstyle = "distributed_ram" */;
    reg  [2:0]  in, out;
    reg  [3:0]  used;
    reg  [55:0] last;                       // the last one that came
    reg         fresh;                      // a device was plugged in or out: the next one counts, whatever it is
    // the first key in bits 15..8, as the bytes lie in KEYS
    wire [55:0] report  = {bytes[7:0], bytes[15:8], bytes[23:16], bytes[31:24], bytes[39:32], bytes[47:40], bytes[63:56]};
    wire        waits   = (used != 4'd0);
    wire        take    = keys & waits;
    wire        news    = kbd_frame & (fresh | (report != last));
    wire        replace = news & used[3] & !take;
    wire        put     = news & !replace;
    wire [55:0] head    = queue[out];
    always @(posedge clk) if (news) queue[replace ? in - 3'd1 : in] <= report;
    always @(posedge clk) begin
        if (kbd_frame) begin last <= report; fresh <= 1'b0; end
        if (plug_frame) fresh <= 1'b1;
        if (put)  in  <= in + 1'b1;
        if (take) out <= out + 1'b1;
        used <= used + {3'd0, put} - {3'd0, take};
        if (reset) begin in <= 3'd0; out <= 3'd0; used <= 4'd0; last <= 56'd0; fresh <= 1'b0; end
    end

    // ================================================================ the mouse
    // A read takes the sums; a report of the same tick begins the next ones.
    reg  [15:0] dx, dy, dw;
    reg  [7:0]  buttons, pressed;
    reg         moved;
    always @(posedge clk) begin
        dx <= (mouse ? 16'd0 : dx) + (mouse_frame ? {{8{bytes[23]}}, bytes[23:16]} : 16'd0);
        dy <= (mouse ? 16'd0 : dy) + (mouse_frame ? {{8{bytes[15]}}, bytes[15:8]}  : 16'd0);
        dw <= (mouse ? 16'd0 : dw) + (mouse_frame ? {{8{bytes[7]}},  bytes[7:0]}   : 16'd0);
        pressed <= (mouse ? 8'd0 : pressed) | (mouse_frame ? bytes[31:24] & ~buttons : 8'd0);
        moved   <= mouse_frame | (moved & !mouse);
        if (mouse_frame) buttons <= bytes[31:24];
        if (reset) begin dx <= 16'd0; dy <= 16'd0; dw <= 16'd0; pressed <= 8'd0; moved <= 1'b0; buttons <= 8'd0; end
    end

    // ================================================================ the LEDs
    reg         kie, mie, txen, due;        // due: a frame must go out
    reg  [2:0]  leds, shown;                // shown: in the frame that goes out
    reg  [3:0]  sent;                       // its byte; 11: none goes out
    reg  [27:0] keep;
    reg  [7:0]  tx;
    wire        tx_busy;
    wire        sending = (sent != 4'd11);
    wire        start   = due & txen & !sending & !tx_busy;
    always @*
        case (sent)
            4'd0:    tx = 8'h57;
            4'd1:    tx = 8'hAB;
            4'd2:    tx = 8'h12;
            4'd7:    tx = {5'd0, shown};
            4'd8:    tx = 8'h07;
            4'd9:    tx = 8'hAC;
            4'd10:   tx = 8'h20;
            default: tx = 8'h00;
        endcase
    uart_tx sender (.clk(clk), .reset(reset), .div(DIV), .send(sending), .data(tx), .tx(kbd_tx), .busy(tx_busy));
    always @(posedge clk) begin
        keep <= (!txen | start) ? 28'd0 : keep + 1'b1;
        due  <= txen & ((due & !start) | (keep == KEEP));
        if (start) begin sent <= 4'd0; shown <= leds; end
        else if (sending & !tx_busy) sent <= sent + 1'b1;
        if (lamps & io_we) begin leds <= io_wdata[2:0]; due <= 1'b1; end
        if (ctrl & io_we) begin {txen, mie, kie} <= io_wdata[2:0]; if (!txen) due <= 1'b1; end
        if (reset) begin sent <= 4'd11; due <= 1'b0; leds <= 3'd0; {txen, mie, kie} <= 3'd0; keep <= 28'd0; end
    end

    // ================================================================ the status and what is read
    reg         lost, gone, ferr, sync;
    reg  [7:0]  echo;
    wire [3:0]  clear = (status & io_we) ? io_wdata[6:3] : 4'd0;
    always @(posedge clk) begin
        lost <= replace    | (lost & !clear[0]);             // the event wins
        gone <= plug_frame | (gone & !clear[1]);
        ferr <= rx_ferr    | (ferr & !clear[2]);
        sync <= junk       | (sync & !clear[3]);
        if (status_frame) echo <= bytes[7:0];
        if (reset) begin {lost, gone, ferr, sync} <= 4'd0; echo <= 8'hFF; end
        io_ready <= first & !reset;
        io_rdata <= keys   ? (waits ? {head[55:8], 8'd1, head[7:0]} : 64'd0) :
                    mouse  ? {pressed, buttons, dw, dy, dx} :
                    io_we  ? 64'd0 :
                    status ? {44'd0, used, echo, 1'b0, sync, ferr, gone, lost, sending | tx_busy, moved, waits} :
                    ctrl   ? {61'd0, txen, mie, kie} :
                    lamps  ? {61'd0, leds} : 64'd0;
    end
    assign irq = (kie & waits) | (mie & moved);
endmodule
