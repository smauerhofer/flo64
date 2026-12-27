// tmds_tb.v: tmds.v against the encoder as DVI 1.0 describes it, written down once more in whole numbers, and decoded again.
`timescale 1ns/1ps
module tmds_tb;
    reg         pix = 0, visible = 0;
    always #5 pix = !pix;
    reg  [7:0]  data = 0;
    reg  [1:0]  control = 0;
    wire [9:0]  code;
    tmds dut (.pix(pix), .data(data), .control(control), .visible(visible), .code(code));
    integer     seed = 1, wrong = 0, i, k, cnt = 0, n1, low = 0, top = 0;
    reg  [8:0]  qm;
    reg  [9:0]  want, want1;
    reg  [7:0]  data1, q;
    reg         vis1;
    function integer ones(input [7:0] v); ones = v[0]+v[1]+v[2]+v[3]+v[4]+v[5]+v[6]+v[7]; endfunction
    initial begin
        for (i = 0; i < 300000; i = i + 1) begin
            // what this tick's input must become: cnt is the standard's running count of ones less zeros
            qm[0] = data[0]; qm[8] = !(ones(data) > 4 || (ones(data) == 4 && !data[0]));
            for (k = 1; k < 8; k = k + 1) qm[k] = qm[8] ? qm[k-1] ^ data[k] : !(qm[k-1] ^ data[k]);
            n1 = 2 * ones(qm[7:0]) - 8;
            if (!visible) begin
                cnt = 0;
                case (control) 0: want = 10'b1101010100; 1: want = 10'b0010101011; 2: want = 10'b0101010100; 3: want = 10'b1010101011; endcase
            end else if (cnt == 0 || n1 == 0) begin
                want = {!qm[8], qm[8], qm[8] ? qm[7:0] : ~qm[7:0]}; cnt = cnt + (qm[8] ? n1 : -n1);
            end else if ((cnt > 0) == (n1 > 0)) begin want = {1'b1, qm[8], ~qm[7:0]}; cnt = cnt + 2 * qm[8] - n1; end
            else begin want = {1'b0, qm[8], qm[7:0]}; cnt = cnt - 2 * !qm[8] + n1; end
            if (cnt < low) low = cnt; if (cnt > top) top = cnt;
            @(posedge pix); #1;
            if (i > 0) begin
                q = code[7:0] ^ {8{code[9]}}; q = {q[7:1] ^ q[6:0] ^ {7{!code[8]}}, q[0]};
                if (code !== want1 || (vis1 && q !== data1)) begin wrong = wrong + 1; if (wrong < 10) $display("%0d: %b, not %b   WRONG", i, code, want1); end
            end
            want1 = want; data1 = data; vis1 = visible;
            // long runs of one value, ramps, chance; now and then a blank
            case ((i / 64) % 4) 0: ; 1: data = data + 1; default: data = $random(seed); endcase
            if (i % 64 == 0) data = $random(seed);
            if (i % 1000 > 990) visible = 0; else visible = 1;
            control = $random(seed);
        end
        $display("tmds: 300000 codes, ones less zeros %0d to %0d; %0d wrong", low, top, wrong);
        $finish;
    end
endmodule
