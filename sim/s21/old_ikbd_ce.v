// S21: the IKBD clock as it was up to v0.3.8 (a free NCO), only for the controls of the benches (they must fail with it)
// S5: the free IKBD clock of the ST machine. Written for this project.
//
// The HD63701 runs at F_st / 16 = 2.005208 MHz and is NOT stalled with the machine (S2 decision: the ACIA link, 7812.5 baud, does not
// notice stalls, but it does notice a machine that falls behind real time). So this NCO runs on the ungated base clock, next to st_ce,
// and never sees `hold`. One accumulator at twice the rate toggles `clk2`; `ce` is high for one base clock together with each rising
// edge of `clk2` (the first base clock of its high phase). Use `clk2` where the IKBD wants a clock net (S9: it is a separate domain,
// 2-FF synchronisers on ikbd_reset and both serial lines), `ce` where an enable on the base clock is enough.
// Jitter: every interval is a whole number of base clocks, so a period is floor or ceil of F_base / 2.005208 (16 or 17 at 34 MHz);
// the average is exact (FTW = 2^32 * (F_st / 8) / F_base).
// S12 (Opus): `hold` = the Freeze (st_core pause_eff) stops the IKBD together with the machine. The keyboard ACIA (acia.v) runs on
// clk_32 and stops with the machine; an IKBD that ran on sent its bytes (the breaks of the keys held when the menu opened, mouse
// packets) into a stopped receiver: lost, and the byte on the line at the freeze came out torn. Held together, the serial line is
// only stretched in time. Stalls (st_mem's hold) do NOT reach here: S2's real-time decision stands for them.
`timescale 1ns / 1ps
module old_ikbd_ce #(
    parameter [31:0] FTW = 32'd506606125          // 2^32 * (32.083333 / 8) / 34: toggles of clk2 per base clock
) (
    input  wire clk,                               // the ungated base clock (same as st_ce)
    input  wire rst,
    input  wire hold,                              // S12: the Freeze (base clock): clk2 stays where it is, no ce
    (* KEEP = "TRUE" *)                            // S9: a clock net (BUFG); st_timing.xdc puts a generated clock on clk2_reg/Q
    output reg  clk2 = 1'b0,                       // 2.005208 MHz
    output reg  ce   = 1'b0                        // one base clock, with each rising edge of clk2
);
    reg  [31:0] acc = 32'd0;
    wire [32:0] sum = {1'b0, acc} + {1'b0, FTW};
    always @(posedge clk) begin
        if (rst) begin
            acc <= 32'd0; clk2 <= 1'b0; ce <= 1'b0;
        end else if (hold) begin
            ce  <= 1'b0;
        end else begin
            acc <= sum[31:0];
            ce  <= sum[32] & ~clk2;
            if (sum[32]) clk2 <= ~clk2;
        end
    end
endmodule
