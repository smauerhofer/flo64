// stackcache_tb.v: the stack caches alone, with random pushes, pops, loads and stores on nine stacks (three for each
// of the caches 0 .. 2), of which each cache has one in use and changes it now and then (leave). One access in four
// fails in its first tick (ok = 0): it may change nothing. Checked against a plain memory: every value loaded, and at
// the end all cells of all stacks, after everything has been written back.   +seed=
`timescale 1ns/1ps
module stackcache_tb;
    reg clk = 0; always #5 clk = !clk;
    reg         reset = 1, acc = 0, store = 0, stack = 0, push = 0, later = 0, ok = 1, leave = 0, fill = 0, sp_done = 0;
    reg  [2:0]  own = 0;
    reg  [31:3] addr = 0;
    reg  [63:0] wcell = 0;
    reg  [255:0] fill_line = 0;
    wire        hit, fresh_miss, fresh, need, sp_v, take_spill, quiet, scf_busy;
    wire [63:0] rdata;
    wire [31:5] sp_addr;
    wire [255:0] sp_line;
    stackcache dut (.clk(clk), .reset(reset), .acc(acc), .idle(!acc), .store(store), .stack(stack), .push(push), .later(later),
        .ok(ok), .own(own), .addr(addr), .slots({11{addr[6:5]}}), .be(8'hFF), .wcell(wcell), .leave(leave), .scf(5'd0),
        .hit(hit), .fresh_miss(fresh_miss), .fresh(fresh), .load(acc & !store), .offset(3'd0), .size(2'd3), .signed_(1'b0),
        .rdata(rdata), .need(need), .filling(fill), .fill(fill), .fill_line(fill_line), .sp_v(sp_v), .sp_addr(sp_addr), .sp_line(sp_line),
        .sp_done(sp_done), .take_spill(take_spill), .quiet(quiet), .scf_busy(scf_busy));

    // stack k: cells 64 * k .. 64 * k + 63, from the top down; from[k] is its top cell
    reg [63:0] mem [0:639], ref_ [0:639];
    integer from [0:8], used [0:2];
    integer seed = 1, wrong = 0, n, i, k, c, kind, seen, n_fail = 0, n_spill = 0, n_fill = 0, n_leave = 0;
    reg     done;
    function integer rnd(input integer m); rnd = $unsigned($random(seed)) % m; endfunction
    task bad(input [8*24-1:0] what, input integer cell_, input [63:0] is, input [63:0] should);
        begin wrong = wrong + 1; if (wrong < 10) $display("%s, cell %0d: %h, not %h (%0t)", what, cell_, is, should, $time); end
    endtask

    // the spill buffer goes to the memory after some ticks
    always @(negedge clk) sp_done = sp_v & !sp_done & (rnd(4) == 0);
    always @(posedge clk) if (sp_done) begin
        for (i = 0; i < 4; i = i + 1) mem[{sp_addr[12:5], i[1:0]}] = sp_line[64*i +: 64];
        n_spill = n_spill + 1;
    end

    initial begin
        if (!$value$plusargs("seed=%d", seed)) seed = 1;
        n = seed;
        for (i = 0; i < 640; i = i + 1) begin mem[i] = {$random(seed), $random(seed)}; ref_[i] = mem[i]; end
        for (i = 0; i < 9; i = i + 1) from[i] = 64 * i + 32;
        for (i = 0; i < 3; i = i + 1) used[i] = 3 * i;
        repeat (3) @(negedge clk);
        reset = 0;
        for (n = 0; n < 20000; n = n + 1) begin
            own = rnd(3); k = used[own]; kind = rnd(16);
            acc = 0; leave = 0; later = 0; store = 0; stack = 0; push = 0; ok = 1; done = 0;
            wcell = {$random(seed), $random(seed)};
            if (kind == 0) begin                                    // to another stack
                used[own] = 3 * own + rnd(3); leave = 1; n_leave = n_leave + 1; done = 1;
            end else if (kind == 1) done = 1;                       // nothing
            else begin
                acc = 1;
                // in runs, so that the stacks move over many lines
                if (kind < 11 && (((n >> 6) & 1) ? from[k] > 64 * k : 0)) begin store = 1; stack = 1; push = 1; c = from[k] - 1; end
                else if (kind < 11 && from[k] < 64 * k + 62)        begin stack = 1; c = from[k]; end
                else begin                                          // a plain one, on any of the stacks
                    k = rnd(9); store = rnd(2); c = from[k] + rnd((rnd(2) == 0) ? 4 : 64);
                    if (c > 64 * k + 63) c = 64 * k + 63;
                end
                addr = c; ok = (rnd(4) != 0);
            end
            while (acc & !done) begin
                #1;
                if (!ok) begin done = 1; n_fail = n_fail + 1; end
                else if (hit | (stack & fresh)) begin
                    done = 1;
                    if (store) ref_[c] = wcell; else if (rdata !== ref_[c]) bad("loaded", c, rdata, ref_[c]);
                end else if (!stack & !sp_v & !take_spill) begin    // from or to the memory
                    done = 1;
                    if (store) begin ref_[c] = wcell; mem[c] = wcell; end else if (mem[c] !== ref_[c]) bad("in memory", c, mem[c], ref_[c]);
                end else if (need & !sp_v & (rnd(3) == 0)) begin
                    fill = 1; n_fill = n_fill + 1;
                    for (i = 0; i < 4; i = i + 1) fill_line[64*i +: 64] = mem[{c[9:2], i[1:0]}];
                end
                if (!done) begin @(negedge clk); fill = 0; later = 1; end
            end
            if (acc & ok & stack) from[k] = push ? c : c + 1;
            @(negedge clk);
            if (acc & !ok) begin acc = 0; addr = rnd(576); @(negedge clk); end   // stage 4 is empty after a fault
        end
        // everything back into the memory
        acc = 0; leave = 0;
        for (k = 0; k < 3; k = k + 1) begin own = k; leave = 1; @(negedge clk); end
        leave = 0;
        repeat (400) @(negedge clk);
        if (!quiet) bad("not quiet", 0, 0, 0);
        for (k = 0; k < 9; k = k + 1) for (c = from[k]; c < 64 * k + 64; c = c + 1) if (mem[c] !== ref_[c]) bad("at the end", c, mem[c], ref_[c]);
        $display("stackcache: %0d accesses, %0d of them failing, %0d lines out, %0d in, %0d changes of stack; %0d wrong",
                 n, n_fail, n_spill, n_fill, n_leave, wrong);
        $finish;
    end
endmodule
