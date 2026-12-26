// S3 check 2: the real-time side of the sim. st_ce + st_mem + the DDR2 UI model + a frame-writer burst injector, as ONE Verilated model
// (Vst_rt) that tb.cpp drives next to the machine's model: clk (the base clock) and ui_clk are toggled by C++ on a picosecond grid,
// the machine's mem_* signals are applied before the base edge at which the machine edge is granted (st_rt_eng.h).
`timescale 1ns / 1ps
module st_rt #(
    parameter RD_LAT     = 8,
    parameter MISS_LAT   = 4,
    parameter STALL_PCT  = 3,
    parameter BURST_P10K = 30,
    parameter BURST_MAX  = 48,
    parameter ROM_WR     = 1,
    parameter [31:0] FTW = 32'd4052848999
) (
    input  wire        clk,
    input  wire        ui_clk,
    input  wire        rst,
    input  wire        flush,
    input  wire        m_en, req, we,
    input  wire  [1:0] ds,
    input  wire [23:0] addr,
    input  wire [15:0] din,
    input  wire        rom_oe,
    input  wire [23:0] rom_addr,
    output wire        ce,
    output wire [15:0] dout,
    output wire [15:0] rom_dout,
    output wire        take_o,
    output wire        hold,
    output wire [31:0] s_cycles, s_reads, s_miss, s_writes, s_pf, s_rowr, s_stalled, s_hold_clk, s_viol, s_age_max,
    output wire [31:0] c_edges, c_blocked, c_lost,
    output wire [17:0] c_lag_max, c_lag
);
    localparam [26:0] BASE = 27'h0000000, TOS_BASE = 27'h0200000, CART_BASE = 27'h0220000;   // 8 MB DDR2 model
    st_ce #(.FTW(FTW)) cegen (.clk(clk), .rst(rst), .hold(hold), .freeze(1'b0), .stall(1'b0), .ce(ce), .st_edges(c_edges), .st_blocked(c_blocked),
        .st_lost(c_lost), .st_lag_max(c_lag_max), .lag(c_lag));

    wire ui_rst, calib;
    wire [26:0] c_addr; wire [2:0] c_cmd; wire c_en; wire [127:0] c_wdf_data; wire [15:0] c_wdf_mask; wire c_wdf_wren;
    wire [127:0] app_rd_data; wire app_rd_valid, app_rdy, app_wdf_rdy, quiet;

    // the frame writer: bursts that hold the port
    reg [31:0] bs = 32'h1234567;
    reg        burst = 0; integer burst_n = 0;
    always @(posedge ui_clk) begin
        bs <= {bs[30:0], bs[31] ^ bs[21] ^ bs[1] ^ bs[0]};
        if (burst) begin if (burst_n <= 1) burst <= 0; burst_n <= burst_n - 1; end
        else if ((bs[13:0] % 10000) < BURST_P10K) begin burst <= 1; burst_n <= 1 + (bs[27:16] % BURST_MAX); end
    end
    wire c_is_rd = (c_cmd == 3'b001);
    mig_ui_model #(.MEM_WORDS(1 << 19), .RD_LAT(RD_LAT), .MISS(MISS_LAT), .STALL_PCT(STALL_PCT), .CALIB(100)) ddr (
        .ui_clk(ui_clk), .ui_rst(ui_rst), .calib_done(calib),
        .app_addr(c_addr), .app_cmd(c_cmd), .app_en(c_en & ~burst & (c_is_rd | app_wdf_rdy)), .app_rdy(app_rdy),
        .app_wdf_data(c_wdf_data), .app_wdf_mask(c_wdf_mask), .app_wdf_wren(c_wdf_wren & app_rdy & ~burst),
        .app_wdf_rdy(app_wdf_rdy), .app_rd_data(app_rd_data), .app_rd_data_valid(app_rd_valid));
    wire c_rdy = app_rdy & ~burst & (c_is_rd | app_wdf_rdy);

    st_mem #(.BASE(BASE), .TOS_BASE(TOS_BASE), .CART_BASE(CART_BASE), .ROM_WR(ROM_WR)) mem (
        .clk(clk), .rst(rst), .flush(flush), .m_edge(ce), .hold(hold),
        .clk_8_en(m_en), .req(req), .we(we), .ds(ds), .addr(addr), .din(din), .dout(dout),
        .rom_oe(rom_oe), .rom_addr(rom_addr), .rom_dout(rom_dout), .take_o(take_o), .quiet(quiet),
        .ui_clk(ui_clk), .ui_rst(ui_rst | ~calib), .c_addr(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_rdy),
        .c_wdf_data(c_wdf_data), .c_wdf_mask(c_wdf_mask), .c_wdf_wren(c_wdf_wren), .c_wdf_rdy(app_wdf_rdy),
        .c_rd_data(app_rd_data), .c_rd_valid(app_rd_valid),
        .st_cycles(s_cycles), .st_reads(s_reads), .st_miss(s_miss), .st_writes(s_writes), .st_pf(s_pf), .st_rowr(s_rowr),
        .st_stalled(s_stalled), .st_hold_clk(s_hold_clk), .st_viol(s_viol), .st_age_max(s_age_max));
endmodule
