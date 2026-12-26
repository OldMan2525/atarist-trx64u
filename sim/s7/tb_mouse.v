// S7 check 2: st_mouse against MegaST's own ikbd/ps2.sv (the real converter from ps2_mouse to the quadrature lines the IKBD reads),
// clocked as in the core: st_mouse + st_ikbd_ce on the 34 MHz base clock, ps2.sv on clk2 behind the same one-register copy as
// atarist_m65 (`ps2_mouse_2`), the register side on an unrelated 73 MHz "cpu_clk" (DX, then DY with the toggle, as amiga_regs.v).
// Counted on ps2.sv's `mouse_atari` x / y Gray counters (one step = one change, direction from the Gray sequence of ps2.sv's own
// positive branch: 00 -> 10 -> 11 -> 01). Asserted per run:
//   - at EVERY new word ps2.sv has played the previous one completely (mouse_x = mouse_y = 0 at the reload): no count is ever replaced;
//   - net steps x / y = the sum of the pairs (sign by cfg), no step in the wrong direction beyond the net, no invalid Gray jump;
//   - one toggle per word, st_words = toggles seen; the word never changes between toggles (dx/dy/sign bits);
//   - buttons follow (and swap with cfg[2]) without a toggle;
//   - mode 1 (full-speed bursts, dy = 0): drained within 3 % of counts / 1958 per s + 3 ms (the pacer wastes nothing);
//   - mode 3 (saturation, AMAX = 200): st_sat > 0 and the net is exactly what was not dropped (|net| <= AMAX + the words in flight), drained.
`timescale 1ns / 1ps
module tb_mouse;
    integer MODE = 0, CFG = 0, SEED = 1, NP = 40;
    reg clk = 0, cpu = 0;
    always #14.70588 clk = ~clk;                         // 34 MHz
    always #6.8 cpu = ~cpu;                              // ~73.5 MHz, unrelated
    reg rst = 1;
    wire clk2, ce2;
    reg [32:0] nco = 0; always @(posedge clk) nco <= {1'b0, nco[31:0]} + 33'd4052848999;      // S21: the machine's edges (st_ce without stalls)
    st_ikbd_ce ce (.clk(clk), .rst(rst), .m_edge(nco[32]), .clk2(clk2), .ce(ce2));

    reg  [7:0] dx = 0, dy = 0; reg [2:0] btn = 0; reg tgl = 0; reg [2:0] cfg = 0;
    wire [24:0] pm; wire [15:0] words, sats;
    parameter AM = 2047;
    st_mouse #(.AMAX(AM)) dut (.clk(clk), .rst(rst), .ce2(ce2), .mouse_dx(dx), .mouse_dy(dy), .mouse_btn(btn), .mouse_tgl(tgl), .cfg(cfg),
                                .ps2_mouse(pm), .st_words(words), .st_sat(sats));

    reg [24:0] pm2 = 0;
    always @(posedge clk2) pm2 <= pm;                    // as atarist_m65: ps2_mouse_2
    reg  rst2 = 1;
    wire [5:0] ma;
    wire [7:0] mtx [14:0];
    wire jt;
    ps2 ps2 (.clk(clk2), .reset(rst2), .ps2_key(11'd0), .matrix(mtx), .ps2_mouse(pm2), .ps2_mouse_ext(8'd0), .mouse_atari(ma), .joy_port_toggle(jt));

    // ---- monitors on clk2
    integer errs = 0, toggles = 0, sx_net = 0, sy_net = 0, sx_abs = 0, sy_abs = 0, bad_gray = 0, undrained = 0, word_chg = 0;
    reg [1:0] px = 0, py = 0;
    reg       old_t = 0;
    reg [24:0] last_w = 0;
    function integer gi(input [1:0] c);
        gi = (c == 2'b00) ? 0 : (c == 2'b10) ? 1 : (c == 2'b11) ? 2 : 3;
    endfunction
    integer d;
    always @(posedge clk2) if (!rst2) begin
        d = (gi(ma[1:0]) - gi(px) + 4) % 4;
        if (d == 1) begin sx_net = sx_net + 1; sx_abs = sx_abs + 1; end
        else if (d == 3) begin sx_net = sx_net - 1; sx_abs = sx_abs + 1; end
        else if (d == 2) bad_gray = bad_gray + 1;
        d = (gi(ma[3:2]) - gi(py) + 4) % 4;
        if (d == 1) begin sy_net = sy_net + 1; sy_abs = sy_abs + 1; end
        else if (d == 3) begin sy_net = sy_net - 1; sy_abs = sy_abs + 1; end
        else if (d == 2) bad_gray = bad_gray + 1;
        px <= ma[1:0]; py <= ma[3:2];
        old_t <= pm2[24];
        if (pm2[24] != old_t) begin                        // ps2.sv reloads now
            toggles = toggles + 1;
            if (ps2.mouse_x != 9'd0 || ps2.mouse_y != 9'd0) undrained = undrained + 1;
        end
        // between toggles the word (dx, dy, signs) must not change
        if (pm2[24] == last_w[24] && (pm2[23:8] != last_w[23:8] || pm2[5:4] != last_w[5:4])) word_chg = word_chg + 1;
        last_w <= pm2;
    end

    // ---- stimulus
    integer seed;
    integer sumx = 0, sumy = 0, nsent = 0, sumabs_x = 0;
    task send(input integer x, input integer y);
        begin
            @(posedge cpu); #1 dx = x[7:0];
            @(posedge cpu); #1 dy = y[7:0]; tgl = ~tgl;
            sumx = sumx + x; sumy = sumy + y; nsent = nsent + 1;
            if (x > 0) sumabs_x = sumabs_x + x; else sumabs_x = sumabs_x - x;
        end
    endtask
    task wait_us(input integer us);
        begin #(us * 1000.0); end
    endtask
    function integer rnd(input integer lo, input integer hi);
        integer r;
        begin r = $random(seed); if (r < 0) r = -r; rnd = lo + (r % (hi - lo + 1)); end
    endfunction

    time t0, t1;
    integer i, expx, expy, n_btn_err;
    reg [2:0] bw;
    initial begin
        if (!$value$plusargs("mode=%d", MODE)) MODE = 0;
        if (!$value$plusargs("cfg=%d", CFG))   CFG = 0;
        if (!$value$plusargs("seed=%d", SEED)) SEED = 1;
        if (!$value$plusargs("n=%d", NP))      NP = 40;
        seed = SEED; cfg = CFG[2:0];
        #1000 rst = 0; #3000 rst2 = 0;      // ps2.sv needs clk2 edges inside its reset
        #2000;
        t0 = $time;
        case (MODE)
        0: for (i = 0; i < NP; i = i + 1) begin send(rnd(-3, 3), rnd(-3, 3)); wait_us(rnd(300, 3000)); end          // steady, slow
        1: begin for (i = 0; i < NP; i = i + 1) begin send(100, 0); wait_us(2); end end                              // bursts, full speed
        2: for (i = 0; i < NP; i = i + 1) begin send(rnd(-20, 20), rnd(-20, 20)); wait_us(rnd(0, 5000)); end        // random mix
        3: for (i = 0; i < NP; i = i + 1) begin send(127, -127); wait_us(5); end                                     // saturation
        4: for (i = 0; i < NP; i = i + 1) begin send(rnd(-127, 127), rnd(-127, 127)); wait_us(rnd(0, 20000)); end   // large pairs, both axes
        endcase
        // let it drain
        wait (dut.ax == 0 && dut.ay == 0 && dut.wait_c == 0);
        #(3000000.0);
        t1 = $time;
        expx = sumx; expy = sumy;
        if (CFG & 2) expx = -expx;                          // cfg[1] inverts X
        if (!(CFG & 1)) expy = expy; else expy = -expy;     // positive-branch steps of ps2.sv's mouse_y = DY (screen), or -DY with cfg[0]
        if (MODE != 3) begin
            if (sx_net != expx) begin errs = errs + 1; $display("FAIL net x %0d, expected %0d", sx_net, expx); end
            if (sy_net != expy) begin errs = errs + 1; $display("FAIL net y %0d, expected %0d", sy_net, expy); end
            if (sx_abs != ((sx_net < 0) ? -sx_net : sx_net) && MODE != 2 && MODE != 4 && MODE != 0)
                begin errs = errs + 1; $display("FAIL x steps in both directions in a one-way run"); end
        end else begin
            if (sats == 0) begin errs = errs + 1; $display("FAIL saturation not seen"); end
            if (sx_net > AM + 2 * 127 || sx_net < 0 || sy_net < -(AM + 2 * 127) || sy_net > 0) begin errs = errs + 1; $display("FAIL saturated net %0d / %0d", sx_net, sy_net); end
        end
        if (bad_gray != 0)   begin errs = errs + 1; $display("FAIL %0d invalid Gray jumps", bad_gray); end
        if (undrained != 0)  begin errs = errs + 1; $display("FAIL %0d words loaded before the previous one was played", undrained); end
        if (word_chg != 0)   begin errs = errs + 1; $display("FAIL word changed between toggles %0d", word_chg); end
        if (toggles != words) begin errs = errs + 1; $display("FAIL toggles %0d vs st_words %0d", toggles, words); end
        if (MODE == 1) begin
            // time from the first pair to the end of the drain (3 ms of wait included above)
            if (($time - t0) / 1000.0 > (sumabs_x * 1024.0 / 2.005208 + 3000.0 + 3000.0 + sumabs_x * 1024.0 / 2.005208 * 0.03))
                begin errs = errs + 1; $display("FAIL too slow: %0d us for %0d counts", ($time - t0) / 1000, sumabs_x); end
        end
        $display("S7 mouse mode=%0d cfg=%0d seed=%0d: pairs %0d, words %0d, toggles %0d, net x %0d (exp %0d) y %0d (exp %0d), steps %0d/%0d, sat %0d, undrained %0d, bad_gray %0d, %0d us | %0s",
                 MODE, CFG, SEED, nsent, words, toggles, sx_net, expx, sy_net, expy, sx_abs, sy_abs, sats, undrained, bad_gray, ($time - t0) / 1000, errs == 0 ? "PASS" : "FAIL");
        // buttons (levels, no toggle): left = 1, right = 2, middle = 4; cfg[2] swaps left and right
        n_btn_err = 0;
        for (i = 0; i < 8; i = i + 1) begin
            btn = i[2:0]; #2000;
            bw = {i[2], (CFG & 4) ? i[0] : i[1], (CFG & 4) ? i[1] : i[0]};
            if (pm[2:0] !== bw) begin n_btn_err = n_btn_err + 1; end
        end
        if (n_btn_err != 0 || toggles != words) begin errs = errs + 1; $display("FAIL buttons: %0d wrong", n_btn_err); end
        $display("S7 mouse buttons cfg=%0d: 8 states, %0d wrong | %0s", CFG, n_btn_err, n_btn_err == 0 ? "PASS" : "FAIL");
        if (errs == 0) $display("S7 mouse run: PASS"); else $display("S7 mouse run: FAIL");
        $finish;
    end
    initial begin #2000000000; $display("S7 mouse run: FAIL (timeout)"); $finish; end
endmodule
