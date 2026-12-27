// stage3_tb.v: the test bench of stage 3's parts, against model.py (make test).
//   alu.v (with shifter.v and count.v): build/alu.txt, a line a test
//   mul.v: build/mul.txt, a new product every tick, the result 2 ticks later
//   cond.v: all 16 conditions with all flags; flags.v: random against a model

`timescale 1ns/1ps

module stage3_tb;
    reg clk = 0;
    always #5 clk = ~clk;

    integer f, r, errors = 0, na = 0, nm = 0, i, j;

    // ---------------------------------------------------------------- the ALU
    reg  [5:0]  op;
    reg  [63:0] a, b, tmpl, wy, wt;
    reg         cin, anyy, anyt;
    reg  [7:0]  wf;                    // {mask, flags}
    wire [63:0] y, ys, ty;
    wire [3:0]  fl;
    wire [18:0] ctl;
    aluctl dec (.op(op), .ctl(ctl));
    alu dut (.ctl(ctl), .a(a), .b(b), .b_cp(b), .cin(cin), .tmpl(tmpl), .y(y), .ys(ys), .tmpl_y(ty), .flags(fl));

    // ---------------------------------------------------------------- the multiplier
    reg          sgn, rz, rn;
    reg  [63:0]  ma, mb;
    reg  [127:0] rp;
    wire [127:0] p;
    wire         z, n;
    reg  [129:0] want1, want2;
    reg          go0 = 0, go1 = 0, go2 = 0;
    mul m (.clk(clk), .a(ma), .b(mb), .sgn(sgn), .p(p), .z(z), .n(n));

    // ---------------------------------------------------------------- the conditions
    reg  [3:0] cc, cf;
    reg        tz, wc;
    wire       take;
    cond cd (.cond(cc), .f(cf), .tz(tz), .take(take));

    // ---------------------------------------------------------------- the flags
    reg        reset, en, load;
    reg  [3:0] mask, af, old, want;
    wire [3:0] ff;
    flags fr (.clk(clk), .reset(reset), .en(en), .mask(mask), .alu_flags(af),
              .load(load), .old(old), .f(ff));

    task bad;
        begin
            errors = errors + 1;
            if (errors > 20) begin $display("too many errors"); $finish; end
        end
    endtask

    initial begin
        reset = 1; en = 0; load = 0; mask = 0; af = 0; old = 0;
        sgn = 0; ma = 0; mb = 0;

        f = $fopen("build/alu.txt", "r");
        r = $fscanf(f, "%h %h %h %h %h %h %h %h %h %h", op, a, b, cin, tmpl, wy, anyy, wt, anyt, wf);
        while (r == 10) begin
            #1;
            na = na + 1;
            if ((op < 14) & (op != 7) & (op != 5) & (ys !== wy)) begin $display("op %h: ys", op); bad; end
            if ((!anyy & (y !== wy)) | (!anyt & (ty !== wt)) | (((fl ^ wf[3:0]) & wf[7:4]) !== 4'h0)) begin
                $display("op %h a %h b %h cin %b tmpl %h: y %h (%h) tmpl %h (%h) VNZC %b (%b)",
                         op, a, b, cin, tmpl, y, wy, ty, wt, fl, wf[3:0]);
                bad;
            end
            r = $fscanf(f, "%h %h %h %h %h %h %h %h %h %h", op, a, b, cin, tmpl, wy, anyy, wt, anyt, wf);
        end
        $fclose(f);

        // operands change right after a clock edge; p is looked at before the edge that
        // ends the third tick
        f = $fopen("build/mul.txt", "r");
        r = 6;
        while (r == 6 | go0 | go1) begin
            @(posedge clk); #1;
            go2 = go1; want2 = want1; go1 = go0; want1 = {rn, rz, rp};
            r = $fscanf(f, "%h %h %h %h %h %h", sgn, ma, mb, rp, rz, rn);
            go0 = (r == 6);
            #8;
            if (go2) begin
                nm = nm + 1;
                if ({n, z, p} !== want2) begin
                    $display("mul: %h, not %h", {n, z, p}, want2);
                    bad;
                end
            end
        end
        $fclose(f);

        for (i = 0; i < 16; i = i + 1)
            for (j = 0; j < 32; j = j + 1) begin
                cc = i; {tz, cf} = j; #1;
                case (cc)                                // cf = {V, N, Z, C}
                    0: wc = cf[1];               1: wc = !cf[1];
                    2: wc = cf[0];               3: wc = !cf[0];
                    4: wc = cf[2];               5: wc = !cf[2];
                    6: wc = cf[3];               7: wc = !cf[3];
                    8: wc = cf[0] && !cf[1];     9: wc = !cf[0] || cf[1];
                    10: wc = cf[2] == cf[3];     11: wc = cf[2] != cf[3];
                    12: wc = !cf[1] && cf[2] == cf[3];
                    13: wc = cf[1] || cf[2] != cf[3];
                    14: wc = 1;                  default: wc = tz;
                endcase
                if (take !== wc) begin $display("cond %h f %b tz %b: %b", cc, cf, tz, take); bad; end
            end

        want = 0;
        @(posedge clk); #1;
        for (i = 0; i < 5000; i = i + 1) begin
            reset = (($random & 31) == 0); load = (($random & 7) == 0);
            en = $random; mask = $random; af = $random; old = $random;
            for (j = 0; j < 4; j = j + 1)
                if (reset) want[j] = 0;
                else if (load) want[j] = old[j];
                else if (en && mask[j]) want[j] = af[j];
            @(posedge clk); #1;
            if (ff !== want) begin $display("flags: %b, not %b", ff, want); bad; end
        end

        if (errors == 0 && na > 1000 && nm > 1000)
            $display("stage3: ok (%0d ALU tests, %0d products, conditions, flags)", na, nm);
        else
            $display("stage3: FAILED, %0d errors (%0d ALU tests, %0d products)", errors, na, nm);
        $finish;
    end
endmodule
