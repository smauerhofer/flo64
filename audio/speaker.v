// speaker.v: 48,000 samples a second to the speaker's amplifier, on a clock of 256 times that (audio.md, "The speaker").
//   A frame is 64 bits, 32 for each side; both sides get the same sample, highest bit first. The data changes when BCK falls.
//   The sample stands in every half twice, once for each kind of chip: from bit 1 on (I2S), and in the last 16 bits (right-justified).
//   They share bit 16: there the I2S sample has another lowest bit, 1/65,536 of the range.
module speaker (
    input  wire        snd,                 // 12.288 MHz
    input  wire [15:0] mono,                // stands from soon after a tick to the next one
    output wire        tick,                // changes at the start of each frame
    output reg         bck,
    output reg         ws,                  // 0: left
    output reg         din
);
    reg  [8:0]  n = 0;                      // 1..0 a bit's quarters, 7..2 the bit, 8 the frame
    reg  [31:0] bits = 0;
    reg  [15:0] now = 0;                    // the frame's sample: mono changes soon after the frame has begun
    assign tick = n[8];
    initial begin bck = 0; ws = 0; din = 0; end
    always @(posedge snd) begin
        n   <= n + 1'b1;
        bck <= n[1];
        if (n[1:0] == 2'd0) begin
            ws   <= n[7];
            din  <= bits[31];
            bits <= {bits[30:0], 1'b0};
            // bit 0 goes out now: 0, as what is left of the last half is 0
            if (n[7:2] == 6'd0)       begin now <= mono; bits <= {mono[15:1], mono, 1'b0}; end
            else if (n[7:2] == 6'd32) bits <= {now[15:1], now, 1'b0};
        end
    end
endmodule
