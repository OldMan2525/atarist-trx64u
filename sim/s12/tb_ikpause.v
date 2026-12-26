// S12 step 1 (Opus): the Freeze and the IKBD -> keyboard ACIA link. Written for this project.
//
// The core's clocking around the link, with the real st_ce and st_ikbd_ce and MegaST's acia.v (the receiver, clk_32):
//   base clock 34.483 MHz -> st_ce -> BUFGCE model = clk32 (the machine, the ACIA, a model CPU that reads every byte);
//   st_ikbd_ce -> clk2 (2.005 MHz) -> an 8N1 sender, 256 clk2 per bit (= the ACIA's 4096 clk32 per bit), as the HD6301's SCI.
// The sender sends N bytes, a few with an idle gap; FR freezes of random length (1-14 ms, beyond st_ce's 8.2 ms debt) fall at
// random points of the stream (inside bytes too). Random st_mem stalls (hold bursts) run all the time, as on the board.
// PASS: every byte arrives, in order, unchanged, no framing error, no overrun.
//   MODE 0 = S21: the IKBD's clock comes from the machine's edges                              -> must PASS, HEAVY too
//   MODE 3 = the S12 fix (up to v0.3.8): freeze -> st_ce.freeze and the free NCO's hold         -> must PASS, but FAIL with HEAVY = 1
//   MODE 1 = before S12: freeze -> st_ce.hold only, the IKBD runs on                        -> must FAIL (bytes lost / torn)
//   MODE 2 = IKBD held, but the freeze still through st_ce.hold (the debt and the 7.5 % burst) -> must FAIL (bytes after a resume torn)
// iverilog -g2012 -P tb_ikpause.MODE=0 tb_ikpause.v st_ce.v st_ikbd_ce.v ../s21/old_ikbd_ce.v <MegaST>/CORE/AtariST_MiSTer/rtl/acia.v
`timescale 1ns / 1ps
module tb_ikpause;
    parameter integer MODE = 0;
    parameter integer N    = 160;      // bytes
    parameter integer FR   = 14;       // freezes
    parameter integer SEED = 1;
    parameter integer HEAVY = 0;

    // ---------------------------------------------------------------- base clock 34.483 MHz (29.0 ns)
    reg clk = 1'b0;
    always #14.5 clk = ~clk;
    reg rst = 1'b1;
    reg arst = 1'b1;                   // the machine's reset (clk32 does not run while st_ce is in reset)

    reg pause = 1'b0;                  // pause_eff (base clock)
    reg stall = 1'b0;                  // st_mem's hold
    wire ce, ik_ce, clk2, c2n, c2o, cen, ceo;
    st_ce #(.FTW(32'd3996109113)) u_ce (.clk(clk), .rst(rst),
        .hold(stall | ((MODE == 1 || MODE == 2) ? pause : 1'b0)), .freeze((MODE == 0 || MODE == 3) ? pause : 1'b0), .stall(1'b0), .ce(ce),
        .st_edges(), .st_blocked(), .st_lost(), .st_lag_max(), .lag());
    st_ikbd_ce u_ik (.clk(clk), .rst(rst), .m_edge(ce), .clk2(c2n), .ce(cen));                                                      // S21
    old_ikbd_ce #(.FTW(32'd499513639)) u_old (.clk(clk), .rst(rst), .hold(MODE != 1 ? pause : 1'b0), .clk2(c2o), .ce(ceo));         // the controls
    assign clk2 = (MODE == 0) ? c2n : c2o, ik_ce = (MODE == 0) ? cen : ceo;

    // BUFGCE model: CE latched while the base clock is low
    reg ce_l = 1'b0;
    always @(clk or ce) if (!clk) ce_l = ce;
    wire clk32 = clk & ce_l;

    // random st_mem stalls: a burst of 5-40 base clocks with probability 1/1024 per clock (about 2 % of the time; board 0.2-0.9 %, budget 3 %)
    // HEAVY = 1 (S21): besides, for 6 ms out of 15 the memory holds the machine 12 % of the time, as a program does that never hits the cache: it falls
    // behind and catches up 7.5 % fast (whole core, sim/s21/sys: 8-11 % held, 0.3-1.3 ms behind)
    integer seed = SEED, sc = 0, hv = 0;
    always @(posedge clk) begin
        hv <= (hv == 517245) ? 0 : hv + 1;
        if (sc > 0) begin sc <= sc - 1; stall <= (sc > 1); end
        else if (HEAVY != 0 && hv < 206898 && ($random(seed) & 127) < 5) begin sc <= 1 + ({$random(seed)} % 6); stall <= 1'b1; end
        else if (($random(seed) & 1023) == 0) begin sc <= 5 + ({$random(seed)} % 36); stall <= 1'b1; end
        else stall <= 1'b0;
    end

    // ---------------------------------------------------------------- the sender (clk2): 8N1, 256 clk2 per bit
    reg [7:0] sent [0:N-1];
    reg [9:0] sh = 10'h3FF;
    reg [7:0] bc = 8'd0;               // clk2 per bit
    reg [3:0] nb = 4'd0;               // bits left in the frame
    reg [15:0] gap = 16'd0;            // idle clk2 before the next byte
    integer si = 0;
    reg tx = 1'b1;
    reg sending = 1'b0, start_tx = 1'b0;
    always @(posedge clk2) begin
        if (nb != 0) begin
            if (bc == 8'd255) begin bc <= 8'd0; sh <= {1'b1, sh[9:1]}; tx <= sh[1]; nb <= nb - 4'd1; end
            else bc <= bc + 8'd1;
        end else if (gap != 0) begin
            gap <= gap - 16'd1;
        end else if (start_tx && si < N) begin
            sh <= {1'b1, sent[si], 1'b0}; tx <= 1'b0; nb <= 4'd10; bc <= 8'd0;
            gap <= (($random(seed) & 7) == 0) ? (16'd100 + ({$random(seed)} % 3000)) : 16'd0;
            si = si + 1;
        end
    end

    // ---------------------------------------------------------------- the ACIA (clk32) and a model CPU
    // E: 1/32 of clk32 (about 1 MHz); every register access is one E period wide
    reg [4:0] ed = 5'd0;
    always @(posedge clk32) ed <= ed + 5'd1;
    wire E = ed[4];
    reg sel = 1'b0, rs = 1'b0, rw = 1'b1; reg [7:0] din = 8'h00;
    wire [7:0] dout; wire irq, atx;
    acia u_acia (.clk(clk32), .E(E), .reset(arst), .din(din), .sel(sel), .rs(rs), .rw(rw), .dout(dout), .irq(irq),
        .tx(atx), .rx(tx), .dout_strobe());

    initial u_acia.serial_clk = 12'd0;  // acia.v has no reset for it (0 in the FPGA, x in the sim)

    reg [7:0] got [0:N-1];
    integer gi = 0, ferr = 0, ovr = 0;
    reg E_q = 1'b0;
    reg [1:0] cst = 2'd0;              // 0 idle, 1 CR write, 2 status read, 3 data read
    reg cr_done = 1'b0;
    wire e_rise = E & ~E_q;
    always @(posedge clk32) begin
        E_q <= E;
        if (e_rise && !arst) begin
            // the access of the last E period ends here (acia.v acts on this rising edge of E)
            if (cst == 2'd3) begin
                if (gi < N) got[gi] = dout;
                gi = gi + 1;
            end
            if (cst == 2'd1) cr_done <= 1'b1;
            // the next access
            if (!cr_done && cst == 2'd0) begin cst <= 2'd1; sel <= 1'b1; rs <= 1'b0; rw <= 1'b0; din <= 8'h96; end   // div 64, 8N1, rx irq
            else if (cr_done && cst == 2'd0 && irq) begin cst <= 2'd2; sel <= 1'b1; rs <= 1'b0; rw <= 1'b1; end
            else if (cst == 2'd2) begin cst <= 2'd3; sel <= 1'b1; rs <= 1'b1; rw <= 1'b1; end
            else begin cst <= 2'd0; sel <= 1'b0; rw <= 1'b1; end
        end
    end
    // framing errors and overruns: the receiver's own flags, counted where they rise
    reg fe_q = 1'b0, ov_q = 1'b0;
    always @(posedge clk32) begin
        fe_q <= u_acia.serial_rx_frame_error; ov_q <= u_acia.serial_rx_overrun;
        if (u_acia.serial_rx_frame_error & ~fe_q) ferr = ferr + 1;
        if (u_acia.serial_rx_overrun & ~ov_q) ovr = ovr + 1;
    end

    // ---------------------------------------------------------------- the run
    integer k, bad, fi;
    real t_byte;
    initial begin
        for (k = 0; k < N; k = k + 1) sent[k] = $random(seed);
        sent[0] = 8'hF8; sent[1] = 8'h00; sent[2] = 8'hFF; sent[3] = 8'h55; sent[4] = 8'hAA;   // a mouse header, all-0, all-1, patterns
        repeat (20) @(posedge clk);
        rst = 1'b0;
        #(20_000); arst = 1'b0;
        #(200_000);                            // the CR write
        start_tx = 1'b1;
        // freezes at random points of the stream
        for (fi = 0; fi < FR; fi = fi + 1) begin
            #(1000 * (3000 + {$random(seed)} % 9000));             // 3-12 ms of running
            @(posedge clk); pause = 1'b1;
            #(1000 * (1000 + {$random(seed)} % 13000));            // 1-14 ms frozen
            @(posedge clk); pause = 1'b0;
        end
        wait (si == N);
        #(20_000_000);                         // the last bytes and any catch-up
        bad = 0;
        for (k = 0; k < N && k < gi; k = k + 1) if (got[k] !== sent[k]) begin
            if (bad < 6) $display("  byte %0d: sent %02h got %02h", k, sent[k], got[k]);
            bad = bad + 1;
        end
        $display("tb_ikpause MODE=%0d: sent %0d, received %0d, wrong %0d, framing errors %0d, overruns %0d, freezes %0d",
                 MODE, N, gi, bad, ferr, ovr, FR);
        if (gi == N && bad == 0 && ferr == 0 && ovr == 0) $display("tb_ikpause MODE=%0d: PASS", MODE);
        else $display("tb_ikpause MODE=%0d: FAIL", MODE);
        $finish;
    end
endmodule
