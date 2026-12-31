// jpegstream.v: from the file's bytes to the values of the blocks (jpeg.md, "The stream's part"): headers, tables, Huffman codes, damaged data.
// The same as jpegmodel.c, bit for bit.
//   Bytes: b holds while b_valid, until b_take; b_end: none is there, and none will come.
//   head: a header has been read, width .. restart hold; then go draws the picture, skip looks for the next one.
//   done (one tick): the picture is finished; it waits for idle (all pixels are drawn). bad_header (one tick): error says why.
//   error, bad hold until the next go or error. empty: no picture any more.
//   Values: for transform.v. tag: the MCU's row and column (13 bits each), damaged, the MCU's last block, by, bx, the part (2 bits).
module jpegstream (
    input  wire        clk,
    input  wire        reset,                   // the tables are forgotten, too
    input  wire        b_valid,
    input  wire [7:0]  b,
    input  wire        b_end,
    output wire        b_take,
    output wire        head,
    input  wire        go, skip,
    output reg  [15:0] width, height,
    output reg         h2, v2,                  // the luma has twice the columns, the rows
    output wire        three,
    output reg         rgb,
    output reg  [15:0] restart,
    output reg         done, bad_header,
    output reg  [1:0]  error,                   // 1 a kind that is not decoded, 2 a bad header, 3 damaged data
    output reg  [26:0] bad,                     // MCUs left out
    output wire        empty,
    output wire        busy,
    input  wire        idle,
    input  wire        ready,
    output reg         put,
    output reg  [5:0]  at,
    output reg  signed [11:0] value,
    output reg         end_,
    output reg  [31:0] tag
);
    localparam SEARCH = 5'd0,  MARK = 5'd1,  MARK2 = 5'd2, LEN1 = 5'd3,  LEN2 = 5'd4,  PASS = 5'd5,  QT = 5'd6,   QV = 5'd7,
               HT = 5'd8,      HC = 5'd9,    HS = 5'd10,   SF = 5'd11,   SFC = 5'd12,  RI = 5'd13,   AP = 5'd14,  SN = 5'd15,
               SC = 5'd16,     S3 = 5'd17,                                              // up to here each takes a byte
               HK = 5'd18,     HEAD = 5'd19, SIZE1 = 5'd20, SIZE2 = 5'd21, FIN = 5'd22, RST1 = 5'd23, RST2 = 5'd24, JUMP = 5'd25,
               BLOCK = 5'd26,  CODE = 5'd27, SHIFT = 5'd28, VALUE = 5'd29, NEXT = 5'd30, CHECK = 5'd31;
    localparam KIND = 2'd1, BROKEN = 2'd2, DATA = 2'd3;
    reg  [4:0]  state;
    reg         seek;                           // RST1's second half: the marker was not where it must be, look for it
    wire        header = state <= S3;
    wire        got = header & b_valid;
    assign      head = state == HEAD;
    assign      busy = state >= SIZE1;
    assign      empty = state == SEARCH & b_end & !b_valid;

    // ================================================================ the header
    reg         ff;                             // the last byte was FF: also for the data
    reg  [7:0]  m, w;                           // the marker; the byte before
    reg  [15:0] n;                              // the segment's bytes that are left
    wire [15:0] n_less = n - 1'b1;          // (a name like n1 is refused by Gowin's synthesis: "error bus name set")
    wire [15:0] length = {w, b} - 16'd2;
    reg  [7:0]  i;
    reg  [1:0]  c;
    reg  [1:0]  parts;
    reg  [7:0]  ids [0:2];
    reg  [1:0]  q_of [0:2];
    reg  [2:0]  dc_of, ac_of;
    reg  [3:0]  q_have, h_have;                 // tables: h by {AC, number}
    reg         wide;                           // DQT with 16 bits
    reg  [1:0]  t;                              // the table that is read
    reg         eight, same, adobe, adobe_rgb;
    reg  [11:0] sum;
    reg  [17:0] code;                           // the next length's first code
    wire [11:0] sum1 = sum + b;
    wire [17:0] code1 = code + b;
    reg  [16:0] last;                           // the largest code + 1 there may be of this length
    assign      three = parts == 2'd3;
    wire        is_rgb = three & (adobe ? adobe_rgb : ids[0] == "R" & ids[1] == "G" & ids[2] == "B");
    wire [4:0]  after = n_less == 0 ? MARK : PASS;

    // ================================================================ the data's bytes: into 48 bits, or up to a marker
    reg  [47:0] acc;                            // the next bit is the first one; behind the last one zeros
    reg  signed [6:0] have;                     // how many there are; less than 0: behind the end
    reg         stop, eof;                      // a marker (in m) or the file's end has stopped them
    wire        look = state == RST1 & seek;    // the bytes are only looked at
    wire        fill = (state >= BLOCK & state != SHIFT & state != VALUE | state == RST1) & !stop & (have <= 7'sd40 | look);
    wire        more = fill & b_valid;
    wire        byte_ = more & (ff ? b == 8'h00 : b != 8'hFF);
    wire [7:0]  byte_d = ff ? 8'hFF : b;
    assign      b_take = got | more;

    // ================================================================ the codes: the first length whose codes reach so far
    reg  [6:0]  k;                              // the value's place, 0 the DC
    reg  [12:0] column, row;                    // the MCU's place
    reg  [2:0]  block;                          // which one of the MCU
    wire [2:0]  lumas = 3'd1 << ({1'b0, h2} + v2);
    wire [1:0]  part = block < lumas ? 2'd0 : block - lumas + 2'd1;
    wire        last_block = !three | part == 2'd2;
    wire        bx = part == 0 & h2 & block[0], by = part == 0 & v2 & (h2 ? block[1] : block[0]);
    wire [1:0]  ht = k == 0 ? {1'b0, dc_of[part]} : {1'b1, ac_of[part]};
    wire [16:1] hit;
    genvar g;
    generate for (g = 1; g <= 16; g = g + 1) begin : lengths
        reg  [g:0] limits [0:3] /* synthesis syn_ramstyle = "distributed_ram" */;       // this length's last code + 1
        always @(posedge clk) if (got & state == HC & i == g - 1) limits[t] <= code1[g:0];
        assign hit[g] = {1'b0, acc[47:48-g]} < limits[ht];
    end endgenerate
    reg  [4:0]  len, first;
    integer     j;
    always @* begin first = 5'd0; for (j = 16; j > 0; j = j - 1) if (hit[j]) first = j[4:0]; end
    reg  [7:0]  offsets [0:63] /* synthesis syn_ramstyle = "distributed_ram" */;        // the first symbol's place - the first code
    wire [3:0]  len1 = len[3:0] - 1'b1;
    wire [15:0] found = acc[47:32] >> (5'd16 - len);
    reg  [7:0]  symbols [0:1023];
    reg  [7:0]  sym;
    always @(posedge clk) begin
        if (got & state == HC) offsets[{t, i[3:0]}] <= sum[7:0] - code[7:0];
        if (got & state == HS) symbols[{t, i}] <= b;
        sym <= symbols[{ht, found[7:0] + offsets[{ht, len1}]}];
    end

    // ================================================================ the value behind the code
    wire [3:0]  bits = sym[3:0];
    wire        eob = k != 0 & sym == 8'h00;
    wire [6:0]  place = k == 0 ? 7'd0 : k + sym[7:4];
    wire        wrong = have < $signed({3'b000, bits}) | len == 0 |
                        (k == 0 ? sym > 8'd11 : !eob & (bits > 4'd10 | bits == 0 & sym != 8'hF0 | place[6]));
    wire [10:0] mask = ~(11'h7FF << bits);
    wire [10:0] raw = acc[47:37] >> (4'd11 - bits);
    wire signed [15:0] number = (bits == 0 | acc[47]) ? {5'd0, raw} : -{5'd0, ~raw & mask};
    reg  signed [15:0] pred [0:2];
    wire signed [15:0] number1 = k == 0 ? pred[part] + number : number;

    // ---- times the table, held, to its place
    reg  [15:0] quant [0:255];
    reg  [15:0] q;
    reg         p1_put, p1_end, p2_put, p2_end;
    reg  [5:0]  p1_k, p2_k;
    reg  signed [15:0] p1_v;
    reg  [31:0] p1_tag, p2_tag;
    reg  signed [32:0] product;
    wire        through = !(p1_put | p1_end | p2_put | p2_end | put | end_);
    function [5:0] zigzag(input [5:0] k);
        case (k)
            6'd0: zigzag = 6'd0;   6'd1: zigzag = 6'd1;   6'd2: zigzag = 6'd8;   6'd3: zigzag = 6'd16;  6'd4: zigzag = 6'd9;   6'd5: zigzag = 6'd2;
            6'd6: zigzag = 6'd3;   6'd7: zigzag = 6'd10;  6'd8: zigzag = 6'd17;  6'd9: zigzag = 6'd24;  6'd10: zigzag = 6'd32; 6'd11: zigzag = 6'd25;
            6'd12: zigzag = 6'd18; 6'd13: zigzag = 6'd11; 6'd14: zigzag = 6'd4;  6'd15: zigzag = 6'd5;  6'd16: zigzag = 6'd12; 6'd17: zigzag = 6'd19;
            6'd18: zigzag = 6'd26; 6'd19: zigzag = 6'd33; 6'd20: zigzag = 6'd40; 6'd21: zigzag = 6'd48; 6'd22: zigzag = 6'd41; 6'd23: zigzag = 6'd34;
            6'd24: zigzag = 6'd27; 6'd25: zigzag = 6'd20; 6'd26: zigzag = 6'd13; 6'd27: zigzag = 6'd6;  6'd28: zigzag = 6'd7;  6'd29: zigzag = 6'd14;
            6'd30: zigzag = 6'd21; 6'd31: zigzag = 6'd28; 6'd32: zigzag = 6'd35; 6'd33: zigzag = 6'd42; 6'd34: zigzag = 6'd49; 6'd35: zigzag = 6'd56;
            6'd36: zigzag = 6'd57; 6'd37: zigzag = 6'd50; 6'd38: zigzag = 6'd43; 6'd39: zigzag = 6'd36; 6'd40: zigzag = 6'd29; 6'd41: zigzag = 6'd22;
            6'd42: zigzag = 6'd15; 6'd43: zigzag = 6'd23; 6'd44: zigzag = 6'd30; 6'd45: zigzag = 6'd37; 6'd46: zigzag = 6'd44; 6'd47: zigzag = 6'd51;
            6'd48: zigzag = 6'd58; 6'd49: zigzag = 6'd59; 6'd50: zigzag = 6'd52; 6'd51: zigzag = 6'd45; 6'd52: zigzag = 6'd38; 6'd53: zigzag = 6'd31;
            6'd54: zigzag = 6'd39; 6'd55: zigzag = 6'd46; 6'd56: zigzag = 6'd53; 6'd57: zigzag = 6'd60; 6'd58: zigzag = 6'd61; 6'd59: zigzag = 6'd54;
            6'd60: zigzag = 6'd47; 6'd61: zigzag = 6'd55; 6'd62: zigzag = 6'd62; default: zigzag = 6'd63;
        endcase
    endfunction
    wire        block_end = state == VALUE & (wrong | eob | place == 7'd63);
    always @(posedge clk) begin
        if (got & state == QV & (!wide | i[0])) quant[{t, wide ? i[6:1] : i[5:0]}] <= {wide ? w : 8'd0, b};
        q <= quant[{q_of[part], place[5:0]}];
        p1_put <= state == VALUE & !wrong & (k == 0 | bits != 0);
        p1_end <= block_end;
        p1_k   <= place[5:0];
        p1_v   <= number1;
        p1_tag <= {row, column, wrong, wrong | last_block, by, bx, part};
        p2_put <= p1_put; p2_end <= p1_end; p2_k <= p1_k; p2_tag <= p1_tag;
        product <= p1_v * $signed({1'b0, q});
        put <= p2_put; end_ <= p2_end; tag <= p2_tag; at <= zigzag(p2_k);
        value <= product > 33'sd2047 ? 12'sd2047 : product < -33'sd2048 ? -12'sd2048 : product[11:0];
        if (reset) begin p1_put <= 1'b0; p1_end <= 1'b0; p2_put <= 1'b0; p2_end <= 1'b0; put <= 1'b0; end_ <= 1'b0; end
    end

    // ================================================================ the MCUs' places
    wire [16:0] width1 = width + (h2 ? 5'd15 : 5'd7), height1 = height + (v2 ? 5'd15 : 5'd7);
    reg  [13:0] across, down;
    reg  [26:0] rest;                           // from this one to the picture's last
    reg  [15:0] left;                           // to the next restart marker
    reg  [17:0] jump;                           // to be left out, as markers are missing
    reg  [2:0]  next_rst;                         // the next marker's number
    reg         lost;                           // up to the next marker nothing is drawn
    wire [2:0]  missing = m[2:0] - next_rst;
    wire        no_restart = restart == 0;
    wire        advance = state == NEXT | state == JUMP & jump != 0 & rest != 0;

    task fail(input [1:0] e); begin error <= e; bad_header <= 1'b1; state <= SEARCH; ff <= 1'b0; end endtask
    task found_soi; begin
        state <= MARK; parts <= 2'd0; restart <= 16'd0; adobe <= 1'b0; width <= 16'd0; height <= 16'd0; h2 <= 1'b0; v2 <= 1'b0; ff <= 1'b0;
    end endtask
    task begin_bits; begin
        acc <= 48'd0; have <= 7'sd0; stop <= 1'b0; eof <= 1'b0; ff <= 1'b0; lost <= 1'b0; block <= 3'd0; state <= BLOCK;
        pred[0] <= 16'sd0; pred[1] <= 16'sd0; pred[2] <= 16'sd0; left <= restart;
    end endtask

    always @(posedge clk) begin
        done <= 1'b0; bad_header <= 1'b0;

        // ---- the header, a byte a tick
        if (got) begin
            w <= b; n <= n_less; i <= i + 1'b1;
            case (state)
                SEARCH: if (ff & b == 8'hD8) found_soi; else ff <= b == 8'hFF;
                MARK:   if (b == 8'hFF) state <= MARK2; else fail(BROKEN);
                MARK2: begin
                    m <= b;
                    if (b == 8'h00 | b == 8'hD9) fail(BROKEN);
                    else if (b == 8'h01 | (b >= 8'hD0 & b <= 8'hD8)) state <= MARK;
                    else if (b != 8'hFF) state <= LEN1;
                end
                LEN1: state <= LEN2;
                LEN2: begin
                    n <= length; i <= 8'd0; c <= 2'd0; same <= 1'b1;
                    if ({w, b} < 16'd2) fail(BROKEN);
                    else if (m == 8'hDB) state <= length == 0 ? MARK : QT;
                    else if (m == 8'hC4) state <= length == 0 ? MARK : HT;
                    else if (m[7:4] == 4'hC & m != 8'hC8 & m != 8'hCC) begin
                        if (m[3:1] != 0) fail(KIND); else if (length < 16'd6) fail(BROKEN); else state <= SF;
                    end
                    else if (m == 8'hDD) begin if (length != 16'd2) fail(BROKEN); else state <= RI; end
                    else if (m == 8'hEE & length >= 16'd12) state <= AP;
                    else if (m == 8'hDA) begin if (parts == 0 | length == 0) fail(BROKEN); else state <= SN; end
                    else state <= length == 0 ? MARK : PASS;
                end
                PASS: state <= after;
                // ---- DQT
                QT: begin
                    i <= 8'd0; t <= b[1:0]; wide <= b[4];
                    if (b[3:2] != 0 | b[7:5] != 0 | n_less < (b[4] ? 16'd128 : 16'd64)) fail(BROKEN); else state <= QV;
                end
                QV: if (i == (wide ? 8'd127 : 8'd63)) begin q_have[t] <= 1'b1; state <= n_less == 0 ? MARK : QT; end
                // ---- DHT
                HT: begin
                    i <= 8'd0; t <= {b[4], b[0]}; sum <= 12'd0; code <= 18'd0; last <= 17'd2;
                    if ((b & 8'hEE) != 0) fail(BROKEN);
                    else begin h_have[{b[4], b[0]}] <= 1'b0; if (n_less < 16'd16) fail(BROKEN); else state <= HC; end
                end
                HC: begin
                    sum <= sum1; code <= {code1[16:0], 1'b0}; last <= {last[15:0], 1'b0};
                    if (code1 > last) fail(BROKEN); else if (i == 8'd15) state <= HK;
                end
                HS: if (i == sum[7:0] - 8'd1) begin h_have[t] <= 1'b1; state <= n_less == 0 ? MARK : HT; end
                // ---- SOF
                SF: begin
                    if (i == 0) eight <= b == 8'd8;
                    if (i == 1 | i == 2) height <= {height[7:0], b};
                    if (i == 3 | i == 4) width <= {width[7:0], b};
                    if (i == 5) begin
                        i <= 8'd0; h2 <= 1'b0; v2 <= 1'b0; parts <= b[1:0];
                        if (!eight | height == 0 | b != 8'd1 & b != 8'd3) fail(KIND);
                        else if (width == 0 | n_less != (b[1] ? 16'd9 : 16'd3)) fail(BROKEN);
                        else state <= SFC;
                    end
                end
                SFC: begin
                    if (i == 0) ids[c] <= b;
                    if (i == 2) begin
                        i <= 8'd0; c <= c + 1'b1; q_of[c] <= b[1:0];
                        if (n_less == 0) state <= MARK;
                        if (three & c == 0) begin h2 <= w[5]; v2 <= w[1]; end
                        if (b > 8'd3) fail(BROKEN);
                        else if (three & (c == 0 ? w != 8'h11 & w != 8'h12 & w != 8'h21 & w != 8'h22 : w != 8'h11)) fail(KIND);
                    end
                end
                RI: begin restart <= {restart[7:0], b}; if (i == 1) state <= MARK; end
                AP: begin
                    if (b != (i == 0 ? "A" : i == 1 ? "d" : i == 2 ? "o" : i == 3 ? "b" : "e") & i < 5) same <= 1'b0;
                    if (i == 11) begin if (same) begin adobe <= 1'b1; adobe_rgb <= b == 0; end state <= after; end
                end
                // ---- SOS
                SN: begin
                    i <= 8'd0;
                    if (b != parts) fail(KIND); else if (n_less != (three ? 16'd9 : 16'd5)) fail(BROKEN); else state <= SC;
                end
                SC: if (i == 1) begin
                    i <= 8'd0; c <= c + 1'b1; dc_of[c] <= b[4]; ac_of[c] <= b[0];
                    if (w != ids[c]) fail(KIND);
                    else if ((b & 8'hEE) != 0 | !h_have[{1'b0, b[4]}] | !h_have[{1'b1, b[0]}] | !q_have[q_of[c]]) fail(BROKEN);
                    else if (c == parts - 1'b1) state <= S3;
                end
                S3: if (i == 2) begin rgb <= is_rgb; state <= HEAD; end
                default: ;
            endcase
        end
        if (header & state != SEARCH & !b_valid & b_end) fail(BROKEN);

        // ---- the data's bytes
        if (more) begin
            ff <= b == 8'hFF;
            if (ff & b != 8'h00 & b != 8'hFF) begin stop <= 1'b1; m <= b; end
        end
        if (byte_ & !look) begin acc <= acc | ({byte_d, 40'd0} >> have[5:0]); have <= have + 7'sd8; end
        if (fill & !b_valid & b_end) begin stop <= 1'b1; eof <= 1'b1; end

        // ---- on by an MCU
        if (advance) begin
            rest <= rest - 1'b1;
            column <= column == across - 1'b1 ? 13'd0 : column + 1'b1;
            if (column == across - 1'b1) row <= row + 1'b1;
        end

        case (state)
            HK: begin
                i <= 8'd0;
                if (sum > (t[1] ? 12'd256 : 12'd16) | {4'd0, sum} > n) fail(BROKEN);
                else if (sum == 0) begin h_have[t] <= 1'b1; state <= n == 0 ? MARK : HT; end
                else state <= HS;
            end
            HEAD: if (go) begin state <= SIZE1; error <= 2'd0; bad <= 27'd0; end else if (skip) begin state <= SEARCH; ff <= 1'b0; end
            SIZE1: begin across <= h2 ? width1[16:4] : width1[16:3]; down <= v2 ? height1[16:4] : height1[16:3]; column <= 13'd0; row <= 13'd0; next_rst <= 3'd0; state <= SIZE2; end
            SIZE2: begin rest <= across * down; begin_bits; end

            // ---- a block: a code (CODE, SHIFT) and the value behind it (VALUE), again and again
            BLOCK: begin k <= 7'd0; if (ready & through) state <= CODE; end
            CODE:  begin len <= first; if (have >= 7'sd27 | stop) state <= SHIFT; end
            SHIFT: begin acc <= acc << len; have <= have - $signed({2'b00, len}); state <= VALUE; end
            VALUE: begin
                acc <= acc << bits; have <= wrong ? 7'sd0 : have - $signed({3'b000, bits});
                if (k == 0) pred[part] <= number1;
                k <= place + 1'b1;
                state <= CODE;
                if (block_end) begin block <= block + 1'b1; state <= last_block ? NEXT : BLOCK; end
                if (wrong) begin lost <= 1'b1; error <= DATA; bad <= bad + 1'b1; state <= NEXT; end
            end

            // ---- the next MCU. After damage: count up to the next restart marker
            NEXT: begin block <= 3'd0; left <= left - 1'b1; state <= CHECK; end
            CHECK: begin
                seek <= 1'b0;
                if (rest == 0) state <= FIN;
                else if (!no_restart & left == 0) state <= RST1;
                else if (!lost) state <= BLOCK;
                else if (no_restart) begin bad <= bad + rest; state <= FIN; end
                else begin bad <= bad + 1'b1; state <= NEXT; end
            end
            // ---- the marker must follow. If not (seek): look for it
            RST1: begin
                if (!seek & !lost & have >= 7'sd8) begin error <= DATA; seek <= 1'b1; end
                else if (stop) begin
                    if (eof | (m >= 8'hD0 & m <= 8'hD9)) state <= RST2;
                    else begin error <= DATA; stop <= 1'b0; seek <= 1'b1; end
                end
                else if (lost) seek <= 1'b1;
            end
            RST2: begin
                next_rst <= m[2:0] + 1'b1;
                jump <= missing[2] ? 18'd0 : (missing[0] ? restart : 16'd0) + (missing[1] ? {restart, 1'b0} : 17'd0);
                state <= JUMP;
                if (missing != 0) error <= DATA;
                if (eof | m[3]) begin error <= DATA; bad <= bad + rest; state <= FIN; end
            end
            JUMP: begin
                jump <= jump - 1'b1;
                if (rest == 0) state <= FIN;
                else if (jump == 0) begin_bits;
                else bad <= bad + 1'b1;
            end
            FIN: if (through & idle) begin
                done <= 1'b1; stop <= 1'b0; eof <= 1'b0;
                if (stop & !eof & m == 8'hD8) found_soi; else state <= SEARCH;
            end
            default: ;
        endcase
        if (reset) begin state <= SEARCH; ff <= 1'b0; q_have <= 4'd0; h_have <= 4'd0; stop <= 1'b0; eof <= 1'b0; error <= 2'd0; bad <= 27'd0; end
    end
endmodule
