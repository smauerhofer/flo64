// model.v: for simulation only, in place of Gowin's DDR3 controller (which is encrypted) and pll.v. ddr3.md.
//   It behaves as the controller's user port: ready after a time, not always ready for an order, a read
//   takes 16 to 40 ticks, and now and then much longer (a refresh); the lines of reads close together come close together, in order.
//   It checks how it is asked: an order and a write's data only in a tick in which the controller is ready for them. The chips' pins are not simulated.
//   What was never written reads as a value made from its address.
`timescale 1ns/1ps
module ddr3_pll (input wire clk, input wire reset, input wire run, output wire clk400, output reg lock);
    assign clk400 = 1'b0;
    initial lock = 0;
    always @(posedge clk) lock <= !reset;
endmodule

module DDR3_Memory_Interface_Top (
    input  wire         clk, memory_clk, pll_lock, rst_n,
    output wire         pll_stop,
    output reg          clk_out,
    output wire         ddr_rst,
    output reg          init_calib_complete,
    output reg          cmd_ready,
    input  wire [2:0]   cmd,
    input  wire         cmd_en,
    input  wire [28:0]  addr,
    output reg          wr_data_rdy,
    input  wire [255:0] wr_data,
    input  wire         wr_data_en, wr_data_end,
    input  wire [31:0]  wr_data_mask,
    output reg  [255:0] rd_data,
    output reg          rd_data_valid,
    output wire         rd_data_end,
    input  wire         sr_req, ref_req, burst,
    output wire         sr_ack, ref_ack,
    output wire [14:0]  O_ddr_addr,
    output wire [2:0]   O_ddr_ba,
    output wire         O_ddr_cs_n, O_ddr_ras_n, O_ddr_cas_n, O_ddr_we_n, O_ddr_clk, O_ddr_clk_n, O_ddr_cke, O_ddr_odt, O_ddr_reset_n,
    output wire [3:0]   O_ddr_dqm,
    inout  wire [31:0]  IO_ddr_dq,
    inout  wire [3:0]   IO_ddr_dqs, IO_ddr_dqs_n
);
    assign pll_stop = 1'b1;
    assign ddr_rst = 1'b0;
    assign rd_data_end = rd_data_valid;
    initial begin clk_out = 0; init_calib_complete = 0; cmd_ready = 0; wr_data_rdy = 0; rd_data_valid = 0; end
    always #4.93 clk_out = !clk_out;               // 101 MHz, not in step with clk

    // the lines that were written, found by their address
    localparam PLACES = 262144;
    reg  [24:0]  place [0:PLACES-1];
    reg          taken [0:PLACES-1];
    reg  [255:0] store [0:PLACES-1];
    integer      pi, n_taken = 0, i, wrong = 0, seed = 77, calib = 0, reads = 0, writes = 0, now = 0, last = 0, most = 0;
    reg          silent = 0;                       // a bench may let reads be lost
    integer      slow = 0;                         // and make every line take so many ticks more
    // the reads on their way: their lines, as they were when the order came, and the tick in which each comes out
    reg  [255:0] queue [0:15];
    integer      due [0:15], head = 0, n = 0;
    // a write whose order or data has not come yet
    reg          w_order = 0, w_data = 0;
    reg  [24:0]  w_addr;
    reg  [255:0] w_line;
    reg  [31:0]  w_mask;
    reg  [255:0] line;
    initial for (pi = 0; pi < PLACES; pi = pi + 1) taken[pi] = 0;
    reg          varied = 0;                       // 1: what was never written is cellat, another value in every word (../display/video_tb.v)
    // a value made of the address; as cells of text from 3C00_0000 on
    function [31:0] cellat(input [29:0] a);
        reg [31:0] h;
        begin
            h = {a[29:2], 2'b11} * 32'h9E37_79B1; h = h ^ (h >> 15) ^ (h << 7);
            if (a[29:21] == 9'h1E0) case (a[20:19])                // the flag GFX of a cell: any, none, few, all
                2'd0: ; 2'd1: h[13] = 0; 2'd2: h[13] = h[13] & (a[9:5] == 5'd9); default: h[13] = 1;
            endcase
            if (a[29:21] == 9'h1E9) case (a[20:19])                // sprites: any, all or nothing of each pixel, of each byte; whole lines
                2'd0: ; 2'd1: h[31:24] = {8{h[31]}}; 2'd2: h = h & {{8{h[31]}}, {8{h[22]}}, {8{h[13]}}, {8{h[4]}}}; default: h = (a[7:5] == 3'd2) ? 32'd0 : h | 32'hFF00_0000;
            endcase
            cellat = h;
        end
    endfunction
    task find(input [24:0] a);
        begin
            pi = (a ^ (a >> 13)) & (PLACES - 1);
            while (taken[pi] && place[pi] !== a) pi = (pi + 1) & (PLACES - 1);
            line = taken[pi] ? store[pi] : {8{{7'h55, a} ^ 32'h1234_5678}};
            if (varied & !taken[pi]) for (i = 0; i < 8; i = i + 1) line[32*i +: 32] = cellat({a, 5'd0} + 4 * i);
        end
    endtask
    always @(posedge clk_out) begin
        rd_data_valid <= 1'b0;
        rd_data <= {256{1'bx}};
        calib = (rst_n & pll_lock) ? calib + 1 : 0;
        init_calib_complete <= (calib > 200);
        now = now + 1;
        cmd_ready   <= (($random(seed) & 7) != 0) & (n < 12);
        wr_data_rdy <= ($random(seed) & 7) != 0;
        if (n != 0 && due[head] <= now) begin
            rd_data_valid <= 1'b1; rd_data <= queue[head]; head = (head + 1) & 15; n = n - 1;
        end
        if ((cmd_en & !cmd_ready) | (wr_data_en & !wr_data_rdy)) begin $display("ddr3 model: WRONG, an order without ready"); wrong = wrong + 1; end
        if ((cmd_en === 1'bx) | (wr_data_en === 1'bx) | (wr_data_end !== wr_data_en) | ((cmd_en | wr_data_en) & !init_calib_complete))
            begin $display("ddr3 model: WRONG signals"); wrong = wrong + 1; end
        if (cmd_en & cmd_ready) begin
            if ((^addr === 1'bx) | (addr[2:0] != 0) | addr[28] | (cmd > 3'd1) | w_order | (w_data & (cmd == 3'd1)))
                begin $display("ddr3 model: WRONG order, %h %h", cmd, addr); wrong = wrong + 1; end
            if (cmd == 3'd1) begin
                find(addr[27:3]); reads = reads + 1;
                if (!silent) begin
                    // 16 to 40 ticks, a refresh now and then; the lines of orders close together come close together
                    last = (now + 16 + slow > last) ? now + 16 + slow + ($unsigned($random(seed)) % 24) + ((($random(seed) & 31) == 0) ? 40 : 0)
                                                    : last + 1 + ((($random(seed) & 7) == 0) ? 3 : 0);
                    queue[(head + n) & 15] = line; due[(head + n) & 15] = last; n = n + 1;
                    if (n > most) most = n;
                end
            end else begin w_order = 1; w_addr = addr[27:3]; end
        end
        if (wr_data_en & wr_data_rdy) begin w_data = 1; w_line = wr_data; w_mask = wr_data_mask; end
        if (w_order & w_data) begin
            w_order = 0; w_data = 0; writes = writes + 1;
            find(w_addr);
            for (i = 0; i < 32; i = i + 1) if (!w_mask[i]) line[8*i +: 8] = w_line[8*i +: 8];
            if (!taken[pi]) begin taken[pi] = 1; place[pi] = w_addr; n_taken = n_taken + 1; end
            store[pi] = line;
            if (n_taken > PLACES - 100) begin $display("ddr3 model: full"); $finish; end
        end
    end
endmodule
