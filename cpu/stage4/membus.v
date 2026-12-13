// membus.v: the memory bus of the flo64 processor.
//
// flo64: flo32's bus with a 64-bit data master (8 byte lanes), 32-byte lines, the
// block RAM a line wide and a 64-bit I/O port (decided 2026-12-11). The rest is as in
// flo32.
//
//   Two masters: stage 4 (memory access, 64-bit cells) and stage 1 (fetch, 32-byte
//   lines). Stage 4 has priority over stage 1.
//   Three slaves, picked by the address: the SDRAM (through the cache), the mapped
//   block RAM (bram.v, inside this module) and the I/O range.
//
// ---------------------------------------------------------------- the address map
// The bus sees the low 32 bits of the address; stage 4 has already turned away the
// addresses that are not canonical (../isa.md, Addresses), so 0xF000_0000 here is
// 0xFFFF_FFFF_F000_0000 to the program.
//
//   0x0000_0000 - 0x007F_FFFF   SDRAM, 8 MB, through the cache
//   BRAM_BASE   + 2^BRAM_BITS   block RAM (default 0xF000_0000 - 0xF000_3FFF, 16 KB)
//   0xFFFF_0000 - 0xFFFF_FFFF   I/O, 64 KB (io_addr = bits 15..0)
//   anything else               nothing: reads 0, writes are ignored, done in 2 ticks
//
// ---------------------------------------------------------------- the masters
// Both use the cache's handshake: the master sets its sel and the rest and holds them
// until its ready is 1; that tick ends the access, and the data read is valid in it.
//
//   stage 4: d_sel, d_we, d_be (8 bits), d_addr, d_wdata (64)  ->  d_rdata, d_ready
//   stage 1: line_sel, line_addr[31:5] (reads only)            ->  line_data, line_ready
//
// When both ask in the same tick, stage 4 gets the bus. An access that has started is
// never broken off: if stage 1 already has the bus, stage 4 waits until its line is
// in, then goes first.
//
// ---------------------------------------------------------------- the slaves
// They all answer with a whole line, rline: the cache gives the line it holds (its
// cpu_rline), the block RAM is a line wide, the I/O gives its cell in all 4 places.
// Stage 4 takes its cell out of the line with d_addr[4:3].
//
//   cache:  c_sel, c_we, c_be (8), c_addr[22:0], c_wdata (64)  ->  c_rline, c_ready
//   I/O:    io_sel, io_we, io_be (8), io_addr[15:0], io_wdata (64)  ->  io_rdata (64), io_ready
//
// The I/O is 64 bits wide, as stage 4's port: the same cell, the same 8 byte lanes.
// A device answers with the aligned cell that holds io_addr (byte k in bits
// 8k+7..8k) and writes the bytes io_be picks; a byte, halfword or word store comes in
// every lane, as from stage 4. So a device may be 8 bits, 32 bits or 64 bits wide:
// it puts its value in its lanes and looks at io_be.
//
// A slave sees the same handshake: its inputs are held from sel until its ready.
//
// ---------------------------------------------------------------- timing
// d_ready ends stage 4's access and so the processor's stall: it is on the
// processor's critical path. No slave answers in the first tick of an access (the
// cache and the block RAM 1 tick after sel at the earliest, the I/O through its
// register), so the answer is only taken from the second tick on, when owner is set:
// then owner says whose access it is, and slave (a register, the address decode of
// the tick before, the same address) which slave answers. The master multiplexer and
// the address decode are off the ready's path. An address where nothing is answers in
// the second tick (it was the first).

module membus #(
    parameter [31:0] BRAM_BASE = 32'hF000_0000,   // aligned to 2^BRAM_BITS
    parameter        BRAM_BITS = 14,              // 16 KB
    parameter        BRAM_INIT = ""
) (
    input  wire         clk,
    input  wire         reset,          // synchronous, active high

    // master: stage 4, memory access
    input  wire         d_sel,
    input  wire         d_we,
    input  wire [7:0]   d_be,
    input  wire [31:0]  d_addr,
    input  wire [63:0]  d_wdata,
    output wire [63:0]  d_rdata,
    output wire         d_ready,

    // master: stage 1, fetch
    input  wire         line_sel,
    input  wire [31:5]  line_addr,
    output wire [255:0] line_data,
    output wire         line_ready,

    // slave: the cache
    output wire         c_sel,
    output wire         c_we,
    output wire [7:0]   c_be,
    output wire [22:0]  c_addr,
    output wire [63:0]  c_wdata,
    input  wire [255:0] c_rline,
    input  wire         c_ready,

    // slave: the I/O
    output wire         io_sel,
    output wire         io_we,
    output wire [7:0]   io_be,
    output wire [15:0]  io_addr,
    output wire [63:0]  io_wdata,
    input  wire [63:0]  io_rdata,
    input  wire         io_ready
);
    // ================================================================ who has the bus
    // owner: the master whose access is going on (NONE between accesses). grant: who
    // has it in this tick: the owner, or, when there is none, stage 4 before stage 1.
    localparam [1:0] NONE = 2'd0, DATA = 2'd1, FETCH = 2'd2;

    reg  [1:0] owner;
    wire [1:0] grant = (owner != NONE) ? owner :
                       d_sel           ? DATA  :
                       line_sel        ? FETCH : NONE;

    // the bus: what the master with the grant asks for
    wire         b_sel   = (grant != NONE);
    wire         b_we    = (grant == DATA) & d_we;
    wire [31:0]  b_addr  = (grant == DATA) ? d_addr : {line_addr, 5'b00000};
    wire [7:0]   b_be    = d_be;
    wire [63:0]  b_wdata = d_wdata;

    // ================================================================ which slave
    wire to_sdram = (b_addr[31:23] == 9'd0);
    wire to_bram  = (b_addr[31:BRAM_BITS] == BRAM_BASE[31:BRAM_BITS]);
    wire to_io    = (b_addr[31:16] == 16'hFFFF);

    // the cache
    assign c_sel   = b_sel & to_sdram;
    assign c_we    = b_we;
    assign c_be    = b_be;
    assign c_addr  = b_addr[22:0];
    assign c_wdata = b_wdata;

    // the block RAM: the cell goes in its place in the line
    wire         m_sel = b_sel & to_bram;
    wire [255:0] m_rline;
    wire         m_ready;
    bram #(.BITS(BRAM_BITS), .INIT(BRAM_INIT)) block_ram (
        .clk(clk), .reset(reset),
        .sel(m_sel), .we(b_we), .be({24'h0, b_be} << {b_addr[4:3], 3'b000}),
        .addr(b_addr[BRAM_BITS-1:5]), .wdata({4{b_wdata}}),
        .rline(m_rline), .ready(m_ready)
    );

    // the I/O: 64 bits, as stage 4
    assign io_sel   = b_sel & to_io;
    assign io_we    = b_we;
    assign io_be    = b_be;
    assign io_addr  = b_addr[15:0];
    assign io_wdata = b_wdata;

    // ================================================================ the answer
    // from the second tick of an access on (see timing): owner and slave are registers
    localparam [1:0] SL_NONE = 2'd0, SL_SDRAM = 2'd1, SL_BRAM = 2'd2, SL_IO = 2'd3;
    reg [1:0] slave;
    always @(posedge clk)
        slave <= to_sdram ? SL_SDRAM : to_bram ? SL_BRAM : to_io ? SL_IO : SL_NONE;

    wire started = (owner != NONE);
    wire b_ready = started & ((slave == SL_SDRAM) ? c_ready :
                              (slave == SL_BRAM)  ? m_ready :
                              (slave == SL_IO)    ? io_ready : 1'b1);
    wire [255:0] b_rline = (slave == SL_SDRAM) ? c_rline : (slave == SL_BRAM) ? m_rline :
                           (slave == SL_IO)    ? {4{io_rdata}} : 256'h0;

    assign d_ready    = (owner == DATA)  & b_ready;
    assign line_ready = (owner == FETCH) & b_ready;
    assign d_rdata    = b_rline[{d_addr[4:3], 6'b000000} +: 64];
    assign line_data  = b_rline;

    // the owner keeps the bus until its ready
    always @(posedge clk)
        if (reset)        owner <= NONE;
        else if (b_ready) owner <= NONE;
        else              owner <= grant;
endmodule
