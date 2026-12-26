// check.v: the checks of the flo64 processor, at the start of stage 4 (../cpu.md, "The
// checks"), and EADDR. A failing check: fault = 1 and its exception's number, in the first
// tick of the instruction in stage 4; it then writes nothing, and execute takes back
// what it has changed.
//
//   in this order: a stack limit (8 .. 13, found by limits.v), CONS with the heap full (4), an
//   address that is not a multiple of the size (2), an address with nothing behind it (3).
//   A long instruction has all its addresses here in its first step: x_addr, and x_addr2
//   (x_two) for the other stack's cell of LPUSH, LPOP, CONS.
//   ROT, DROT load a cell and store it in their second step: x_again, so it is checked as a
//   store already in the first.
//   CONS: x_addr is L, the cell's address + 1.
//
//   Later, when a device has answered a store with "no room": 7, the blitter 14.
//
// EADDR: the address that failed, for 2, 3, 7 and 14; not when an INTR or EXC itself fails
// (x_vec): then the first one stays.

module check (
    input  wire        clk,
    input  wire        reset,
    input  wire        boot_lock,      // the boot RAM is read-only
    input  wire        x_valid,
    input  wire        x_load,
    input  wire        x_store,
    input  wire        x_again,
    input  wire        x_cons,
    input  wire        x_two,
    input  wire        x_stack,        // a push or pop: 8 bytes, never in the I/O
    input  wire        x_vec,
    input  wire        x_full,         // CONS: L > HLIM
    input  wire        x_past,         // a stack limit is passed (limits.v),
    input  wire [3:0]  x_limit,        // and which: the exception
    input  wire [1:0]  x_size,
    input  wire [63:0] x_addr,
    input  wire [31:0] x_addr2,
    input  wire        io_fault,       // a device had no room for a store (memaccess.v)
    input  wire        io_blit,        // it was the blitter
    output wire        fault,
    output wire [7:0]  fault_n,
    output reg  [63:0] eaddr
);
    wire access = x_load | x_store | x_cons;

    reg bad;                           // not a multiple of the size
    always @*
        if (x_cons) bad = (x_addr[3:0] != 4'd1);
        else case (x_size)
            2'd0:    bad = 1'b0;
            2'd1:    bad = x_addr[0];
            2'd2:    bad = (x_addr[1:0] != 2'd0);
            default: bad = (x_addr[2:0] != 3'd0);
        endcase
    wire bad2 = x_two & (x_addr2[2:0] != 3'd0);

    // boot RAM and DDR3, or the I/O
    wire none  = (x_addr[63:32] != 32'h0)
               | !((x_addr[31:30] == 2'b00) | ((x_addr[31:21] == 11'b0111_0000_000) & !x_stack))
               | ((x_store | x_again | x_cons) & boot_lock & (x_addr[31:16] == 16'h0));
    wire none2 = x_two & (x_addr2[31:30] != 2'b00);

    wire two   = access & (bad | bad2);
    wire three = access & (none | none2);
    wire heap  = x_cons & x_full;
    assign fault   = x_valid & (x_past | heap | two | three | io_fault);
    assign fault_n = {4'd0, x_past ? x_limit : heap ? 4'd4 : two ? 4'd2 : three ? 4'd3 : io_blit ? 4'd14 : 4'd7};

    wire second = two ? !bad : three & !none;  // it is the second address
    always @(posedge clk)
        if (reset) eaddr <= 64'h0;
        else if (x_valid & !x_past & !heap & (two | three | io_fault) & !x_vec)
            eaddr <= second ? {32'h0, x_addr2} : x_cons ? x_addr - 64'd1 : x_addr;
endmodule
