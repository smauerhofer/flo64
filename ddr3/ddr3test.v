// ddr3test.v: the DDR3 alone on the board (docs/plan.md, step 1.4; ddr3.md). It writes every line of the
// 1 GB with a value made from its address, reads all of them, and reports on the serial port; then again
// with all bits the other way round, for ever. Between them the byte masks: one byte of 32 lines each.
//   ADDRESS_BITS: how many lines are tested, 2 ^ ADDRESS_BITS (25: all; fewer in the simulation).
module ddr3test #(
    parameter ADDRESS_BITS = 25,
    parameter [19:0] DIV = 20'd6944             // the serial port's bit in 1/16 ticks: 50 MHz / 115200
) (
    input  wire         clk,
    input  wire         reset,
    output wire         uart_tx,
    output reg          sel,
    output reg          we,
    output reg  [29:5]  addr,
    output reg  [255:0] wdata,
    output reg  [31:0]  bytes,
    input  wire         take,
    input  wire         rvalid,
    input  wire [255:0] rdata,
    input  wire         ready,
    input  wire         error
);
    // ================================================================ a line's value
    function [255:0] value(input [24:0] a, input turn);
        integer k;
        for (k = 0; k < 8; k = k + 1)
            value[32*k +: 32] = {k[2:0], a, 4'h5} ^ {a[15:0], a[24:9]} ^ {32{turn}};
    endfunction

    // ================================================================ the report
    // A text of 48 characters; 80 .. 8F and 90 .. 97 in it are hex digits of what was found.
    localparam [2:0] HELLO = 0, FILL = 1, READ = 2, MASKS = 3, MASKS2 = 4, SAY = 5, WAIT = 6;
    reg  [2:0]   state;
    reg          turn, going;                      // going: an order or its answer is on its way
    reg  [25:0]  n;
    reg  [31:0]  bad, pins, ticks;                 // wrong lines, the data pins that differ, the time
    reg  [5:0]   at;
    wire [255:0] want  = value(addr[29:5], turn);
    reg          check, count, count_e;            // the two steps of a comparison
    reg  [255:0] differ;
    reg  [31:0]  pins_now;
    reg          bad_e;
    integer      j;
    always @* begin
        pins_now = 32'd0;
        for (j = 0; j < 8; j = j + 1) pins_now = pins_now | differ[32*j +: 32];
    end
    wire [8*48-1:0] text = (state == HELLO) ? {"\015\nflo64 DDR3 test: calibrated                  \015\n"} :
        {"wrong lines ", 8'h80, 8'h81, 8'h82, 8'h83, 8'h84, 8'h85, 8'h86, 8'h87, "  pins ", 8'h90, 8'h91, 8'h92, 8'h93,
         8'h94, 8'h95, 8'h96, 8'h97, (bad == 0) ? "  good     " : "  FAILED   ", "\015\n"};
    wire [7:0]   c     = text[8*(47 - at) +: 8];
    wire [31:0]  shown = c[4] ? pins : bad;
    wire [3:0]   digit = shown[4*(7 - c[2:0]) +: 4];
    wire [7:0]   out   = c[7] ? ((digit < 10) ? 8'h30 + digit : 8'h37 + digit) : c;
    wire         busy;
    wire         saying = (state == HELLO & ready) | (state == SAY);
    reg          send;
    uart_tx tx (.clk(clk), .reset(reset), .div(DIV), .send(send), .data(out), .tx(uart_tx), .busy(busy));

    // ================================================================ the test
    wire last = (n == (26'd1 << ADDRESS_BITS) - 1);
    always @(posedge clk) begin
        send  <= 1'b0;
        check <= 1'b0;
        ticks <= ticks + 1'b1;
        if (check) differ <= rdata ^ want;
        pins    <= pins | pins_now;
        count   <= check;
        count_e <= (count_e & !check) | error;     // (error comes with rvalid, a tick before check)
        if (count & ((pins_now != 32'd0) | bad_e)) bad <= bad + 1'b1;
        if (check) bad_e <= count_e;
        if (sel & take) sel <= 1'b0;
        case (state)
            FILL: if (!sel) begin                  // write all
                sel <= 1'b1; we <= 1'b1; bytes <= 32'hFFFF_FFFF; addr <= n[24:0]; wdata <= value(n[24:0], turn);
                n <= last ? 26'd0 : n + 1'b1;
                if (last) state <= MASKS;
            end
            MASKS: if (!sel) begin                 // lines 0 .. 31: spoil all but one byte, ...
                sel <= 1'b1; we <= 1'b1; bytes <= ~(32'd1 << n[4:0]); addr <= n[24:0]; wdata <= ~value(n[24:0], turn);
                n <= (n == 31) ? 26'd0 : n + 1'b1;
                if (n == 31) state <= MASKS2;
            end
            MASKS2: if (!sel) begin                // ... and put these right, without the one
                sel <= 1'b1; we <= 1'b1; bytes <= ~(32'd1 << n[4:0]); addr <= n[24:0];
                wdata <= value(n[24:0], turn) ^ (256'hFF << {n[4:0], 3'd0});
                n <= (n == 31) ? 26'd0 : n + 1'b1;
                if (n == 31) state <= READ;
            end
            READ: if (!sel & !going & !check & !count) begin
                if (n[25] | (n == (26'd1 << ADDRESS_BITS))) begin state <= SAY; at <= 6'd0; end
                else begin sel <= 1'b1; we <= 1'b0; addr <= n[24:0]; going <= 1'b1; n <= n + 1'b1; end
            end else if (rvalid) begin going <= 1'b0; check <= 1'b1; end
            WAIT: if (!busy & !send) begin
                state <= FILL; n <= 26'd0; bad <= 32'd0; pins <= 32'd0; differ <= 256'd0; turn <= !turn;
            end
            default: if (saying & !busy & !send) send <= 1'b1;
        endcase
        if (send) begin
            at <= at + 1'b1;
            if (at == 6'd47) begin at <= 6'd0; state <= WAIT; end
        end
        if (reset) begin
            state <= HELLO; sel <= 1'b0; n <= 26'd0; turn <= 1'b1; going <= 1'b0; at <= 6'd0; send <= 1'b0;
            bad <= 32'd0; pins <= 32'd0; differ <= 256'd0; check <= 1'b0; count <= 1'b0; count_e <= 1'b0; bad_e <= 1'b0;
        end
    end
endmodule
