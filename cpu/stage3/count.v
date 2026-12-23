// count.v: CLZ and PCNT of the flo64 processor, in stage 3 (execute), used by alu.v.
// No clock. Both are trees, six levels deep.
//
//   clz    the number of 0 bits above the highest 1, 0 .. 64 (64 for a = 0)
//   pcnt   the number of 1 bits, 0 .. 64

module count (
    input  wire [63:0] a,
    output wire [6:0]  clz,
    output wire [6:0]  pcnt
);
    // CLZ: k[l] holds the counts of the groups of 2^l bits, l + 1 bits each. The upper
    // group counts, unless it is all 0 (its top bit is 1): then its width + the lower's.
    wire [63:0]  k0 = ~a;
    wire [63:0]  k1;                   // 32 x 2 bits
    wire [47:0]  k2;                   // 16 x 3
    wire [31:0]  k3;                   //  8 x 4
    wire [19:0]  k4;                   //  4 x 5
    wire [11:0]  k5;                   //  2 x 6
    // PCNT: the sums of the same groups
    wire [63:0]  p1;
    wire [47:0]  p2;
    wire [31:0]  p3;
    wire [19:0]  p4;
    wire [11:0]  p5;

    genvar g;
    generate
        for (g = 0; g < 32; g = g + 1) begin : l1
            assign k1[2*g +: 2] = {k0[2*g+1] & k0[2*g], k0[2*g+1] & !k0[2*g]};
            assign p1[2*g +: 2] = {1'b0, a[2*g+1]} + {1'b0, a[2*g]};
        end
        for (g = 0; g < 16; g = g + 1) begin : l2
            clzstep #(2) k (.hi(k1[4*g+2 +: 2]), .lo(k1[4*g +: 2]), .y(k2[3*g +: 3]));
            assign p2[3*g +: 3] = {1'b0, p1[4*g+2 +: 2]} + {1'b0, p1[4*g +: 2]};
        end
        for (g = 0; g < 8; g = g + 1) begin : l3
            clzstep #(3) k (.hi(k2[6*g+3 +: 3]), .lo(k2[6*g +: 3]), .y(k3[4*g +: 4]));
            assign p3[4*g +: 4] = {1'b0, p2[6*g+3 +: 3]} + {1'b0, p2[6*g +: 3]};
        end
        for (g = 0; g < 4; g = g + 1) begin : l4
            clzstep #(4) k (.hi(k3[8*g+4 +: 4]), .lo(k3[8*g +: 4]), .y(k4[5*g +: 5]));
            assign p4[5*g +: 5] = {1'b0, p3[8*g+4 +: 4]} + {1'b0, p3[8*g +: 4]};
        end
        for (g = 0; g < 2; g = g + 1) begin : l5
            clzstep #(5) k (.hi(k4[10*g+5 +: 5]), .lo(k4[10*g +: 5]), .y(k5[6*g +: 6]));
            assign p5[6*g +: 6] = {1'b0, p4[10*g+5 +: 5]} + {1'b0, p4[10*g +: 5]};
        end
    endgenerate
    clzstep #(6) k (.hi(k5[11:6]), .lo(k5[5:0]), .y(clz));
    assign pcnt = {1'b0, p5[11:6]} + {1'b0, p5[5:0]};
endmodule

// clzstep: two groups' counts of W bits (0 .. 2^(W-1), the top bit: all 0) into one.
module clzstep #(parameter W = 2) (
    input  wire [W-1:0] hi,
    input  wire [W-1:0] lo,
    output wire [W:0]   y
);
    wire all = hi[W-1] & lo[W-1];
    assign y = all ? {1'b1, {W{1'b0}}} :
               hi[W-1] ? {1'b0, 1'b1, lo[W-2:0]} : {1'b0, hi};
endmodule
