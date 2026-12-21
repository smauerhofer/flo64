// hello_tb.v: receives what hello.v sends and checks it is "flo64", CR, LF, twice.
//   make sim

`timescale 1ns / 1ps
`default_nettype none

module hello_tb;
    localparam CLK_HZ = 11_520_000;     // 100 clocks a bit at 115,200
    localparam BAUD   = 115_200;
    localparam DIV    = CLK_HZ / BAUD;
    localparam GAP    = 10_000;

    reg  clk   = 1'b0;
    reg  rst_n = 1'b0;
    wire tx;

    always #5 clk = ~clk;

    hello #(.CLK_HZ(CLK_HZ), .BAUD(BAUD), .GAP(GAP)) dut (
        .clk(clk), .rst_n(rst_n), .tx(tx)
    );

    reg [7:0] want [0:6];
    reg [7:0] got;
    integer   i, m, b, errors;

    // one byte from the line: the start bit's middle, 8 data bits, the stop bit
    task receive(output [7:0] byte_out);
        integer k;
        begin
            @(negedge tx);
            repeat (DIV / 2) @(posedge clk);
            if (tx !== 1'b0) begin
                $display("FAIL: start bit not low");
                errors = errors + 1;
            end
            for (k = 0; k < 8; k = k + 1) begin
                repeat (DIV) @(posedge clk);
                byte_out[k] = tx;
            end
            repeat (DIV) @(posedge clk);
            if (tx !== 1'b1) begin
                $display("FAIL: stop bit not high");
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        want[0] = "f"; want[1] = "l"; want[2] = "o"; want[3] = "6";
        want[4] = "4"; want[5] = 8'h0D; want[6] = 8'h0A;
        errors = 0;

        repeat (5) @(posedge clk);
        rst_n = 1'b1;

        for (m = 0; m < 2; m = m + 1)
            for (i = 0; i < 7; i = i + 1) begin
                receive(got);
                if (got !== want[i]) begin
                    $display("FAIL: message %0d byte %0d: got %02h, want %02h",
                             m, i, got, want[i]);
                    errors = errors + 1;
                end
            end

        if (errors == 0) $display("PASS: \"flo64\" CR LF received twice");
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end

    initial begin
        #20_000_000;
        $display("FAIL: timeout");
        $finish;
    end
endmodule

`default_nettype wire
