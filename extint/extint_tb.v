// extint_tb.v: extint.v, and the interrupt controller behind it for the edges. The pins change at random, some bounce; a model
// knows for each pin since when it is as it is, and so what PINS may show. A program reads and writes at random.
//   +seed=n
`timescale 1ns/1ps
module extint_tb;
    localparam MS = 100, TEN = 10 * MS;     // a short millisecond
    reg         clk = 0, reset = 1;
    always #10 clk = !clk;
    reg         io_sel = 0, io_we = 0, to_irqc = 0;
    reg  [1:0]  io_size = 2;
    reg  [11:0] io_addr = 0;
    reg  [63:0] io_wdata = 0;
    wire [17:0] x_rdata, lines;
    wire [63:0] c_rdata;
    wire        x_ready, c_ready;
    reg  [17:0] pins = 18'h3FFFF;
    extint #(.CLK_HZ(MS * 1000)) dut (.clk(clk), .reset(reset), .io_sel(io_sel & !to_irqc), .io_we(io_we), .io_size(io_size),
        .io_addr(io_addr), .io_wdata(io_wdata[17:0]), .io_rdata(x_rdata), .io_ready(x_ready), .pins(pins), .lines(lines));
    irqc ic (.clk(clk), .reset(reset), .lines({14'd0, lines, 32'd0}), .level(7'd0), .irq(), .irq_num(), .irq_live(), .io_busy(io_sel),
        .io_sel(io_sel & to_irqc), .io_we(io_we), .io_size(io_size), .io_addr(io_addr), .io_wdata(io_wdata), .io_rdata(c_rdata), .io_ready(c_ready));

    integer     seed = 1, wrong = 0, k, i, changes = 0, reads = 0, edges = 0;
    task bad(input [8*30-1:0] what); begin wrong = wrong + 1; if (wrong < 20) $display("%0t %0s   WRONG", $time, what); end endtask

    // ================================================================ the model: tick by tick, one pin after the other
    reg  [17:0] p1 = ~18'd0, p2 = ~18'd0, filter = 0, invert = 0, was_lines = 0;
    integer     since [0:17];               // for so many ticks the pin differs from what the device shows
    reg  [17:0] shown;                      // what the device shows
    integer     shortest = 99999;           // the shortest time after which a change came with FILTER
    integer     lasted [0:17];              // how long the pin (two ticks late) is as it is
    reg  [17:0] old_ = ~18'd0, p_old = ~18'd0, steady = 0;       // steady: FILTER is 1 for some time
    integer     rises [0:17], rises_at [0:17], later [0:17], rises_prev [0:17];
    always @(posedge clk) begin #1
        shown = lines ^ ~invert;
        if (!reset) for (k = 0; k < 18; k = k + 1) begin
            if (lines[k] & !was_lines[k]) rises[k] = rises[k] + 1;
            since[k] = (p2[k] !== shown[k]) ? since[k] + 1 : 0;
            // without FILTER at once, with it after 10 to 11 ms
            if (filter[k] ? since[k] > TEN + MS + 3 : since[k] > 2) bad("a change that does not come");
            if (shown[k] !== old_[k]) begin
                changes = changes + 1;
                if (filter[k] && steady[k] && lasted[k] < shortest) shortest = lasted[k];
            end
            lasted[k] = (p2[k] === p_old[k]) ? lasted[k] + 1 : 0;
        end
        old_ = shown; p_old = p2; was_lines = lines; p2 = p1; p1 = pins;
    end

    // ================================================================ the pins
    integer     s2, b;
    reg  [4:0]  one;
    initial begin
        #400 s2 = seed + 50;
        forever begin
            one = $unsigned($random(s2)) % 18;
            case ($unsigned($random(s2)) % 4)
                0: begin pins[one] = !pins[one]; end
                1: for (b = $unsigned($random(s2)) % 8; b >= 0; b = b - 1) begin pins[one] = !pins[one]; #($unsigned($random(s2)) % 20000 + 60); end
                2: pins = pins ^ $random(s2);
                3: begin pins[one] = !pins[one]; #($unsigned($random(s2)) % 6000 + 17000) pins[one] = !pins[one]; end      // about 10 ms
            endcase
            #($unsigned($random(s2)) % (($random(s2) & 3) ? 3000 : 60000) + 60);
        end
    end

    // ================================================================ the program
    reg  [63:0] got;
    reg  [17:0] v, before;
    task access(input c, input we, input [1:0] size, input [11:0] addr, input [63:0] data);
        begin
            to_irqc = c; io_sel = 1; io_we = we; io_size = size; io_addr = addr; io_wdata = data;
            before = shown;
            @(posedge clk); #2; while (!(c ? c_ready : x_ready)) begin @(posedge clk); #2; end
            got = c ? c_rdata : {46'd0, x_rdata};
            @(posedge clk); #2 io_sel = 0;
        end
    endtask
    initial begin
        if ($value$plusargs("seed=%d", seed)) ;
        for (i = 0; i < 18; i = i + 1) begin since[i] = 0; lasted[i] = 0; rises[i] = 0; rises_prev[i] = 0; end
        repeat (4) @(posedge clk); #2 reset = 0; @(posedge clk); #2;
        if (lines !== 0) bad("lines after reset");
        for (i = 0; i < 9000; i = i + 1) begin
            case ($unsigned($random(seed)) % 40)
                0: begin v = $random(seed); steady = steady & v; access(0, 1, 2, 4, v); filter = v; repeat (3) @(posedge clk); #2 steady = v; end
                1: begin v = $random(seed); access_invert(v); end
                2: begin access(0, 0, 2, 4, 0); if (got !== filter) bad("FILTER"); end
                3: begin access(0, 0, 2, 8, 0); if (got !== invert) bad("INVERT"); end
                4: begin access(0, 1, 3, 4, $random(seed)); access(0, 1, 2, 12'h104, $random(seed)); access(0, 1, 2, 0, $random(seed)); access(0, 1, 1, 8, $random(seed)); end
                5: begin access(0, 0, 3, 4 * ($random(seed) & 3), 0); if (got != 0) bad("64 bits"); access(0, 0, 2, 12, 0); if (got != 0) bad("0x0C"); end
                default: begin access(0, 0, 2, 0, 0); reads = reads + 1; if (got !== before) bad("PINS"); end
            endcase
            repeat ($unsigned($random(seed)) % 40) @(posedge clk);
            #2;
        end
        // ---- the edges: every rise of a line is kept until it is cleared
        access(1, 1, 3, 16, {14'd0, 18'h3FFFF, 32'd0}); access_invert(0);
        for (i = 0; i < 1200; i = i + 1) begin
            access(1, 1, 3, 0, {14'd0, 18'h3FFFF, 32'd0});
            for (k = 0; k < 18; k = k + 1) rises_at[k] = rises[k];
            repeat ($unsigned($random(seed)) % 400 + 5) @(posedge clk); #2;
            for (k = 0; k < 18; k = k + 1) later[k] = rises[k];
            @(posedge clk); #2;                     // the controller keeps it one tick later
            access(1, 0, 3, 0, 0);
            for (k = 0; k < 18; k = k + 1) begin
                if (later[k] > rises_at[k]) begin edges = edges + 1; if (!got[32 + k]) bad("an edge is lost"); end
                if (got[32 + k] && rises[k] == rises_at[k] && rises_at[k] == rises_prev[k]) bad("an edge that was none");
                rises_prev[k] = rises_at[k];
            end
        end
        // it counts from 0, so TEN - 1 is ten full milliseconds
        if (shortest < TEN - 1 || shortest > TEN + 20) bad("the shortest time with FILTER");
        $display("extint: FILTER from %0d ticks on, 10 ms are %0d; %0d changes seen, %0d reads of PINS, %0d edges; %0d wrong", shortest, TEN, changes, reads, edges, wrong);
        $finish;
    end
    // the model must know the new INVERT in the tick in which it works
    task access_invert(input [17:0] v);
        begin
            to_irqc = 0; io_sel = 1; io_we = 1; io_size = 2; io_addr = 8; io_wdata = v;
            @(posedge clk); invert = v; #2; if (!x_ready) bad("io_ready"); @(posedge clk); #2 io_sel = 0;
        end
    endtask
endmodule
