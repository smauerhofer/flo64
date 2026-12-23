// specials.v: the other registers of execute in the flo64 processor.
//
//   TMPL, TMPH   64 bits. DIVS and MULS put TMPL's new value from the ALU in (step)
//   TMP          64 bits, internal: from the first step of ROT, DROT to the second
//   Written at the edge with en. No instruction that writes one of them can fail in
//   stage 4 (but ROT, DROT, which run again from their first step): so no undo.
//   reset does not change them.

module specials (
    input  wire        clk,
    input  wire        en,
    input  wire        we_tmpl,
    input  wire        step,
    input  wire        we_tmph,
    input  wire        we_tmp,
    input  wire [63:0] d,
    input  wire [63:0] tmpl_y,         // from the ALU
    input  wire [63:0] tmp_d,
    output reg  [63:0] tmpl,
    output reg  [63:0] tmph,
    output reg  [63:0] tmp
);
    initial begin tmpl = 0; tmph = 0; tmp = 0; end
    always @(posedge clk) begin
        if (en & step)         tmpl <= tmpl_y;
        else if (en & we_tmpl) tmpl <= d;
        if (en & we_tmph)      tmph <= d;
        if (en & we_tmp)       tmp  <= tmp_d;
    end
endmodule
