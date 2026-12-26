// constants.v: the constants of an instruction and the target of its jump, in stage 2 (decode). No clock.
//
//   Which constant it is, is known already (ka, kb, ki: a tick earlier, from predecode.v), so
//   here is only one choice for each, not decoder.v's whole case of the opcodes. decoder.v
//   says the same ones as a description; a simulation compares them (decode.v).
module constants (
    input  wire [31:0] pc,
    input  wire [31:5] after,          // pc[31:5] + 1
    input  wire [31:0] instr,
    input  wire        inject,
    input  wire        pred,
    input  wire [3:0]  ka,
    input  wire [3:0]  kb,
    input  wire [3:0]  ki,
    output wire [63:0] a_const,
    output wire [63:0] b_const,
    output wire [63:0] imm,
    output wire [31:0] target
);
    wire [7:0] op = instr[7:0], b1 = instr[15:8], b2 = instr[23:16], b3 = instr[31:24];

    // ================================================================ addresses: as in decoder.v
    wire [2:0]  len  = {1'b0, op[7:6]} + 3'd1;
    wire [5:0]  low  = {1'b0, pc[4:0]} + {3'b000, len};
    wire [31:0] next = {low[5] ? after : pc[31:5], low[4:0] & {5{!low[5]}}};
    wire        in_lines = (op[7:6] == 2'd3) & op[3] & op[1];               // CA, CB
    // the opcodes that have a target: 42 43 82 83 C2 C3 81 C1 88 C8 CA CB
    wire        cbr  = (op[1:0] == 2'b01), nxt = op[3] & !op[1];
    reg  [31:0] offset;
    always @*
        case (op[7:6])
            2'd1:    offset = {{24{b1[7]}}, b1};
            2'd2:    offset = nxt ? {{24{b2[7]}}, b2} : cbr ? {{20{b2[7]}}, b2, b1[3:0]} : {{16{b2[7]}}, b2, b1};
            default: offset = nxt ? {{16{b3[7]}}, b3, b2} : cbr ? {{12{b3[7]}}, b3, b2, b1[3:0]} :
                              op[3] ? {{3{b3[7]}}, b3, b2, b1, 5'd0} : {{8{b3[7]}}, b3, b2, b1};
        endcase
    wire [5:0]  start = in_lines ? 6'd0 : low;
    wire [5:0]  tlow  = {1'b0, start[4:0] & {5{!start[5]}}} + {1'b0, offset[4:0]};
    wire [27:0] thigh = {pc[31:5], 1'b1} + {offset[31:5], start[5] | tlow[5]};      // the carry through an extra bit at the bottom
    assign target = {thigh[27:1], tlow[4:0]};

    // ================================================================ the constants: 33 bits, the top one is the sign
    wire [32:0] n8  = {{25{b1[7]}}, b1};
    wire [32:0] n8b = {{25{b2[7]}}, b2};
    wire [32:0] n8c = {{25{b3[7]}}, b3};
    reg  [32:0] n8s;
    always @*
        case (b1[7:6])
            2'd0: n8s = n8c;               2'd1: n8s = {n8c[31:0], 1'b0};
            2'd2: n8s = {n8c[30:0], 2'b0}; default: n8s = {n8c[29:0], 3'b0};
        endcase
    localparam [32:0] KM1 = {33{1'b1}};
    reg [32:0] a, b, i;
    always @* begin
        case (ka)
            4'd0:    a = 33'd0;
            4'd1:    a = 33'd1;
            4'd2:    a = 33'd8;
            4'd3:    a = 33'd15;
            4'd4:    a = KM1;
            4'd5:    a = n8;
            4'd6:    a = n8b;
            4'd7:    a = n8s;
            4'd8:    a = {{17{b2[7]}}, b2, b1};
            4'd9:    a = {{9{b3[7]}}, b3, b2, b1};
            4'd10:   a = {1'b0, next};
            4'd11:   a = {1'b0, pc[31:5], op[0], b1[3:0]};                  // CJMPL0, CJMPL1
            4'd12:   a = {1'b0, target};
            4'd13:   a = {22'h0, b1, 3'd0};                                 // a vector
            default: a = 33'bx;
        endcase
        case (kb)
            4'd0:    b = 33'd0;
            4'd1:    b = 33'd1;
            4'd2:    b = 33'd8;
            4'd3:    b = 33'd7;
            4'd4:    b = KM1;
            4'd5:    b = {27'h0, b1[5:0]};
            4'd6:    b = {17'h0, b2, b1};
            4'd7:    b = {1'b0, next};
            4'd8:    b = n8b;
            default: b = 33'bx;
        endcase
        case (ki)
            4'd0:    i = 33'd0;
            4'd1:    i = {28'h0, b1[4:0]};
            4'd2:    i = {9'h0, b3, b2, b1};
            4'd3:    i = n8s;
            4'd4:    i = {1'b0, next};
            4'd5:    i = pred ? {1'b0, next} : {1'b0, pc[31:5], b1[4:0]};   // UNEXT
            4'd6:    i = {1'b0, target};
            4'd7:    i = inject ? {1'b0, pc} : {1'b0, next};                // INTR
            4'd8:    i = {32'h0, b1[0]};
            4'd9:    i = KM1;
            4'd10:   i = 33'd7;
            4'd11:   i = 33'd16;
            4'd12:   i = {1'b0, pc};                                        // EXC
            default: i = 33'bx;
        endcase
    end
    assign a_const = {{32{a[32]}}, a[31:0]};
    assign b_const = {{32{b[32]}}, b[31:0]};
    assign imm     = {{32{i[32]}}, i[31:0]};
endmodule
