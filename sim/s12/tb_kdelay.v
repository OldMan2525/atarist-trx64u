// S12: st_keys + st_kdelay: at the IKBD the ST shift lines must change BEFORE the key that depends on them (UK layout, T small here).
// BYP=1 is the negative control (no delay): the checks must fail.
`timescale 1ns / 1ps
module tb_kdelay;
    parameter BYP = 0;
    parameter T = 40;
    reg clk = 0; always #5 clk = ~clk;
    reg [63:0] keys = 64'd0; reg restore = 1'b0, lay = 1'b1;
    wire [119:0] raw, mxd; wire [119:0] mx = BYP ? raw : mxd;
    wire [63:0] ku, kl;
    wire [63:0] kfl;
    st_klatch #(.DB(6)) kq (.clk(clk), .keys(keys), .kf(kfl), .held(ku), .lat(kl));
    st_keys  k (.keys(kfl), .restore(restore), .layout(lay), .ks_use(ku), .ks_lat(kl), .matrix_ext(raw));
    reg hold = 1'b0;
    st_kdelay #(.T(T)) d (.clk(clk), .hold(hold), .m_in(raw), .m_out(mxd));
    wire [119:0] dn = ~mx;
    integer errs = 0, checks = 0, cyc = 0;
    always @(posedge clk) cyc <= cyc + 1;
    // first cycle at which a bit is seen going up / down after `t0`
    integer tup, tdn, tl, tk;
    task wait_clks(input integer n); integer i; begin for (i = 0; i < n; i = i + 1) @(posedge clk); end endtask
    task fail(input [255:0] w); begin errs = errs + 1; $display("FAIL %0s (cyc %0d dn[13]=%b)", w, cyc, dn[13]); end endtask
    // press set `kv` (with the current modifiers already down), watch `kbit` (the ST key) and the shift: no cycle where the key is down with the wrong shift
    task scen(input [255:0] name, input [63:0] pre, input [63:0] add, input integer kbit, input want_sh);
        integer i;
        reg pre_sh;
        begin
            keys = pre; wait_clks(3 * T);                       // modifiers settle
            pre_sh = dn[13];
            tl = -1; tk = -1;
            keys = pre | add;
            for (i = 0; i < 4 * T; i = i + 1) begin
                @(posedge clk);
                if (dn[kbit] && (dn[13] != want_sh)) begin errs = errs + 1; if (errs < 20) $display("FAIL %0s: key %0d down with shift=%b (want %b) at +%0d", name, kbit, dn[13], want_sh, i); end
                if (tk < 0 && dn[kbit]) tk = i;
                if (tl < 0 && dn[13] != pre_sh) tl = i;          // the ST shift line changed
            end
            checks = checks + 1;
            if (!dn[kbit] || dn[13] != want_sh) begin errs = errs + 1; $display("FAIL %0s: final state key=%b shift=%b (want shift %b)", name, dn[kbit], dn[13], want_sh); end
            // the order the IKBD scan needs: the shift line is already in its final state T clocks before the key appears
            checks = checks + 1;
            if (pre_sh != want_sh && !(tl >= 0 && tk >= 0 && tk - tl >= T - 2)) begin errs = errs + 1; $display("FAIL %0s: shift change at +%0d, key at +%0d (need >= %0d apart)", name, tl, tk, T - 2); end
            keys = 64'd0; wait_clks(4 * T);
            checks = checks + 1; if (dn !== 120'd0) begin errs = errs + 1; $display("FAIL %0s: not idle after release %h", name, dn); end
        end
    endtask
    initial begin
        lay = 1;
        // shift first, then 7 (' without shift): C64 key 24, ST apostrophe 94
        scen("shift+7 = '",    64'd1 << 15, 64'd1 << 24, 94, 1'b0);
        scen("shift+DEL = x",  64'd1 << 15, 64'd1 << 0,  47, 1'b0);
        scen("shift+HOME = x", 64'd1 << 15, 64'd1 << 51, 47, 1'b0);
        scen("shift+@ = x",    64'd1 << 15, 64'd1 << 46, 47, 1'b0);     // shift held back (S12: shift+3 and shift+2 keep the ST shift, no change to wait for)
        scen("shift+CRSR dn",  64'd1 << 15, 64'd1 << 7,  97, 1'b0);     // Up
        scen("shift+CRSR rt",  64'd1 << 15, 64'd1 << 2,  99, 1'b0);     // Left
        scen("shift+0 = x",    64'd1 << 15, 64'd1 << 35, 47, 1'b0);
        // F mode: the key alone makes the shift (up arrow = shift + 6, pound = shift + 3, @ = shift + ')
        scen("up arrow = ^",   64'd0, 64'd1 << 54, 57, 1'b1);
        scen("pound",          64'd0, 64'd1 << 48, 42, 1'b1);
        scen("@",              64'd0, 64'd1 << 46, 94, 1'b1);
        // N mode: shift held, then a letter: no delay beyond a few clocks
        keys = 64'd1 << 15; wait_clks(3 * T); keys = (64'd1 << 15) | (64'd1 << 10); wait_clks(4);
        checks = checks + 1; if (!(dn[37] && dn[13])) fail("shift held, A: no delay expected");
        keys = 64'd0; wait_clks(4 * T);
        // C= + F1 = F9: Alternate must not be down with F9
        scen("C= + F1 = F9",   64'd1 << 61, 64'd1 << 4, 72, 1'b0);
        // shift + ':' = '[' (ST key 83, shift held back): the C64 shift goes up first while the key is still down: no second character
        begin : relorder
            integer i, bad;
            keys = (64'd1 << 15) | (64'd1 << 45); wait_clks(4 * T);
            checks = checks + 1; if (!(dn[83] && !dn[13])) fail("shift + colon = [ (shift held back)");
            keys = 64'd1 << 45; bad = 0;
            for (i = 0; i < 4 * T; i = i + 1) begin @(posedge clk); if (dn[85] || !dn[83] || dn[13]) bad = bad + 1; end
            checks = checks + 1; if (bad != 0) begin errs = errs + 1; $display("FAIL shift released first: the held key changed (%0d clocks)", bad); end
            keys = 64'd0; wait_clks(4 * T);
            checks = checks + 1; if (dn !== 120'd0) fail("idle after shift-first release");
            // the key goes up first, the shift line comes back only after it
            keys = (64'd1 << 15) | (64'd1 << 45); wait_clks(4 * T);
            keys = 64'd1 << 15; tl = -1; tk = -1;
            for (i = 0; i < 4 * T; i = i + 1) begin @(posedge clk); if (tk < 0 && !dn[83]) tk = i; if (tl < 0 && dn[13]) tl = i; if (dn[83] && dn[13]) bad = bad + 1; end
            checks = checks + 1; if (!(tk >= 0 && tl >= 0 && tl - tk >= T - 2) || bad != 0) begin errs = errs + 1; $display("FAIL key release before shift: key up at +%0d, shift at +%0d", tk, tl); end
            keys = 64'd0; wait_clks(4 * T);
        end
        // pause: C= (Alternate) down, the menu opens (hold), C= is let go during the pause: the ST sees Alt down until the pause is over, then up
        if (BYP == 0) begin : pausetest
            integer i, bad;
            keys = 64'd1 << 61; wait_clks(3 * T); checks = checks + 1; if (!dn[22]) fail("C= = Alternate down");
            hold = 1; wait_clks(2); keys = 64'd0; bad = 0;
            for (i = 0; i < 6 * T; i = i + 1) begin @(posedge clk); if (!dn[22]) bad = bad + 1; end
            checks = checks + 1; if (bad != 0) begin errs = errs + 1; $display("FAIL pause: Alternate changed during the pause (%0d clocks)", bad); end
            hold = 0; wait_clks(3 * T);
            checks = checks + 1; if (dn !== 120'd0) fail("pause over: all keys up");
        end
        // after a pause the modifiers are tapped once (Alt / Shift / Ctrl down for about T, then up) and a key waits until the tap is over
        if (BYP == 0) begin : flushtest
            integer i, hi, first;
            hold = 1; wait_clks(10); hold = 0; hi = 0; first = -1;
            for (i = 0; i < 4 * T; i = i + 1) begin @(posedge clk); if (dn[22] && dn[13] && dn[4]) begin hi = hi + 1; if (first < 0) first = i; end end
            checks = checks + 1; if (!(first >= 0 && first <= 3 && hi >= T - 4 && hi <= T + 4)) begin errs = errs + 1; $display("FAIL flush: Alt/Shift/Ctrl tap length %0d (first at %0d), want about %0d", hi, first, T); end
            checks = checks + 1; if (dn !== 120'd0) fail("flush over: all keys up");
        end
        // shift lock with dropouts (C64U): the left shift line goes down for less than DB: nothing reaches the ST
        if (BYP == 0) begin : sldrop
            integer i, bad;
            keys = 64'd1 << 15; wait_clks(4 * T); bad = 0;
            keys = (64'd1 << 15) | (64'd1 << 19);                       // a letter key with the shift lock on
            wait_clks(2 * T);
            for (i = 0; i < 20; i = i + 1) begin
                keys[15] = 1'b0; repeat (3) @(posedge clk); keys[15] = 1'b1; wait_clks(8);
                if (!dn[13]) bad = bad + 1;
            end
            checks = checks + 1; if (bad != 0) begin errs = errs + 1; $display("FAIL shift lock dropouts reached the ST (%0d)", bad); end
            keys = 64'd0; wait_clks(6 * T);
            checks = checks + 1; if (dn !== 120'd0) fail("shift lock off: idle");
        end
        if (BYP == 0) begin
            // restore: Delete, shift + restore = x
            keys = 64'd0; restore = 1; wait_clks(3 * T); checks = checks + 1; if (!dn[90] || dn[47]) fail("RESTORE = Delete");
            keys = 64'd1 << 15; wait_clks(3 * T); checks = checks + 1; if (!dn[47] || dn[90] || dn[13]) fail("shift + RESTORE = x only");
            restore = 0; keys = 64'd0; wait_clks(4 * T);
        end
        if (errs == 0) $display("S12 kdelay bench: %0d scenarios, PASS", checks);
        else           $display("S12 kdelay bench: %0d scenarios, %0d errors, FAIL", checks, errs);
        $finish;
    end
endmodule
