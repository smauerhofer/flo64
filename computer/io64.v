// io64.v: the 64-bit I/O port of flo64 to the 32-bit devices of flo32.
//
// The memory system's I/O port (../cpu/stage4/memsys.v: io_*) is 64 bits wide, as
// stage 4's: the aligned cell (8 bytes) that holds io_addr, byte k in bits 8k+7..8k,
// io_be with a bit for each byte (decided 2026-12-11). The devices (video, sound,
// the serial ports, ...) are flo32's, 32 bits wide behind the I/O decoder. This
// bridge turns one access of the cell into one or two of its words:
//
//   - io_be[3:0] not 0: the low word, at the cell's address + 0
//   - io_be[7:4] not 0: the high word, at the cell's address + 4
//   - both (a cell): the low word first, then the high one
//
// A byte, halfword or word access touches one word, so it costs what it did in flo32.
// A cell access is two word accesses one after the other; a cell load gets the two
// words together (the low one is kept here until the high one comes). So a 64-bit
// register is two 32-bit ones of a device, low word first: a cell store writes both
// in one instruction, the low word one access earlier than the high one.
//
// Stage 4 puts a byte, halfword or word in every lane of the cell (../cpu/stage4/
// memaccess.v), so w_wdata, the half of the cell that the word picks, holds it.
//
// The handshake on both sides is the cache's (../cpu/stage4/membus.v): sel and the
// rest held until ready. w_sel stays 1 from the first word to the second: the I/O
// decoder (iodec.v) does not show a device its sel in the tick that ends an access,
// so the second word is a new access to the device.

module io64 (
    input  wire        clk,
    input  wire        reset,          // synchronous, active high

    // ---- from the memory system: 64 bits
    input  wire        io_sel,
    input  wire        io_we,
    input  wire [7:0]  io_be,
    input  wire [15:0] io_addr,
    input  wire [63:0] io_wdata,
    output wire [63:0] io_rdata,
    output wire        io_ready,

    // ---- to the I/O decoder and the devices: 32 bits, as flo32's
    output wire        w_sel,
    output wire        w_we,
    output wire [3:0]  w_be,
    output wire [15:0] w_addr,
    output wire [31:0] w_wdata,
    input  wire [31:0] w_rdata,
    input  wire        w_ready
);
    wire need_lo = |io_be[3:0];
    wire need_hi = |io_be[7:4];

    reg        lo_done;                // the low word is done, the high one is going on
    reg [31:0] lo_q;                   // what the low word read

    wire hi = lo_done | ~need_lo;      // this access is the high word

    assign w_sel   = io_sel;
    assign w_we    = io_we;
    assign w_be    = hi ? io_be[7:4] : io_be[3:0];
    assign w_addr  = {io_addr[15:3], hi, 2'b00};
    assign w_wdata = hi ? io_wdata[63:32] : io_wdata[31:0];

    assign io_ready = w_ready & (hi | ~need_hi);
    assign io_rdata = {w_rdata, lo_done ? lo_q : w_rdata};

    always @(posedge clk)
        if (reset)
            lo_done <= 1'b0;
        else if (io_sel & w_ready) begin
            if (~hi & need_hi) begin   // the low word is in; the high one next
                lo_done <= 1'b1;
                lo_q    <= w_rdata;
            end else
                lo_done <= 1'b0;       // the access ends
        end
endmodule
