// memaccess.v: stage 4 of the flo64 pipeline, memory access.
//
// flo64: flo32's memory access with a 64-bit data port (8 byte lanes) and a fourth
// size, the cell. The rest is as in flo32.
//
//   Loads and stores go to the memory bus: the SDRAM through the cache, the mapped
//   block RAM and the I/O range, picked by the address. Stage 3 (execute) supplies the
//   address and, for a store, the data. The data a load reads goes on to stage 5
//   (writeback). Every other instruction passes straight through.
//
// ---------------------------------------------------------------- from stage 3
//   x_load, x_store   the instruction is a load / a store (never both)
//   x_size            00 = byte, 01 = halfword, 10 = word (4 bytes), 11 = cell (8 bytes)
//   x_signed          a load of a byte, halfword or word: 1 = sign-extend, 0 = zero-extend
//   x_addr            the byte address, 64 bits, worked out by stage 3
//   x_wdata           the data to store, in the low bits (bits 7..0 for a byte)
//   x_wen, x_rd       the instruction writes register x_rd (the 6-bit selector)
//   x_result          its result, for an instruction that is not a load
//   x2_*              a second register write, passed straight on to stage 5
//
// Alignment: a halfword ignores address bit 0, a word bits 1..0, a cell bits 2..0: they
// are 0 on d_addr, so the bus, the cache and the I/O always see an aligned address.
//
// ---------------------------------------------------------------- canonical addresses
// The machine decodes the low 32 bits of an address; bits 63..32 must be copies of bit
// 31 (../isa.md, Addresses). An address that is not canonical goes nowhere: no access on
// the bus, a load gives 0, a store does nothing (as an unmapped address in flo32).
//
// ---------------------------------------------------------------- the memory bus
// d_sel is 1 while a load or store to a canonical address is in x_*. The handshake is
// the cache's: the inputs are held until d_ready is 1; that tick ends the access and,
// for a load, d_rdata is valid in it. stall = d_sel & ~d_ready holds stage 3. d_addr
// is the low 32 bits of the address: the bus decodes them.
//
// The bus is 64 bits wide: d_rdata and d_wdata are the aligned cell (8 bytes) that holds
// the address, byte k in bits 8k+7 .. 8k; d_be picks the bytes a store writes. A store
// puts its byte, halfword or word in every lane of d_wdata; a load takes its lane out of
// d_rdata. (The cache's lines are 32 bytes; the SDRAM under it is 32 bits wide.)

module memaccess (
    input  wire        clk,
    input  wire        reset,          // synchronous, active high

    // from stage 3, execute
    input  wire        x_valid,
    input  wire        x_load,
    input  wire        x_store,
    input  wire [1:0]  x_size,         // 00 byte, 01 halfword, 10 word, 11 cell
    input  wire        x_signed,
    input  wire [63:0] x_addr,
    input  wire [63:0] x_wdata,
    input  wire        x_wen,
    input  wire [5:0]  x_rd,
    input  wire [63:0] x_result,
    input  wire        x2_wen,
    input  wire [1:0]  x2_sel,
    input  wire [63:0] x2_data,
    output wire        stall,          // stage 3 must hold x_*

    // the memory bus
    output wire        d_sel,
    output wire        d_we,
    output reg  [7:0]  d_be,
    output wire [31:0] d_addr,
    output reg  [63:0] d_wdata,
    input  wire [63:0] d_rdata,
    input  wire        d_ready,

    // to stage 5, writeback
    output reg         m_valid,
    output reg         m_wen,
    output reg  [5:0]  m_rd,
    output reg  [63:0] m_data,
    output reg         m2_wen,
    output reg  [1:0]  m2_sel,
    output reg  [63:0] m2_data
);
    localparam [1:0] BYTE = 2'b00, HALF = 2'b01, WORD = 2'b10;

    wire canon = (x_addr[63:32] == {32{x_addr[31]}});

    assign d_sel  = x_valid & (x_load | x_store) & canon;
    assign d_we   = x_store;
    assign d_addr = (x_size == BYTE) ? x_addr[31:0] :
                    (x_size == HALF) ? {x_addr[31:1], 1'b0} :
                    (x_size == WORD) ? {x_addr[31:2], 2'b00} : {x_addr[31:3], 3'b000};
    assign stall  = d_sel & ~d_ready;

    // ================================================================ the store lanes
    always @* begin
        case (x_size)
        BYTE: begin
            d_wdata = {8{x_wdata[7:0]}};
            d_be    = 8'b0000_0001 << x_addr[2:0];
        end
        HALF: begin
            d_wdata = {4{x_wdata[15:0]}};
            d_be    = 8'b0000_0011 << {x_addr[2:1], 1'b0};
        end
        WORD: begin
            d_wdata = {2{x_wdata[31:0]}};
            d_be    = x_addr[2] ? 8'b1111_0000 : 8'b0000_1111;
        end
        default: begin
            d_wdata = x_wdata;
            d_be    = 8'b1111_1111;
        end
        endcase
    end

    // ================================================================ the load lane
    wire [7:0]  lbyte = d_rdata >> {x_addr[2:0], 3'b000};
    wire [15:0] lhalf = d_rdata >> {x_addr[2:1], 4'b0000};
    wire [31:0] lword = x_addr[2] ? d_rdata[63:32] : d_rdata[31:0];

    reg [63:0] loaded;
    always @* begin
        if (!canon)
            loaded = 64'h0;                    // nowhere: reads 0
        else case (x_size)
        BYTE:    loaded = {{56{x_signed & lbyte[7]}},  lbyte};
        HALF:    loaded = {{48{x_signed & lhalf[15]}}, lhalf};
        WORD:    loaded = {{32{x_signed & lword[31]}}, lword};
        default: loaded = d_rdata;
        endcase
    end

    // ================================================================ to stage 5
    always @(posedge clk) begin
        if (reset)
            m_valid <= 1'b0;
        else
            m_valid <= x_valid & ~stall;
        m_wen  <= x_wen;
        m_rd   <= x_rd;
        m_data <= x_load ? loaded : x_result;
        m2_wen  <= x2_wen;
        m2_sel  <= x2_sel;
        m2_data <= x2_data;
    end
endmodule
