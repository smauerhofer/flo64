// hello.v: the first test of flo64 on the Tang Console 138K. It sends "flo64",
// CR, LF on the serial port, once every GAP clocks (one second), 8 data bits, no
// parity, one stop bit. Nothing else: it tells whether the toolchain, the clock pin,
// the reset button and the serial port are right.
//
//   CLK_HZ  the clock (the Console's oscillator: 50 MHz)
//   BAUD    the speed of the serial port
//   GAP     clocks from the start of one message to the start of the next

`timescale 1ns / 1ps
`default_nettype none

module hello #(
    parameter CLK_HZ = 50_000_000,
    parameter BAUD   = 115_200,
    parameter GAP    = 50_000_000
) (
    input  wire clk,
    input  wire rst_n,          // the button, low while pressed
    output reg  tx              // the serial port's output, high when idle
);
    localparam DIV = CLK_HZ / BAUD;     // clocks a bit
    localparam LEN = 7;                 // bytes a message

    function [7:0] msg(input [2:0] i);
        case (i)
            3'd0:    msg = "f";
            3'd1:    msg = "l";
            3'd2:    msg = "o";
            3'd3:    msg = "6";
            3'd4:    msg = "4";
            3'd5:    msg = 8'h0D;
            default: msg = 8'h0A;
        endcase
    endfunction

    // the button, made synchronous
    reg [1:0] rs;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) rs <= 2'b00;
        else        rs <= {rs[0], 1'b1};
    wire rst = ~rs[1];

    reg [31:0] gap;             // counts up to GAP while idle
    reg [15:0] baud;            // counts the clocks of a bit
    reg [3:0]  bitn;            // the bit of the byte: 0 start, 1 .. 8 data, 9 stop
    reg [2:0]  idx;             // the byte of the message
    reg        busy;            // sending
    reg [9:0]  sh;              // stop bit, the byte (bit 0 first), start bit

    always @(posedge clk) begin
        if (rst) begin
            tx   <= 1'b1;
            gap  <= 0;
            baud <= 0;
            bitn <= 0;
            idx  <= 0;
            busy <= 1'b0;
            sh   <= 10'h3FF;
        end else if (!busy) begin
            tx <= 1'b1;
            if (gap == GAP - 1) begin
                gap  <= 0;
                busy <= 1'b1;
                idx  <= 0;
                bitn <= 0;
                baud <= 0;
                sh   <= {1'b1, msg(3'd0), 1'b0};
            end else
                gap <= gap + 32'd1;
        end else begin
            tx <= sh[0];
            if (baud == DIV - 1) begin
                baud <= 0;
                if (bitn == 9) begin
                    bitn <= 0;
                    if (idx == LEN - 1)
                        busy <= 1'b0;
                    else begin
                        idx <= idx + 3'd1;
                        sh  <= {1'b1, msg(idx + 3'd1), 1'b0};
                    end
                end else begin
                    bitn <= bitn + 4'd1;
                    sh   <= {1'b1, sh[9:1]};
                end
            end else
                baud <= baud + 16'd1;
        end
    end
endmodule

`default_nettype wire
