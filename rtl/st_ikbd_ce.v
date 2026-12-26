// S21: the IKBD's clock, divided from the machine's own edges. Written for this project.
//
// The HD6301 runs at F_st / 16 (2.005 MHz) and talks to the keyboard ACIA over a 7812.5 baud line that both ends time by their own clock. A real ST
// has one crystal behind both. S2 / S5 let the HD6301 run on a free NCO in real time, because the link "does not notice stalls". It does: when a
// program works the memory hard the machine falls behind real time, and afterwards it catches up with an edge in every base clock, 7.5 % fast. At
// that speed the ACIA reads bit 7 of a byte inside bit 6 (S12 found the same after the Freeze). Damaged bytes: a key's release turned into another
// code is a key that repeats for ever, and a code turned into $F6..$FF is the head of a packet that swallows the next keys too, so that even
// pressing other keys did not stop the repeat. sim/s21/sys reproduces it on the whole core.
// Now 8 machine edges make one half period of `clk2`: one IKBD bit is exactly 4096 machine clocks whatever the machine does (stall, catch up,
// Freeze, reset), as with one crystal. The average rate is that of st_ce (exact), `clk2` is high and low for at least 8 base clocks.
`timescale 1ns / 1ps
module st_ikbd_ce (
    input  wire clk,                               // the ungated base clock (same as st_ce)
    input  wire rst,
    input  wire m_edge,                            // st_ce.ce: the next base edge is a machine edge
    (* KEEP = "TRUE" *)                            // a clock net (BUFG); st_timing.xdc puts a generated clock on clk2_reg/Q
    output reg  clk2 = 1'b0,
    output reg  ce   = 1'b0                        // one base clock, with each rising edge of clk2 (its first base clock of the high phase)
);
    reg       e = 1'b0;                            // m_edge is st_ce's tight path: one flop is all that hangs on it here
    reg [2:0] n = 3'd0;
    always @(posedge clk) begin
        e <= m_edge;
        if (rst) begin
            e <= 1'b0; n <= 3'd0; clk2 <= 1'b0; ce <= 1'b0;
        end else begin
            ce <= e & (n == 3'd7) & ~clk2;
            if (e) n <= n + 3'd1;
            if (e & (n == 3'd7)) clk2 <= ~clk2;
        end
    end
endmodule
