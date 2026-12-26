// i2c_model.v: an I2C device for the simulation, as an EEPROM or a clock chip: 256 bytes, the first byte written is the
// address, each further byte goes to the next one, and reading goes on from there. It does not acknowledge a byte for $EE.
`timescale 1ns/1ps
module i2c_model #(parameter [6:0] ADDRESS = 7'h68, parameter HOLD = 50) (inout wire scl, inout wire sda);
    reg [7:0]  mem [0:255];
    reg        low = 0, present = 1, rw = 0, ack = 0, end_ = 0;
    reg [7:0]  ptr = 0, sh = 0, d = 0;
    reg [2:0]  st = 0;                      // 0 nothing, 1 the device's address, 2 the byte's, 3 it is written, 4 it is read
    integer    n = 0;
    assign sda = low ? 1'b0 : 1'bz;
    always @(negedge sda) if (scl === 1'b1) begin st = 1; n = 0; low = 0; end
    always @(posedge sda) if (scl === 1'b1) begin st = 0; low = 0; end
    always @(posedge scl) if (st != 0) begin
        if (n < 8) sh = {sh[6:0], sda !== 1'b0}; else end_ = (sda !== 1'b0);
        n = n + 1;
    end
    always @(negedge scl) if (st != 0) begin
        #(HOLD);
        if (n == 8 && st != 4) begin
            ack = (st == 1) ? present && sh[7:1] == ADDRESS : (st == 2) ? 1'b1 : ptr != 8'hEE;
            if (st == 1) rw = sh[0];
            if (st == 2) ptr = sh;
            if (st == 3 && ack) begin mem[ptr] = sh; ptr = ptr + 1; end
            low = ack;
        end else if (n >= 9) begin
            n = 0; low = 0;
            if (st == 4) begin ptr = ptr + 1; if (end_) st = 0; end
            else if (!ack) st = 0;
            else st = (st == 1) ? (rw ? 4 : 2) : 3;
        end
        if (st == 4) begin if (n == 0) d = mem[ptr]; low = (n < 8) && !d[7 - n]; end
    end
endmodule
