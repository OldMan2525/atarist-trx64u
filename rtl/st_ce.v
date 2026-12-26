// S3: the clock enable of the ST machine (st_mem's partner). Written for this project.
//
// The machine runs on a gated clock: BUFGCE(base clock, CE). `ce` drives the BUFGCE's CE pin: ce = 1 in the clock before a base edge
// means that edge is a rising edge of the machine clock (a "machine edge"). The BUFGCE latches CE while the base clock is low, so `ce`
// may be combinational (it must only be stable, setup, before the rising edge): it is `tick | owed` AND NOT `hold`, where hold comes
// from st_mem's BRAM output. st_mem gets the same wire as `m_edge`.
//
// NCO: `tick` fires at exactly F_st / F_base on average (FTW = 2^32 * F_st / F_base). A tick is owed until a machine edge is
// granted for it: while `hold` blocks, ticks pile up in `owed`; afterwards the machine gets an edge in every base clock
// until `owed` is zero again (the base clock is faster than F_st, so it catches up). Averaged over a few ms the machine
// keeps real time as long as the stalls take less than (F_base - F_st) / F_base of the time (5.6 % at 34 MHz).
//   `owed` is the lag of the machine behind real time, in machine clocks (st_lag_max = its maximum).
//   A debt beyond 2^DW - 1 is dropped and counted (st_lost): the machine then really runs slow.
// S12 (Opus): `freeze` (the app's Freeze, st_core pause_eff) stops the machine WITHOUT a debt: the ticks of the freeze are not owed.
// Before, the freeze went in through `hold`: the debt filled to 8.2 ms (st_lost counted the rest) and after the resume the machine ran
// on every base clock (7.5 % fast) for about 110 ms, so the keyboard ACIA sampled the IKBD's line 7.5 % fast and tore every byte of
// that time (16x oversampling: data bit 7 is read in bit 6). The debt owed before the freeze stays and is paid after it.
`timescale 1ns / 1ps
module st_ce #(
    parameter [31:0] FTW = 32'd4052848999,        // 2^32 * 32.083333 / 34
    parameter        DW  = 18                     // 2^18 ticks = 8.2 ms of lag
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        hold,                       // st_mem: do not grant the next machine edge
    input  wire        freeze,                     // S12: no machine edge, and no tick is owed for it
    input  wire        stall,                      // S20: no machine edge from the next base clock on, the ticks are owed (st_vfb: its FIFO is nearly full); a flop
    output wire        ce,                         // the next base edge is a machine edge
    output reg [31:0]  st_edges = 32'd0,           // machine edges granted
    output reg [31:0]  st_blocked = 32'd0,         // base clocks in which hold stopped an edge that was due
    output reg [31:0]  st_lost = 32'd0,            // ticks dropped because the debt was full
    output reg [DW-1:0] st_lag_max = {DW{1'b0}},   // the deepest debt, in machine clocks
    output wire [DW-1:0] lag                       // the debt now
);
    reg  [31:0]  acc  = 32'd0;
    reg          tick = 1'b0;                      // this clock's tick (the carry of the accumulator, one clock ahead)
    reg  [DW-1:0] owed = {DW{1'b0}};
    wire [32:0]  sum  = {1'b0, acc} + {1'b0, FTW};
    wire         due  = tick | (|owed);
    // S20: freeze, stall and rst reach the gate as ONE flop (ce is the tight path: st_mem's hold comes out of a block RAM); one base clock later than before
    reg          frz = 1'b0, blk = 1'b1;
    always @(posedge clk) begin frz <= freeze; blk <= freeze | stall | rst; end
    assign ce  = due & ~hold & ~blk;
    assign lag = owed;
    wire [DW:0]  nxt  = {1'b0, owed} + {{DW{1'b0}}, tick & ~frz} - {{DW{1'b0}}, ce};
    always @(posedge clk) begin
        if (rst) begin
            acc <= 32'd0; tick <= 1'b0; owed <= {DW{1'b0}};
        end else begin
            acc  <= sum[31:0];
            tick <= sum[32];
            if (nxt[DW]) begin                     // the debt does not fit: drop this tick
                owed <= {DW{1'b1}};
                st_lost <= st_lost + 32'd1;
            end else begin
                owed <= nxt[DW-1:0];
                if (nxt[DW-1:0] > st_lag_max) st_lag_max <= nxt[DW-1:0];
            end
            if (ce) st_edges <= st_edges + 32'd1;
            if (due & hold & ~frz) st_blocked <= st_blocked + 32'd1;
        end
    end
endmodule
