// ticks_tb.v: small programs through ../cpu.v (make test-ticks):
//   - what jumps, calls and loops cost (cpu.md, "Ticks")
//   - code that a program writes is seen from the next jump, call or return on (isa.md)
//   - what the stack caches and the store buffer cost
//   - a deep stack in the boot RAM
// The memory has 256 KB, for code and data. A line comes LAT ticks after the tick in which it is
// asked for; an access to the data port takes BUSY ticks more than one. With REAL = 1 all below
// 64 KB is the boot RAM (../stage4/bootram.v, behind ../bus.v).

`timescale 1ns/1ps

module ticks_tb;
    reg clk = 0;
    always #5 clk = ~clk;
    reg          reset = 1;
    reg  [7:0]   m [0:262143];
    integer      LAT = 0, BUSY = 0, wrong = 0, i;

    reg          REAL = 0;
    wire         line_sel, b_sel, b_we, b_line;
    wire [31:5]  line_addr;
    reg  [255:0] line_data, b_rdata;
    reg          line_ready = 0, b_ready = 0;
    wire [31:3]  b_addr;
    wire [7:0]   b_be;
    wire [255:0] b_wdata;
    integer      busy = 0, wait_n = 0;
    // the boot RAM
    wire [255:0] ld, bd, ra_rdata, rb_rdata;
    wire         lr, br, ra_sel, rb_sel, ra_ready, rb_ready, l_sel, m_sel;
    bus bus (
        .line_sel(line_sel), .line_addr(line_addr), .line_data(ld), .line_ready(lr),
        .b_sel(b_sel), .b_addr(b_addr), .b_rdata(bd), .b_ready(br),
        .ra_sel(ra_sel), .ra_rdata(ra_rdata), .ra_ready(ra_ready), .rb_sel(rb_sel), .rb_rdata(rb_rdata), .rb_ready(rb_ready),
        .l_sel(l_sel), .l_rdata(line_data), .l_ready(line_ready), .m_sel(m_sel), .m_rdata(b_rdata), .m_ready(b_ready));
    bootram boot (
        .clk(clk), .reset(reset), .a_sel(ra_sel), .a_addr(line_addr[13:5]), .a_rdata(ra_rdata), .a_ready(ra_ready),
        .b_sel(rb_sel), .b_we(b_we), .b_line(b_line), .b_addr(b_addr[13:3]), .b_be(b_be), .b_wdata(b_wdata),
        .b_rdata(rb_rdata), .b_ready(rb_ready));
    wire         asks_l = REAL ? l_sel : line_sel, asks_b = REAL ? m_sel : b_sel;
    cpu dut (
        .clk(clk), .reset(reset), .line_sel(line_sel), .line_addr(line_addr), .line_data(REAL ? ld : line_data),
        .line_ready(REAL ? lr : line_ready), .next_line(), .irq(1'b0), .irq_num(6'd0), .irq_live(1'b0),
        .boot_lock(1'b0), .b_sel(b_sel), .b_we(b_we), .b_line(b_line), .b_addr(b_addr), .b_be(b_be),
        .b_wdata(b_wdata), .q_index(), .q_addr(), .q_hit(1'b0), .q_cell(64'd0), .snoop(), .b_rdata(REAL ? bd : b_rdata), .b_ready(REAL ? br : b_ready),
        .io_sel(), .io_we(), .io_size(), .io_addr(), .io_wdata(), .io_rdata(64'd0), .io_ready(1'b1), .io_full(1'b0), .st());

    integer j, tick = 0, last = 0, period = 0, passes = 0, preds = 0, first = 0;
    reg [31:0] mark = 32'h40, stop = 0;
    reg [255:0] seen;                              // the line as it is when it is asked for
    reg reading = 0, b_on = 0, outside = 0;
    always @(posedge clk) begin
        tick = tick + 1;
        if (!reset & dut.ex.go & (dut.ex.pc == mark)) begin
            if (passes == 0) first = tick;
            period = tick - last; last = tick; passes = passes + 1;
        end
        if (!reset & dut.ex.go & (dut.ex.pc == stop)) begin period = tick - first; stop = 0; end
        preds = preds + (!reset & dut.ex.go & dut.ex.c_pred & dut.ex.c_jump);
        if (asks_b & b_ready) begin
            b_on = 0;
            if (b_we) for (j = 0; j < 32; j = j + 1)
                if (b_line | ((j / 8 == b_addr[4:3]) & b_be[j % 8])) m[{b_addr[17:5], 5'd0} + j] = b_wdata[8*j +: 8];
        end
        if (line_ready) reading = 0;
        #1;
        b_ready = 0; b_rdata = {256{1'bx}};
        if (reset) b_on = 0;
        else if (asks_b) begin
            if (!b_on) begin b_on = 1; busy = BUSY; end
            if (busy == 0) begin
                b_ready = 1;
                if (!b_we) for (j = 0; j < 32; j = j + 1) b_rdata[8*j +: 8] = m[{b_addr[17:5], 5'd0} + j];
            end
            busy = busy - 1;
        end
        line_ready = 0; line_data = {256{1'bx}};
        if (reset) reading = 0;
        else if (asks_l) begin
            if (line_addr[31:30] != 0) outside = 1;
            if (!reading) begin
                reading = 1; wait_n = LAT;
                for (j = 0; j < 32; j = j + 1) seen[8*j +: 8] = m[{line_addr[17:5], 5'd0} + j];
            end
            if (wait_n == 0) begin line_ready = 1; line_data = seen; end
            wait_n = wait_n - 1;
        end
    end

    // ================================================================ the programs
    integer p;
    task b1(input [7:0] a); begin m[p] = a; p = p + 1; end endtask
    task b2(input [15:0] a); begin b1(a[15:8]); b1(a[7:0]); end endtask     // as they are written
    task b3(input [23:0] a); begin b1(a[23:16]); b2(a[15:0]); end endtask
    task b4(input [31:0] a); begin b2(a[31:16]); b2(a[15:0]); end endtask
    // PSP = 2_0000, RSP = 3_0000, r1, r2 = 60, R, T; then on at 40
    task start(input [15:0] r1, input [15:0] r, input [15:0] t);
        begin
            reset = 1; repeat (3) @(posedge clk); #2;
            for (i = 0; i < 4096; i = i + 1) m[i] = 0;
            for (i = 0; i < 1024; i = i + 1) m[18'h03440 + i] = 0;
            for (i = 0; i < 32; i = i + 1) m[18'h2FFF0 + i] = 0;
            m[18'h30008] = 8'h50;
            p = 0;
            b4(32'hC0000002); b2(16'h4C30); b4(32'hC0000003); b2(16'h4C32);
            b1(8'h80); b2({r1[7:0], r1[15:8]}); b2(16'h4C01); b3(24'h806000); b2(16'h4C02);
            b1(8'h80); b2({r[7:0], r[15:8]}); b2(16'h4C22); b1(8'h3C);
            p = 32; b1(8'h80); b2({t[7:0], t[15:8]}); b1(8'h3C);
            p = 64; passes = 0; preds = 0; mark = 32'h40; stop = 0;
        end
    endtask
    task go(input integer n); begin
            if (REAL) for (i = 0; i < 512; i = i + 1) begin
                if (i == 128) i = 32'h3400 / 32;
                if (i == 32'h3900 / 32) i = 511;
                for (j = 0; j < 8; j = j + 1) begin
                    boot.k0.ram[2*i][8*j +: 8] = m[32*i + j];           boot.k1.ram[2*i][8*j +: 8] = m[32*i + 8 + j];
                    boot.k0.ram[2*i + 1][8*j +: 8] = m[32*i + 16 + j];  boot.k1.ram[2*i + 1][8*j +: 8] = m[32*i + 24 + j];
                end
            end
            reset = 0; repeat (n) @(posedge clk); #2; end endtask
    task ticks(input [8*40-1:0] what, input integer n);
        begin
            go(n > 100 ? 1000 : 250);
            if (period != n) wrong = wrong + 1;
            $display("  %0s: %0d ticks a round%0s", what, period, period == n ? "" : "   WRONG");
        end
    endtask
    task sees(input [8*24-1:0] what);
        begin
            go(200);
            if (dut.t !== 64'h55) begin
                wrong = wrong + 1; $display("  LAT %0d BUSY %0d, a store, then %0s: the old code, T = %h   WRONG", LAT, BUSY, what, dut.t);
            end
        end
    endtask
    task call_60;                                  // 60: LIT8 11, RET; it is in the line store then
        begin m[96] = 8'h40; m[97] = 8'h11; m[98] = 8'h01; b2(16'h421E); m[80] = 8'h43; m[81] = 8'hFE; end
    endtask

    reg stopped = 0;
    // 100 times DUP INCR: 0 .. 100 on the stack, then added up with 100 ADD
    task deep(input [17:0] psp);
        begin
            start(0, 99, 0); b1(8'hC0); b1(psp[7:0]); b1(psp[15:8]); b1({6'd0, psp[17:16]}); b2(16'h4C30); b2(16'h4000);
            b2(16'h0228); b2(16'h4808); b2(16'h4063); b2(16'h4C22); b1(8'h3C); m[96] = 8'h10; m[97] = 8'h48; m[98] = 8'h00;
            m[99] = 8'h43; m[100] = 8'hFE;
            // T is lost by the LIT8 99: it goes to r3 before
            p = 64 + 12; b2(16'h4C03); b2(16'h4063); b2(16'h4C22); b2(16'h4C43); b1(8'h3C);
            go(1300);
            if (dut.t !== 64'd5050) begin wrong = wrong + 1; $display("  a deep stack at %h: %0d   WRONG", psp, dut.t); end
        end
    endtask

    initial begin
        #2;
        $display("ticks_tb: loops, all lines in the line store");
        start(0, 1000, 0); b3(0); b2(16'h4800);                      ticks("3 NOP, UNEXT", 4);
        start(0, 0, 0);    b2(0); b2(16'h43FC);                      ticks("2 NOP, JMPS", 4);
        start(0, 0, 0);    b2(0); b2(16'h4EE0);                      ticks("2 NOP, CJMP taken", 5);
        start(0, 0, 0);    b2(16'h421E); b2(16'h43FC); m[96] = 1;    ticks("JSRS, RET, JMPS", 7);
        start(0, 0, 0);    b2(16'h421E); b2(16'h43FC); m[97] = 1;    ticks("JSRS, 1 NOP, RET, JMPS", 8);
        start(0, 0, 0);    b2(16'h421E); b2(16'h43FC); m[98] = 1;    ticks("JSRS, 2 NOP, RET, JMPS", 7);
        start(0, 0, 0);    b2(16'h421E); b2(16'h43FC); m[99] = 1;    ticks("JSRS, 3 NOP, RET, JMPS", 8);
        start(0, 0, 64);   b1(0); b2(16'h4C27);                      ticks("1 NOP, MOVR PC", 4);
        start(0, 0, -3);   b1(0); b2(16'h5027);                      ticks("1 NOP, ADDR PC", 5);
        start(0, 0, 0);    p = 64 + 256; b2(16'h83FD); b1(8'hFE);    ticks("256 NOP over 8 lines, JMP", 258);
        $display("ticks_tb: the stacks, loads and stores");
        start(0, 0, 0); b4(32'h02020202); b4(32'h03030303); b2(16'h43F6);             ticks("4 DUP, 4 DROP, JMPS", 13);   // (a DROP needs the S that the one before loads)
        start(0, 0, 0); b1(0); b1(8'h0E); b2(16'h43FC);                                     ticks("1 NOP, ROT, JMPS", 5);
        start(0, 0, 0); b1(0); b1(8'h34); b1(8'h35); b2(16'h43FB);                          ticks("1 NOP, LPUSH, LPOP, JMPS", 8);   // (LPOP needs the S that LPUSH loads)
        start(0, 0, 0); b4(32'hC5C14201); b4(32'hC4C34201); b3(0); b2(16'h43F3);     ticks("STR, LDR of the same cell, 3 NOP, JMPS", 8);
        start(0, 0, 0); b4(32'hC5C17001); b4(32'hC4C37001); b2(16'h43F6);            ticks("STR and LDR of a cell of the stack, JMPS", 4);
        $display("ticks_tb: floating point and divisions; JMPS alone takes 2");
        start(0, 0, 0); b4(32'hF0040102); b4(32'hF2050102); b4(32'hF0060102); b4(32'hF2070102); b4(32'hF0080102); b4(32'hF2090102); b2(16'h43E6);
                                                                                     ticks("6 FADD3, FMUL3 for themselves, JMPS", 8);
        start(0, 0, 0); b3(24'hB00102); b2(16'h43FB);                                ticks("FADD2 on the same register, JMPS", 8);
        start(0, 0, 0); b1(0); b4(32'hF4030102); b2(16'h43F9);                       ticks("1 NOP, FMA3 on the same register, JMPS", 9);
        start(0, 0, 0); b3(24'hB40102); b2(16'h43FB);                                ticks("FCMP2, JMPS", 4);
        start(9, 0, 0); b4(32'hF3030102); b2(16'h43FA);                              ticks("FDIV3, JMPS", 43);
        start(0, 0, 0); b3(24'hB60302); b2(16'h43FB);                                ticks("FSQRT2, JMPS", 41);
        start(16'h7FFF, 0, 0); b4(32'hF6030102); b2(16'h43FA);                       ticks("UDIV3 of 32767, JMPS", 18);
        start(16'hFFFF, 0, 0); b4(32'hF6030102); b2(16'h43FA);                       ticks("UDIV3 of 2^64 - 1, JMPS", 42);
        $display("ticks_tb: 800 instructions of 4 bytes in a row, the lines not there yet");
        for (LAT = 0; LAT < 7; LAT = LAT + 1) begin
            start(0, 0, 0);
            for (i = 0; i < 800; i = i + 1) m[64 + 4*i] = 8'hC7;
            m[64 + 3200] = 8'h43; m[65 + 3200] = 8'hFE; stop = 64 + 3200;
            go(1000); $display("  a line comes %0d ticks after it is asked for: %0d ticks%0s", LAT, period,
                period == 800 ? "" : "   WRONG");
            if (period != 800) wrong = wrong + 1;
        end
        $display("ticks_tb: a jump into a line that is not there: ticks from the jump to its target, less 2");
        for (LAT = 0; LAT < 3; LAT = LAT + 1) begin
            start(0, 0, 0); b3(24'h830008); m[64 + 3 + 2048] = 8'h43; m[65 + 3 + 2048] = 8'hFE; stop = 64 + 3 + 2048;
            go(300); $display("  after %0d ticks: %0d", LAT, period - 2);
        end
        // ---- the end of the memory: at 3FFF_FFFE two NOP, then exception 5 (entry 28)
        for (LAT = 0; LAT < 6; LAT = LAT + 1) begin
            start(0, 0, 0); b2(16'h403F); b4(32'hC7FEFFFF); b2(16'h4C27); m[40] = 8'h43; m[41] = 8'hFE;
            for (i = 0; i < 32; i = i + 1) m[18'h3FFE0 + i] = 0;
            mark = 32'h3FFF_FFFF; go(200);
            if (passes != 1 | dut.r[31:0] !== 32'h4000_0000 | dut.ex.pc[31:4] !== 28'h2 | outside) begin
                wrong = wrong + 1; $display("  the end of the memory: R = %h, pc = %h   WRONG", dut.r, dut.ex.pc);
            end
        end
        // ---- STRH r1, [r2] changes 60: LIT8 11 into LIT8 55
        deep(18'h20000); BUSY = 3; deep(18'h20008); BUSY = 0; REAL = 1; deep(18'h03800); deep(18'h03810); REAL = 0;
        for (REAL = 0; !stopped; REAL = 1)
        for (LAT = 0; LAT < (REAL ? 1 : 6); LAT = (LAT == 2) ? 5 : LAT + 1)
            for (BUSY = 0; BUSY < (REAL ? 1 : 4); BUSY = (BUSY == 1) ? 3 : BUSY + 1) begin
                stopped = REAL;
                start(16'h5540, 80, 0); call_60; b3(24'h854102); b2(16'h4219); b2(16'h43FE); sees("JSRS");
                start(16'h5540, 80, 0); call_60; b3(24'h854102); b2(16'h4319); sees("JMPS");
                start(16'h5540, 80, 0); call_60; b2(16'h4060); b3(24'h854102); b2(16'h4C27); sees("MOVR PC, T");
                start(16'h5540, 96, 0); call_60; b4(0); b3(24'h854102); b1(1); sees("RET");
                if (preds < 1) begin wrong = wrong + 1; $display("  fetch did not take the RET   WRONG"); end
                start(16'h5540, 96, 0); call_60; b4(0); b3(24'h854102); b2(1); sees("NOP, RET");
            end
        $display("ticks_tb: %0d wrong", wrong);
        $finish;
    end
endmodule
