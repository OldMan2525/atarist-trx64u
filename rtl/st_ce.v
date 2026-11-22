// S3: the clock enable of the ST machine (st_mem's partner). Written for this project.
//
// The machine runs on a gated clock: BUFGCE(base clock, ce latched while the base clock is low). `ce` is the flop that feeds the
// BUFGCE's CE pin: ce = 1 after base edge j means base edge j+1 is a rising edge of the machine clock (a "machine edge").
// st_mem gets the same flop as `m_edge`, so it counts machine edges and not base clocks.
//
// NCO: `tick` fires at exactly F_st / F_base on average (FTW = 2^32 * F_st / F_base). A tick is owed until a machine edge is
// granted for it: while `hold` (from st_mem) blocks, ticks pile up in `owed`; afterwards the machine gets an edge in every base
// clock until `owed` is zero again (the base clock is faster than F_st, so it catches up). Averaged over a few ms the machine
// keeps real time as long as the stalls take less than (F_base - F_st) / F_base of the time (5.6 % at 34 MHz).
//   `owed` is the lag of the machine behind real time, in machine clocks (st_lag_max = its maximum).
//   A debt beyond 2^DW - 1 is dropped and counted (st_lost): the machine then really runs slow.
`timescale 1ns / 1ps
module st_ce #(
    parameter [31:0] FTW = 32'd4052848999,        // 2^32 * 32.083333 / 34
    parameter        DW  = 18                     // 2^18 ticks = 8.2 ms of lag
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        hold,                       // st_mem: do not grant the next machine edge
    output reg         ce = 1'b0,
    output reg [31:0]  st_edges = 32'd0,           // machine edges granted
    output reg [31:0]  st_blocked = 32'd0,         // base clocks in which hold stopped an edge that was due
    output reg [31:0]  st_lost = 32'd0,            // ticks dropped because the debt was full
    output reg [DW-1:0] st_lag_max = {DW{1'b0}},   // the deepest debt, in machine clocks
    output wire [DW-1:0] lag                       // the debt now
);
    reg  [31:0]  acc  = 32'd0;
    reg  [DW-1:0] owed = {DW{1'b0}};
    wire [32:0]  sum  = {1'b0, acc} + {1'b0, FTW};
    wire         tick = sum[32];
    wire [DW:0]  avail = {1'b0, owed} + {{DW{1'b0}}, tick};
    wire         due  = |avail;
    wire         go   = due & ~hold;
    wire [DW:0]  nxt  = avail - {{DW{1'b0}}, go};
    assign lag = owed;
    always @(posedge clk) begin
        if (rst) begin
            acc <= 32'd0; owed <= {DW{1'b0}}; ce <= 1'b0;
        end else begin
            acc  <= sum[31:0];
            ce   <= go;
            if (nxt[DW]) begin                     // the debt does not fit: drop this tick
                owed <= {DW{1'b1}};
                st_lost <= st_lost + 32'd1;
            end else begin
                owed <= nxt[DW-1:0];
                if (nxt[DW-1:0] > st_lag_max) st_lag_max <= nxt[DW-1:0];
            end
            if (go) st_edges <= st_edges + 32'd1;
            if (due & hold) st_blocked <= st_blocked + 32'd1;
        end
    end
endmodule
