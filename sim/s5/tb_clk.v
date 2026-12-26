// S5 clock check: the gated ST clock (st_ce + a BUFGCE model) and the IKBD clock (st_ikbd_ce, S21: divided from the machine's edges), measured over a 20 ms window in
// simulated time, against the bench's own picosecond time axis (not against any DUT counter).
//   FB_HZ        base clock in Hz (34.000 MHz from an own MMCM, or 34.483 = 1000/29 from the free CLKOUT3 of mmcm_ddr)
//   VMODE        System Mode 0..3: sets the host's sys_clk model (31.527778 / 32.725694 / 32.765152 / 31.584821 MHz). The ST clocks
//                must not depend on it: the base clock comes from the 50 MHz crystal, not from sys_clk. The bench measures sys_clk too,
//                so a run proves the mode was really different.
//   HOLD_START   0 = no stalls; else stall bursts (st_mem's hold) start with HOLD_START/65536 per base clock, 1..HOLD_MAX clocks long
//   FTW_ERR_PPM  negative control: both FTWs off by this many ppm (200 ppm = 0.02 % must be caught by the 0.01 % limit)
// The window starts and ends at a base clock where st_ce owes nothing (lag == 0), so a burst in progress cannot bend the average.
`timescale 1ps / 1fs
module tb_clk;
    parameter integer FB_HZ       = 34000000;
    parameter integer VMODE       = 0;
    parameter integer HOLD_START  = 0;
    parameter integer HOLD_MAX    = 40;
    parameter integer FTW_ERR_PPM = 0;
    parameter integer WIN_US      = 20000;
    parameter real    F_ST        = 32.083333;      // MHz, the rate used all through the plan (FTW of st_ce)
    parameter real    F_PAL       = 32.084988;      // MHz, the real PAL ST (information only)

    localparam real FB   = FB_HZ / 1.0e6;
    localparam real FSYS = (VMODE == 0) ? 31.527778 : (VMODE == 1) ? 32.725694 : (VMODE == 2) ? 32.765152 : 31.584821;
    localparam [31:0] FTW_ST = $rtoi(4294967296.0 * F_ST / FB * (1.0 + FTW_ERR_PPM * 1.0e-6) + 0.5);
    localparam [31:0] FTW_IK = $rtoi(4294967296.0 * (F_ST / 8.0) / FB * (1.0 + FTW_ERR_PPM * 1.0e-6) + 0.5);
    localparam real TB_PS = 1.0e6 / FB;              // base clock period in ps

    reg clk = 1'b0, sysclk = 1'b0, rst = 1'b1;
    always #(500000.0 / FB)   clk    = ~clk;
    always #(500000.0 / FSYS) sysclk = ~sysclk;

    // stall bursts (what st_mem's hold does)
    reg [31:0] rng = 32'h1234567;
    wire [31:0] r1 = rng ^ (rng << 13), r2 = r1 ^ (r1 >> 17), r3 = r2 ^ (r2 << 5);
    reg hold = 1'b0; integer burst = 0;
    always @(posedge clk) begin
        rng <= r3;
        if (burst != 0) begin burst <= burst - 1; hold <= 1'b1; end
        else if (HOLD_START != 0 && r3[15:0] < HOLD_START) begin burst <= r3[31:16] % HOLD_MAX; hold <= 1'b1; end
        else hold <= 1'b0;
    end

    // DUTs
    wire ce, ik_ce, clk2;
    wire [31:0] st_edges, st_blocked, st_lost; wire [17:0] st_lag_max, lag;
    st_ce #(.FTW(FTW_ST)) u_ce (.clk(clk), .rst(rst), .hold(hold), .freeze(1'b0), .stall(1'b0), .ce(ce), .st_edges(st_edges), .st_blocked(st_blocked),
                                .st_lost(st_lost), .st_lag_max(st_lag_max), .lag(lag));
    st_ikbd_ce u_ik (.clk(clk), .rst(rst), .m_edge(ce), .clk2(clk2), .ce(ik_ce));
    // BUFGCE: CE latched while the clock is low
    reg ce_l = 1'b0;
    always @(*) if (!clk) ce_l = ce;
    wire gclk = clk & ce_l;

    // timeline (one clocked process; the counters below read `meas` before its update)
    integer ph = 0, cyc = 0;
    reg meas = 1'b0;
    real t0 = 0.0, t1 = 0.0;
    reg [31:0] blk0 = 0, blk1 = 0, ed0 = 0, ed1 = 0;
    always @(posedge clk) begin
        cyc <= cyc + 1;
        case (ph)
            0: if (cyc >= 10) begin rst <= 1'b0; ph <= 1; end
            1: if ($realtime >= 1.0e9) ph <= 2;                                  // 1 ms to settle
            2: if (lag == 0) begin meas <= 1'b1; t0 <= $realtime; blk0 <= st_blocked; ed0 <= st_edges; ph <= 3; end
            3: begin
                if ($realtime - t0 >= WIN_US * 1.0e6 && lag == 0) begin
                    meas <= 1'b0; t1 <= $realtime; blk1 <= st_blocked; ed1 <= st_edges; ph <= 4;
                end
                if ($realtime - t0 > WIN_US * 1.0e6 + 2.0e9) begin $display("S5 FATAL: lag never back to 0"); $finish; end
            end
            default: ;
        endcase
    end

    // gated machine clock (the BUFGCE output)
    integer n_g = 0, n_ce = 0, n_hold = 0, n_clk = 0, gap_max = 0, gap = 0;
    real tg_first = 0.0, tg_last = 0.0;
    always @(posedge gclk) if (meas) begin
        n_g = n_g + 1; if (n_g == 1) tg_first = $realtime; tg_last = $realtime;
    end
    // per base clock: sampled ce (= machine edge), longest gap between machine edges, stall duty, ce/clk2 consistency
    integer n_ikce = 0, ik_bad = 0, prev_ik = 0;
    always @(posedge clk) if (meas) begin
        n_clk = n_clk + 1;
        if (hold) n_hold = n_hold + 1;
        if (ce) begin n_ce = n_ce + 1; if (gap > gap_max) gap_max = gap; gap = 0; end else gap = gap + 1;
        if (ik_ce) begin n_ikce = n_ikce + 1; if (!clk2 || prev_ik) ik_bad = ik_bad + 1; end
        prev_ik = ik_ce;
    end
    // sys_clk model
    integer n_sys = 0;
    always @(posedge sysclk) if (meas) n_sys = n_sys + 1;
    // IKBD clock net
    integer n_c2 = 0;
    real tc_first = 0.0, tc_last = 0.0, tc_prev = 0.0, tf_prev = 0.0;
    real per_min = 1.0e12, per_max = 0.0, hi_min = 1.0e12, hi_max = 0.0, lo_min = 1.0e12, lo_max = 0.0;
    always @(posedge clk2) if (meas) begin
        n_c2 = n_c2 + 1; if (n_c2 == 1) tc_first = $realtime; tc_last = $realtime;
        if (n_c2 > 1) begin
            if ($realtime - tc_prev < per_min) per_min = $realtime - tc_prev;
            if ($realtime - tc_prev > per_max) per_max = $realtime - tc_prev;
            if ($realtime - tf_prev < lo_min) lo_min = $realtime - tf_prev;
            if ($realtime - tf_prev > lo_max) lo_max = $realtime - tf_prev;
        end
        tc_prev = $realtime;
    end
    always @(negedge clk2) if (meas && n_c2 > 0) begin
        if ($realtime - tc_prev < hi_min) hi_min = $realtime - tc_prev;
        if ($realtime - tc_prev > hi_max) hi_max = $realtime - tc_prev;
        tf_prev = $realtime;
    end

    real f_g, f_c2, f_sys, e_g, e_c2, hold_pct;
    integer bad;
    initial begin
        if (FB <= F_ST) begin $display("S5 FATAL: base %f MHz is not above the ST rate", FB); $finish; end
        wait (ph == 4); #1;
        f_g   = (n_g - 1) / (tg_last - tg_first) * 1.0e6;          // MHz: edges per ps * 1e6
        f_c2  = (n_c2 - 1) / (tc_last - tc_first) * 1.0e6;
        f_sys = n_sys / (t1 - t0) * 1.0e6;
        e_g   = 100.0 * (f_g / F_ST - 1.0);
        e_c2  = 100.0 * (f_c2 / (F_ST / 16.0) - 1.0);
        hold_pct = 100.0 * n_hold / n_clk;
        bad = 0;
        if (e_g > 0.01 || e_g < -0.01) bad = bad + 1;
        if (e_c2 > 0.01 || e_c2 < -0.01) bad = bad + 1;
        if (n_g != n_ce || ed1 - ed0 != n_ce) bad = bad + 1;           // BUFGCE output = ce samples = st_edges
        if (n_ikce - n_c2 > 1 || n_c2 - n_ikce > 1 || ik_bad != 0) bad = bad + 1;
        if (st_lost != 0) bad = bad + 1;
        $display("S5 vmode=%0d base=%9.6f sys=%9.6f hold=%5.2f%% gated=%10.6f err=%8.5f%% ikbd=%9.6f err=%8.5f%% lagmax=%0d lost=%0d | %s",
                 VMODE, FB, f_sys, hold_pct, f_g, e_g, f_c2, e_c2, st_lag_max, st_lost, bad == 0 ? "PASS" : "FAIL");
        $display("S5   window %7.4f ms, %0d machine edges, %0d ikbd ce; gated vs real PAL 32.084988: %8.5f%%; longest gap between machine edges %0d base clk; ikbd period %0.2f..%0.2f base clk, high %0.2f..%0.2f, low %0.2f..%0.2f, ce/clk2 %0d vs %0d, ce errors %0d",
                 (t1 - t0) / 1.0e9, n_g, n_ikce, 100.0 * (f_g / F_PAL - 1.0), gap_max + 1, per_min / TB_PS, per_max / TB_PS,
                 hi_min / TB_PS, hi_max / TB_PS, lo_min / TB_PS, lo_max / TB_PS, n_ikce, n_c2, ik_bad);
        $finish;
    end
endmodule
