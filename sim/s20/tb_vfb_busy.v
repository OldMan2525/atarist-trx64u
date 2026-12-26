// S20: st_vfb behind a DDR2 port that is busy for long stretches (up to HOLD ui clocks without a grant), with the real st_ce: the "machine" writes one
// word every 16 machine clocks (a 68000 MOVEM / blitter write every 8 MHz bus cycle pair is 500 ns = 16 clk32; here 4 = the bus at its limit) and
// stops when st_ce stops it. PASS: no write lost, every visible byte's pixels in place. CTL=1: the stall is not connected: writes must be lost.
`timescale 1ns / 1ps
module tb_vfb_busy;
    parameter integer N = 20000, HOLD = 1500, CTL = 0;
    localparam [26:0] VB = 27'h0D00000;
    reg clk = 0; always #14.5 clk = ~clk;
    reg ui = 0;  always #6.667 ui = ~ui;
    reg rst = 1;
    wire ce, stall; wire [15:0] drops; wire [31:0] writes, lost; wire [17:0] lag;
    st_ce #(.FTW(32'd3996109113)) u_ce (.clk(clk), .rst(rst), .hold(1'b0), .freeze(1'b0), .stall(CTL ? 1'b0 : stall), .ce(ce), .st_edges(), .st_blocked(), .st_lost(lost), .st_lag_max(lag), .lag());
    reg w = 0; reg [1:0] ds = 0; reg [16:0] off = 0; reg [15:0] din = 0;
    wire [26:0] oa; wire oe; wire [127:0] od; reg ordy = 0; wire prdy;
    reg pen = 0; reg [26:0] pa = 0; integer pn = 0;
    st_vfb #(.VB(VB)) dut (.clk(clk), .rst(rst), .w(w), .ds(ds), .off(off), .din(din), .drops(drops), .writes(writes), .stall(stall), .ui_clk(ui), .ui_rst(rst),
        .p_addr(pa), .p_cmd(3'b000), .p_en(pen), .p_data(128'd5), .p_rdy(prdy), .o_addr(oa), .o_cmd(), .o_en(oe), .o_data(od), .o_rdy(ordy));
    integer seed = 11, busy = 0, k;
    reg [127:0] m [0:163839]; reg [16:0] ref_ [0:163839];
    initial for (k = 0; k < 163840; k = k + 1) ref_[k] = 17'h10000;
    always @(posedge ui) begin
        ordy <= 0;
        if (busy != 0) busy <= busy - 1;
        else if (({$random(seed)} % 4000) == 0) busy <= {$random(seed)} % HOLD;
        else if (oe && !ordy && ({$random(seed)} % 3) == 0) begin ordy <= 1; if (oa >= VB) m[(oa - VB) >> 3] = od; else pn = pn + 1; end
        if (pen && prdy) begin pen <= 0; pa <= pa + 8; end else if (!pen) pen <= 1;                  // the frame writer asks all the time
        if (pa >= 27'h100000) pa <= 0;
    end
    integer mc = 0, n = 0, e = 0, c = 0, j; reg [16:0] o; reg [1:0] d; reg [15:0] v; reg [127:0] x;
    always @(posedge clk) begin                       // the take: the base clock after a machine edge
        w <= 0;
        if (ce && !rst && n < N) begin mc = mc + 1;
            if (mc % 16 == 0) begin o = {$random(seed)} % 81920; d = 1 + {$random(seed)} % 3; v = $random(seed);
                w <= 1; off <= o; ds <= d; din <= v; n = n + 1;
                if (d[1]) ref_[2*o] = v[15:8]; if (d[0]) ref_[2*o+1] = v[7:0]; end end
    end
    initial begin
        #200 rst = 0; wait (n == N); #400000;
        for (k = 0; k < 163840; k = k + 1) if (!ref_[k][16]) begin c = c + 1; for (j = 0; j < 8; j = j + 1) x[16*j +: 16] = ref_[k][7-j] ? 16'h0000 : 16'hFFFF; if (m[k] !== x) e = e + 1; end
        $display("S20 vfb busy (CTL=%0d): %0d writes, %0d frame-writer beats, %0d checks, drops %0d, wrong %0d, deepest machine lag %0d clocks, ticks lost %0d: %0s", CTL, n, pn, c, drops, e, lag, lost, (e == 0 && drops == 0 && lost == 0) ? "PASS" : "FAIL");
        $finish;
    end
endmodule
