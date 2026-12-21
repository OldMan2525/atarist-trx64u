// S15 (Opus): st_shlk, the left SHIFT filter against the host's poll blips (SHIFT LOCK). Written for this project.
// clk 34.483 MHz (29 ns); T = 20 ms as built. Scenarios (index 15 = left SHIFT):
//   1 locked shift lock, 40 poll blips of 0.1-15 ms 'up' at random gaps: the output never drops
//   2 a real release (up for good): the output drops between 20 ms and 20 ms + 2 clocks after it
//   3 every other key (here keys 0..63 except 15, random) passes the same clock, also while shift is held
//   4 right SHIFT (index 52) is not filtered: its blips pass
//   5 shift pressed again 10 ms after a release (inside the hold): no gap at the output
// CTL=1: T = 0 (no filter): scenario 1 must fail.
`timescale 1ns / 1ps
module tb_shlk;
    parameter integer CTL = 0;
    parameter integer SEED = 5;
    localparam integer T = CTL ? 0 : 689655;
    reg clk = 0; always #14.5 clk = ~clk;
    reg [63:0] k = 64'd0;
    wire [63:0] q;
    st_shlk #(.T(T)) dut (.clk(clk), .k_in(k), .k_out(q));
    integer seed = SEED, errs = 0, checks = 0, i, n, drops15 = 0, other_bad = 0;
    // watch: index 15 at the output while it should stay down; other bits equal to the input (same clock: combinational)
    reg watch15 = 1'b0;
    always @(posedge clk) begin
        if (watch15 && !q[15]) drops15 = drops15 + 1;
        if ({q[63:16], q[14:0]} !== {k[63:16], k[14:0]}) other_bad = other_bad + 1;
    end
    task wait_ms(input real ms); begin #(ms * 1000000.0); end endtask
    real t_rel, t_drop;
    initial begin
        repeat (10) @(posedge clk);
        // 1: locked shift with blips
        k[15] = 1'b1; wait_ms(1.0); watch15 = 1'b1;
        for (i = 0; i < 40; i = i + 1) begin
            wait_ms(5.0 + ({$random(seed)} % 300) / 10.0);                 // 5-35 ms between polls
            k[15] = 1'b0; wait_ms(0.1 + ({$random(seed)} % 149) / 10.0);   // a blip of 0.1-15 ms
            k[15] = 1'b1;
            k[{$random(seed)} % 15] = $random(seed);                        // 3: other keys change meanwhile
        end
        wait_ms(2.0); watch15 = 1'b0;
        checks = checks + 1; if (drops15 != 0) begin errs = errs + 1; $display("  FAIL 1: the output dropped %0d clocks during blips", drops15); end
        // 2: a real release
        @(posedge clk); #1 k[15] = 1'b0; t_rel = $realtime;
        wait (q[15] == 1'b0); t_drop = $realtime;
        checks = checks + 1;
        if (!CTL && ((t_drop - t_rel) < 19.99e6 || (t_drop - t_rel) > 20.01e6)) begin errs = errs + 1; $display("  FAIL 2: release seen after %0.3f ms", (t_drop - t_rel) / 1e6); end
        // 5: re-press inside the hold, no gap
        k[15] = 1'b1; wait_ms(1.0); watch15 = 1'b1; drops15 = 0;
        k[15] = 1'b0; wait_ms(10.0); k[15] = 1'b1; wait_ms(1.0);
        watch15 = 1'b0;
        checks = checks + 1; if (drops15 != 0) begin errs = errs + 1; $display("  FAIL 5: gap at a re-press inside the hold"); end
        // 4: right SHIFT blips pass
        k[52] = 1'b1; wait_ms(1.0); k[52] = 1'b0; #100;
        checks = checks + 1; if (q[52] !== 1'b0) begin errs = errs + 1; $display("  FAIL 4: right SHIFT held"); end
        // 3
        checks = checks + 1; if (other_bad != 0) begin errs = errs + 1; $display("  FAIL 3: other keys differed on %0d clocks", other_bad); end
        $display("S15 shlk bench (CTL=%0d): %0d checks, %0d errors: %0s", CTL, checks, errs, errs == 0 ? "PASS" : "FAIL");
        $finish;
    end
endmodule
