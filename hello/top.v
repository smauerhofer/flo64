// top.v: the Tang Console 138K around hello.v. The pins are in top.cst.

`timescale 1ns / 1ps
`default_nettype none

module top (
    input  wire clk,            // V22, 50 MHz
    input  wire rst_n,          // AA13, the user button S1, low while pressed
    output wire uart_tx         // U15, to the board's USB debugger (the COM port)
);
    hello #(
        .CLK_HZ (50_000_000),
        .BAUD   (115_200),
        .GAP    (50_000_000)
    ) hello (
        .clk   (clk),
        .rst_n (rst_n),
        .tx    (uart_tx)
    );
endmodule

`default_nettype wire
