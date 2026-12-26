// selectors.vh: what a 6-bit register selector (isa.md) means; for decoder.v and predecode.v, inside the module.
    function file(input [5:0] g); file = !g[5] | (g[4:2] == 3'd0); endfunction
    // outside the register file: {it is one, it has two banks, bit 3 of the selector, sel
    // of sread.v without the bank}
    function [7:0] outside(input [5:0] g);
        case (g)
            6'h24:        outside = 8'b1_0_0_10_011;               // EADDR
            6'h25:        outside = 8'b1_0_0_10_100;               // FST
            6'h26:        outside = 8'b1_0_0_00_100;               // FP
            6'h28:        outside = 8'b1_0_0_10_001;               // TMPL
            6'h29:        outside = 8'b1_0_0_10_000;               // TMPH
            6'h2A:        outside = 8'b1_0_0_10_010;               // ST
            6'h2B:        outside = 8'b1_0_0_01_110;               // HLIM
            6'h2C:        outside = 8'b1_0_0_01_111;               // VEC
            6'h2D:        outside = 8'b1_0_0_00_101;               // LSP
            6'h2E, 6'h2F: outside = {7'b1_0_0_01_10, g[0]};        // LSPL, LSPH
            6'h30, 6'h32, 6'h38, 6'h3A:
                          outside = {2'b11, g[3], 4'b00_00, g[1]}; // PSP, RSP, iPSP, iRSP
            6'h34, 6'h35, 6'h36, 6'h37, 6'h3C, 6'h3D, 6'h3E, 6'h3F:
                          outside = {2'b11, g[3], 3'b01_0, g[1:0]};// PSPL .. iRSPH
            default:      outside = 8'h0;
        endcase
    endfunction
    function out(input [5:0] g); reg [7:0] o; begin o = outside(g); out = o[7]; end endfunction
    function src_ok(input [5:0] g); src_ok = file(g) | (g == 6'h27) | out(g); endfunction      // 27: PC
    function dst_ok(input [5:0] g); dst_ok = src_ok(g) & (g != 6'h24); endfunction
