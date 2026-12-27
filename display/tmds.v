// tmds.v: the TMDS encoder of one pair of wires, a byte into ten bits, bit 0 first (DVI 1.0, chapter 3.2.2), in two ticks.
//   After flo32's tmds.v, but with a register between the two steps, for 74.25 MHz beside everything else.
module tmds (
    input  wire       pix,
    input  wire [7:0] data,                 // the colour
    input  wire [1:0] control,              // sent in the blank
    input  wire       visible,
    output reg  [9:0] code
);
    // the first step: each bit joined with the one before, by XOR or XNOR, whichever changes less often
    wire [3:0] ones = data[0] + data[1] + data[2] + data[3] + data[4] + data[5] + data[6] + data[7];
    wire       xnors = (ones > 4'd4) | ((ones == 4'd4) & !data[0]);
    wire [7:0] m;
    assign m[0] = data[0];
    genvar i;
    generate for (i = 1; i < 8; i = i + 1) begin : chain
        assign m[i] = m[i-1] ^ data[i] ^ xnors;
    end endgenerate
    reg  [7:0] q;
    reg        q8, on;
    reg  [1:0] ctl;
    reg  signed [3:0] excess;               // half of (ones - zeros) in q: -4 .. 4
    always @(posedge pix) begin
        q      <= m;
        q8     <= !xnors;
        on     <= visible;
        ctl    <= control;
        excess <= m[0] + m[1] + m[2] + m[3] + m[4] + m[5] + m[6] + m[7] - 4'd4;
    end
    // the second step: the eight bits upside down, if that brings the ones and zeros sent so far nearer to each other
    reg  signed [3:0] balance;              // half of (ones - zeros) sent: always whole, as ten bits have an even difference
    wire       level = (balance == 0) | (excess == 0);
    wire       turn  = level ? !q8 : (balance[3] == excess[3]);
    always @(posedge pix)
        if (on) begin
            code    <= {turn, q8, q ^ {8{turn}}};
            balance <= level ? (q8 ? balance + excess : balance - excess)
                             : turn ? balance + {3'd0, q8} - excess : balance - {3'd0, !q8} + excess;
        end else begin
            code    <= ctl[1] ? (ctl[0] ? 10'b1010101011 : 10'b0101010100) : (ctl[0] ? 10'b0010101011 : 10'b1101010100);
            balance <= 4'sd0;
        end
endmodule
