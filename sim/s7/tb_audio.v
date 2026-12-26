// S7 check 3: st_audio, the averaging FIFO between the (stalled) machine and the host's 48 kHz. Written for this project.
// The "machine": a source that changes only at machine edges (st_ce.ce, the real st_ce with random hold bursts, so the machine clock is
// gated exactly as in the core), left = 16384 + OFF + 8000 sin(1 kHz, in MACHINE time) + 3000 square(2.005 MHz = period 16 machine clocks: the
// YM's rate), right = 16384 + 4000 sin(1.7 kHz). The host side: mclk 12.288 MHz, sample_en once per 256 mclk (i2s_out's frame_en), the
// output pair read 60 mclk later. From the captured 24 bit samples (after 60 ms of start-up) the bench measures, per channel:
//   pitch     = zero crossings with linear interpolation, against the tone's machine-time frequency (stalls must not detune it: < 0.3 %; after a stall longer than the buffer: < 1 %, the machine is still catching up);
//   amplitude = peak against 8000 x 256 (gain 1: +-3 %);
//   step      = the largest sample-to-sample change against the sine's own (a dropped, doubled or gapped sample, a click: > 1.25 x);
//   noise     = RMS of (second difference + eps x sample) / amplitude: what is not the sine. The 2 MHz square must be averaged away (< 3 %;
//               a point sample, AVG = 0, gives about 40 % and must FAIL);
//   DC        = the mean of the last 40 ms (run c: input offset, DCSH = 9: < 2 % of the amplitude);
// and over the run: pairs written = floor(machine edges x 48000 / 32083333) (+-1), no underflow / overflow in the runs without a long stall,
// the fill stays within TARGET +- 120 pairs (runs a, d), and in run b (a 14 ms stall = longer than the 10 ms buffer) an underflow happens, the
// output goes down and up without a step (steps checked over the whole run), and the tone is right again afterwards.
`timescale 1ns / 1ps
module tb_audio;
    parameter DCSH = 13;
    parameter AVG  = 1;
    integer HOLDN = 800, HOLDLEN = 40, LONG_AT = 0, LONG_US = 0, OFF = 0, RUN_US = 200000, T0_US = 60000, TAG = 0, REC_US = 0, MIN_US = 60000, CHK_FILL = 1, CHK_UNDER = 1, OVJUMP = 0, PTOL10 = 30;   // PTOL10: pitch tolerance in 0.01 %
    reg clk = 0, mclk = 0;
    always #14.70588 clk = ~clk;                         // 34 MHz base
    always #40.69010 mclk = ~mclk;                       // 12.288 MHz
    reg rst = 1;
    wire hold;
    reg  hold_r = 0;
    wire ce; wire [31:0] st_edges, st_blocked, st_lost; wire [17:0] st_lag_max, lag;
    st_ce #(.FTW(32'd4052848999)) sce (.clk(clk), .rst(rst), .hold(hold), .freeze(1'b0), .stall(1'b0), .ce(ce), .st_edges(st_edges), .st_blocked(st_blocked),
                                       .st_lost(st_lost), .st_lag_max(st_lag_max), .lag(lag));

    // ---- the machine's sound
    reg [15:0] left = 16'd16384, right = 16'd16384;
    real pl = 0.0, pr = 0.0;
    integer nsq = 0;
    localparam real PI2 = 6.283185307179586;
    real v;
    integer vi;
    always @(posedge clk) if (ce) begin
        pl = pl + PI2 * 1000.0 / 32083333.0; if (pl > PI2) pl = pl - PI2;
        pr = pr + PI2 * 1700.0 / 32083333.0; if (pr > PI2) pr = pr - PI2;
        nsq = (nsq + 1) % 16;
        v = 16384.0 + OFF + 8000.0 * $sin(pl) + ((nsq < 8) ? 3000.0 : -3000.0);
        vi = $rtoi(v); left <= vi[15:0];
        v = 16384.0 + 4000.0 * $sin(pr);
        vi = $rtoi(v); right <= vi[15:0];
    end

    // ---- hold bursts (+ the long stall)
    integer seed = 12345, r, hl = 0;
    always @(posedge clk) begin
        r = $random(seed); if (r < 0) r = -r;
        if (hl > 0) begin hl = hl - 1; hold_r <= 1'b1; end
        else begin
            hold_r <= 1'b0;
            if (HOLDN > 0 && (r % HOLDN) == 0) begin hl = 1 + ((r / HOLDN) % HOLDLEN); end
        end
    end
    reg long_on = 0;
    always @(posedge clk) long_on <= (LONG_US != 0) && ($time > LONG_AT * 1000.0) && ($time < (LONG_AT + LONG_US) * 1000.0);
    assign hold = hold_r | long_on;

    // ---- the host side
    reg  [7:0] c = 0;
    reg        sample_en = 0;
    always @(posedge mclk) begin c <= c + 8'd1; sample_en <= (c == 8'd127); end
    wire signed [23:0] al, ar;
    wire [15:0] under, over, pairs; wire [10:0] fill, fmin, fmax;
    st_audio #(.DCSH(DCSH), .AVG(AVG)) dut (.clk(clk), .m_edge(ce), .left(left), .right(right), .mclk(mclk), .sample_en(sample_en), .mute(1'b0), .clr(1'b0),
                                             .audio_l(al), .audio_r(ar), .st_under(under), .st_over(over), .st_fill(fill), .st_fmin(fmin), .st_fmax(fmax), .st_pairs(pairs));

    integer yl [0:30000];
    integer yr [0:30000];
    integer nfr = 0, cnt60 = 0;
    reg armed = 0;
    always @(posedge mclk) begin
        if (sample_en) cnt60 <= 0; else cnt60 <= cnt60 + 1;
        if (cnt60 == 60 && !rst) begin yl[nfr] = al; yr[nfr] = ar; nfr = nfr + 1; end
    end

    // ---- analysis
    integer errs = 0;
    real amp_l, amp_r;
    task analyse(input [79:0] name, input [1:0] ch, input real f_hz, input real a_in, input integer i0, input integer i1, input integer chk_pitch, input real max_noise, output real noise_out);
        integer i, ncr, mx_step, d, nbig;
        real t_first, t_last, tc, pk, sq, rr, eps, fr, mean;
        reg started;
        integer y0, y1, y2;
        begin
            ncr = 0; mx_step = 0; nbig = 0; pk = 0.0; sq = 0.0; started = 0; t_first = 0.0; t_last = 0.0; mean = 0.0;
            eps = 2.0 - 2.0 * $cos(PI2 * f_hz / 48000.0);
            for (i = i0 + 1; i < i1 - 1; i = i + 1) begin
                y0 = ch ? yr[i-1] : yl[i-1]; y1 = ch ? yr[i] : yl[i]; y2 = ch ? yr[i+1] : yl[i+1];
                d = y1 - y0; if (d < 0) d = -d; if (d > mx_step) mx_step = d;
                if (d > 1.25 * a_in * 256.0 * PI2 * f_hz / 48000.0 + 1.0) nbig = nbig + 1;
                if (y1 > pk) pk = y1; if (-y1 > pk) pk = -y1;
                rr = (y2 - 2.0 * y1 + y0) + eps * y1;
                sq = sq + rr * rr;
                if (y0 < 0 && y1 >= 0) begin                     // rising zero crossing
                    tc = i - 1 + (0.0 - y0) / (y1 - y0);
                    if (!started) begin t_first = tc; started = 1; end
                    t_last = tc; ncr = ncr + 1;
                end
            end
            for (i = i1 - 2000; i < i1; i = i + 1) mean = mean + (ch ? yr[i] : yl[i]);
            mean = mean / 2000.0;
            fr = (ncr > 1) ? (ncr - 1) * 48000.0 / (t_last - t_first) : 0.0;
            noise_out = $sqrt(sq / (i1 - i0 - 2)) / (a_in * 256.0);
            $display("S7 audio %0s: pitch %0.3f Hz (want %0.1f), peak %0.0f (want %0.0f), max step %0d (sine %0.0f), noise %0.4f, mean %0.0f, %0d crossings, %0d big steps",
                     name, fr, f_hz, pk, a_in * 256.0, mx_step, a_in * 256.0 * PI2 * f_hz / 48000.0, noise_out, mean, ncr, nbig);
            if (chk_pitch != 0) begin
                if (fr < f_hz * (1.0 - PTOL10 / 10000.0) || fr > f_hz * (1.0 + PTOL10 / 10000.0)) begin errs = errs + 1; $display("FAIL %0s pitch", name); end
                if (pk < a_in * 256.0 * 0.97 || pk > a_in * 256.0 * 1.03) begin errs = errs + 1; $display("FAIL %0s amplitude", name); end
            end
            if (nbig > (OVJUMP != 0 ? over : 0)) begin errs = errs + 1; $display("FAIL %0s step (click, drop or double)", name); end
            if (noise_out > max_noise) begin errs = errs + 1; $display("FAIL %0s noise %0.4f > %0.4f", name, noise_out, max_noise); end
            if (OFF != 0 && (mean > 0.02 * a_in * 256.0 || mean < -0.02 * a_in * 256.0)) begin errs = errs + 1; $display("FAIL %0s DC not removed", name); end
        end
    endtask

    real nz_l, nz_r, expect_pairs;
    integer i0, dp;
    initial begin
        void'($value$plusargs("hold=%d", HOLDN)); void'($value$plusargs("len=%d", HOLDLEN));
        void'($value$plusargs("long_at=%d", LONG_AT)); void'($value$plusargs("long_us=%d", LONG_US));
        void'($value$plusargs("off=%d", OFF)); void'($value$plusargs("run=%d", RUN_US)); void'($value$plusargs("t0=%d", T0_US));
        void'($value$plusargs("tag=%d", TAG)); void'($value$plusargs("rec=%d", REC_US)); void'($value$plusargs("ovjump=%d", OVJUMP)); void'($value$plusargs("ptol=%d", PTOL10)); void'($value$plusargs("fill=%d", CHK_FILL)); void'($value$plusargs("under=%d", CHK_UNDER));
        #1000 rst = 0;
        #(RUN_US * 1000.0);
        i0 = T0_US / 21;                                  // 48 kHz frames: 20.83 us each
        // noise limit: the box filter averages the 2 MHz square away; the point sample (control) does not
        if (REC_US > 0) begin                              // a run with a long stall: steps over everything, tone and noise after the recovery
            analyse("left-all ", 0, 1000.0, 8000.0, i0, nfr, 0, 1.0e9, nz_l);
            analyse("right-all", 1, 1700.0, 4000.0, i0, nfr, 0, 1.0e9, nz_r);
            i0 = REC_US / 21;
        end
        analyse("left ", 0, 1000.0, 8000.0, i0, nfr, 1, 0.03, nz_l);
        analyse("right", 1, 1700.0, 4000.0, i0, nfr, 1, 0.03, nz_r);
        expect_pairs = $floor(st_edges * 48000.0 / 32083333.0);
        dp = (pairs - $rtoi(expect_pairs)) & 16'hFFFF; if (dp > 32768) dp = dp - 65536;
        $display("S7 audio run %0d: machine edges %0d, pairs written %0d (expected %0d, diff %0d), blocked %0.2f %%, lost %0d, fill %0d..%0d (now %0d), underflows %0d, overflows %0d, frames %0d",
                 TAG, st_edges, pairs, $rtoi(expect_pairs), dp, 100.0 * st_blocked / (st_edges + st_blocked), st_lost, fmin, fmax, fill, under, over, nfr);
        if (dp < -1 || dp > 1) begin errs = errs + 1; $display("FAIL pairs written vs machine time"); end
        if (CHK_UNDER != 0 && (under != 0 || over != 0)) begin errs = errs + 1; $display("FAIL underflow / overflow"); end
        if (CHK_UNDER == 0 && under == 0) begin errs = errs + 1; $display("FAIL the long stall caused no underflow (the test did not test)"); end
        if (CHK_FILL != 0 && (fmin < 480 - 120 || fmax > 480 + 120)) begin errs = errs + 1; $display("FAIL fill left the target band"); end
        if (errs == 0) $display("S7 audio run %0d: PASS", TAG); else $display("S7 audio run %0d: FAIL", TAG);
        $finish;
    end
endmodule
