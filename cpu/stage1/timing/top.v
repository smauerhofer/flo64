// top.v: the processor (../../cpu.v) between registers, only to see its size and speed on the
// chip (make timing). With the boot RAM; the caches and the devices are registers fed with any
// bits, and the results are XORed down to one pin.
module top (
    input  wire clk,
    input  wire si,
    output reg  so
);
    reg [399:0] sr, q;
    always @(posedge clk) begin sr <= {sr[398:0], si}; q <= sr; end

    wire         line_sel, b_sel, b_we, b_line, io_sel, io_we;
    wire [31:5]  line_addr, next_line;
    wire [31:3]  b_addr;
    wire [7:0]   b_be;
    wire [255:0] b_wdata, line_data, b_rdata, ra_rdata, rb_rdata;
    wire [1:0]   io_size;
    wire [20:0]  io_addr;
    wire [63:0]  io_wdata;
    wire [12:0]  st;
    wire         line_ready, b_ready, ra_sel, rb_sel, l_sel, m_sel, ra_ready, rb_ready;
    cpu dut (
        .clk(clk), .reset(q[0]), .line_sel(line_sel), .line_addr(line_addr), .line_data(line_data),
        .line_ready(line_ready), .next_line(next_line), .irq(q[2]), .irq_num(q[8:3]), .irq_live(q[9]),
        .boot_lock(q[10]), .b_sel(b_sel), .b_we(b_we), .b_line(b_line), .b_addr(b_addr), .b_be(b_be),
        .b_wdata(b_wdata), .b_rdata(b_rdata), .b_ready(b_ready), .q_index(), .q_addr(), .q_hit(q[80]), .q_cell(q[207:144]), .snoop(), .io_sel(io_sel), .io_we(io_we),
        .io_size(io_size), .io_addr(io_addr), .io_wdata(io_wdata), .io_rdata(q[75:12]), .io_ready(q[76]),
        .io_full(q[77]), .st(st));
    bus bus (
        .line_sel(line_sel), .line_addr(line_addr), .line_data(line_data), .line_ready(line_ready),
        .b_sel(b_sel), .b_addr(b_addr), .b_rdata(b_rdata), .b_ready(b_ready),
        .ra_sel(ra_sel), .ra_rdata(ra_rdata), .ra_ready(ra_ready), .rb_sel(rb_sel), .rb_rdata(rb_rdata), .rb_ready(rb_ready),
        .l_sel(l_sel), .l_rdata(q[399:144]), .l_ready(q[78]), .m_sel(m_sel), .m_rdata(q[399:144]), .m_ready(q[79]));
    bootram boot (
        .clk(clk), .reset(q[0]), .a_sel(ra_sel), .a_addr(line_addr[15:5]), .a_rdata(ra_rdata), .a_ready(ra_ready),
        .b_sel(rb_sel), .b_we(b_we), .b_line(b_line), .b_addr(b_addr[15:3]), .b_be(b_be), .b_wdata(b_wdata),
        .b_rdata(rb_rdata), .b_ready(rb_ready));

    reg  [127:0] o;
    reg  [15:0]  o2;
    integer i;
    always @(posedge clk) begin
        o  <= b_wdata[127:0] ^ b_wdata[255:128] ^ {io_wdata, io_addr, io_size, io_we, io_sel, st, 26'd0}
            ^ {line_sel, line_addr, b_sel, b_we, b_line, b_addr, b_be, 31'd0, l_sel, m_sel, next_line[31:5]};
        for (i = 0; i < 16; i = i + 1) o2[i] <= ^o[8*i +: 8];
        so <= ^o2;
    end
endmodule
