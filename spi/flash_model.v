// flash_model.v: a model of the board's SPI flash (W25Q64 or W25Q128 class), for the test benches, after flo32's.
// SPI mode 0: MOSI is taken at the rising edge of SCLK, MISO changes at the falling one. It knows
//   $FF          nothing (it ends the continuous reading of the dual and quad modes)
//   $AB          wakes it up; `wake` ns later it listens again
//   $9F          its number: $EF, $40, $18
//   $05          its status, again and again; bit 0 = 1 while it is busy
//   $03 a a a    READ from the address on, for as long as /CS is low
// Everything else is counted in `strange` (a loader or a test must never write): also a command while it sleeps,
// wakes up or is busy, one that ends in the middle of a byte, and a /CS that is high for less than 50 ns.
//
// It holds SIZE bytes from BASE on; the rest reads as $FF, as erased. The bench may set mem, present, asleep, wake and polls:
// that many looks at the status say busy.
`timescale 1ns/1ps
module flash_model #(
    parameter [23:0] BASE    = 24'h600000,
    parameter        SIZE    = 65536
) (
    input  wire sclk,
    input  wire cs_n,
    input  wire mosi,
    output wire miso
);
    reg [7:0]  mem [0:SIZE-1];
    reg        present = 1, asleep = 0, reading = 0;
    integer    wake = 3000, polls = 0, strange = 0, bytes_read = 0, i;
    initial for (i = 0; i < SIZE; i = i + 1) mem[i] = 8'hFF;

    reg [7:0]  in = 0, out = 8'hFF, cmd = 8'hFF;
    reg [23:0] addr = 0;
    integer    bits = 0, bytes = 0;
    time       up = 0, ready = 0;
    assign miso = (!present | cs_n) ? 1'b1 : out[7];

    always @(negedge cs_n) begin
        if (present && $time > 0 && $time - up < 50) strange = strange + 1;
        bits = 0; bytes = 0; reading = 0; out = 8'hFF; cmd = 8'hFF;
    end
    always @(posedge cs_n) if (present && $time > 0) begin
        up = $time;
        // a reset may end a READ anywhere, but no other command
        if (bits != 0 && !reading) strange = strange + 1;
        if (bytes > 0 && bits == 0 && cmd == 8'hAB) begin if (asleep) ready = $time + wake; asleep = 0; end
    end
    always @(posedge sclk) if (!cs_n && present) begin
        in = {in[6:0], mosi};
        bits = (bits + 1) % 8;
        if (bits == 0) begin
            bytes = bytes + 1;
            if (bytes == 1) begin
                cmd = in;
                if (cmd != 8'hFF && cmd != 8'hAB && cmd != 8'h9F && cmd != 8'h05 && cmd != 8'h03) begin
                    strange = strange + 1; $display("\n<the flash: command %h>", cmd);
                end
                if (cmd != 8'hFF && cmd != 8'hAB && (asleep || $time < ready)) begin
                    strange = strange + 1; $display("\n<the flash sleeps>"); cmd = 8'hFF;
                end
                if (polls > 0 && (cmd == 8'h03 || cmd == 8'h9F)) begin
                    strange = strange + 1; $display("\n<the flash is busy>"); cmd = 8'hFF;
                end
            end else if (bytes <= 4 && cmd == 8'h03) begin
                addr = {addr[15:0], in};
                reading = (bytes == 4);
            end
        end
    end
    always @(negedge sclk) if (!cs_n && present) begin
        out = {out[6:0], 1'b1};
        if (bits == 0 && bytes > 0) case (cmd)
            8'h9F:   out = (bytes == 1) ? 8'hEF : (bytes == 2) ? 8'h40 : (bytes == 3) ? 8'h18 : 8'hFF;
            8'h05:   begin out = (polls > 0) ? 8'h03 : 8'h00; if (polls > 0) polls = polls - 1; end
            8'h03:   if (reading) begin
                         out = (addr >= BASE && addr - BASE < SIZE) ? mem[addr - BASE] : 8'hFF;
                         addr = addr + 1; bytes_read = bytes_read + 1;
                     end
            default: ;
        endcase
    end
endmodule
