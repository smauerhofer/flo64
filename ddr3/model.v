// model.v: for simulation only, in place of Gowin's DDR3 controller (which is encrypted) and pll.v. ddr3.md.
//   It behaves as the controller's user port: ready after a time, not always ready for an order, a read
//   takes 16 to 40 ticks, and now and then much longer (a refresh). It checks how it is asked: an order only
//   a tick after both ready were 1, a write with its data. The chips' pins are not simulated.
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
    integer      pi, n_taken = 0, i, wrong = 0, seed = 77, left = 0, calib = 0, reads = 0, writes = 0;
    reg          reading = 0, silent = 0;          // silent: a bench may let a read be lost
    reg          was_ready = 0;
    reg  [255:0] line, next;
    initial for (pi = 0; pi < PLACES; pi = pi + 1) taken[pi] = 0;
    task find(input [24:0] a);
        begin
            pi = (a ^ (a >> 13)) & (PLACES - 1);
            while (taken[pi] && place[pi] !== a) pi = (pi + 1) & (PLACES - 1);
            line = taken[pi] ? store[pi] : {8{{7'h55, a} ^ 32'h1234_5678}};
        end
    endtask
    always @(posedge clk_out) begin
        rd_data_valid <= 1'b0;
        rd_data <= {256{1'bx}};
        calib = (rst_n & pll_lock) ? calib + 1 : 0;
        init_calib_complete <= (calib > 200);
        was_ready <= cmd_ready & wr_data_rdy & init_calib_complete;
        cmd_ready   <= ($random(seed) & 7) != 0;
        wr_data_rdy <= ($random(seed) & 7) != 0;
        if (reading) begin
            left = left - 1;
            if (left == 0) begin reading = 0; rd_data_valid <= !silent; rd_data <= next; end
        end
        if (cmd_en) begin
            if (!was_ready | reading | (^addr === 1'bx) | (addr[2:0] != 0) | addr[28] | (wr_data_en !== (cmd == 3'd0)) | (wr_data_end !== wr_data_en) | (cmd > 3'd1))
                begin $display("ddr3 model: WRONG order, %h %h", cmd, addr); wrong = wrong + 1; end
            find(addr[27:3]);
            if (cmd == 3'd1) begin
                reading = 1; next = line; reads = reads + 1;
                left = 16 + ($unsigned($random(seed)) % 24) + ((($random(seed) & 31) == 0) ? 40 : 0);
            end else begin
                writes = writes + 1;
                for (i = 0; i < 32; i = i + 1) if (!wr_data_mask[i]) line[8*i +: 8] = wr_data[8*i +: 8];
                if (!taken[pi]) begin taken[pi] = 1; place[pi] = addr[27:3]; n_taken = n_taken + 1; end
                store[pi] = line;
                if (n_taken > PLACES - 100) begin $display("ddr3 model: full"); $finish; end
            end
        end else if (wr_data_en !== 1'b0) begin $display("ddr3 model: WRONG, data without an order"); wrong = wrong + 1; end
    end
endmodule
