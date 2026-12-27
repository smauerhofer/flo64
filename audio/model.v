// model.v: the sound's clock for the simulation, in place of pll.v (that one: pll_tb.v, with Gowin's model).
`timescale 1ns/1ps
module sound_clock (input wire clk, reset, output reg snd);
    initial snd = 0;
    always #40.69 snd = !snd;
endmodule
