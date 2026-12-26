// S21: MIDI IN under load: the application's bytes through st_midi into MegaST's acia.v (the MIDI ACIA, 31250 baud) on the machine clock of the real st_ce,
// while the memory holds the machine 12 % of the time for 6 ms out of 15 (it falls behind, then catches up 7.5 % fast) and with Freezes. The tick
// chain is a copy of st_core's. OLD = 1: the sender as it was up to v0.3.8 (bits timed by cpu_clk): must FAIL.
`timescale 1ns / 1ps
module tb_link;
    parameter integer OLD = 0, N = 1500;
    reg clk = 0, cpu = 0, rst = 1; always #14.5 clk = ~clk; always #5 cpu = ~cpu;
    reg pause = 0, stall = 0; wire ce, ik_ce, clk2;
    st_ce #(.FTW(32'd3996109113)) u_ce (.clk(clk), .rst(rst), .hold(stall), .freeze(pause), .stall(1'b0), .ce(ce), .st_edges(), .st_blocked(), .st_lost(), .st_lag_max(), .lag());
    st_ikbd_ce u_ik (.clk(clk), .rst(rst), .m_edge(ce), .clk2(clk2), .ce(ik_ce));
    reg cl = 0; always @(clk or ce) if (!clk) cl = ce; wire clk32 = clk & cl;
    reg [31:0] r = 32'h1ACEB00C; integer hv = 0, sc = 0;
    always @(posedge clk) begin
        r <= {r[30:0], r[31] ^ r[21] ^ r[1] ^ r[0]}; hv <= (hv == 517245) ? 0 : hv + 1;
        if (sc > 0) begin sc <= sc - 1; stall <= sc > 1; end else if (hv < 206898 && r[6:0] < 5) begin sc <= 1 + r[12:10] % 6; stall <= 1; end else stall <= 0;
    end
    reg mtk = 0; always @(posedge clk) if (ik_ce) mtk <= ~mtk;
    reg mtk2 = 0; always @(posedge clk) if (ik_ce & mtk) mtk2 <= ~mtk2;
    reg [2:0] s = 0; always @(posedge cpu) s <= {s[1:0], mtk2};
    reg we = 0; reg [7:0] d = 0; wire [6:0] free, fn, fo; wire tn, to; reg [1:0] rx = 3; always @(posedge clk) rx <= {rx[0], OLD ? to : tn};
    st_midi un (.clk(cpu), .rst(rst), .tick(s[2] ^ s[1]), .we(we), .d(d), .free(fn), .txd(tn));
    old_midi uo (.clk(cpu), .rst(rst), .we(we), .d(d), .free(fo), .txd(to));
    assign free = OLD ? fo : fn;
    reg [4:0] ed = 0; always @(posedge clk32) ed <= ed + 1; reg arst = 1, sel = 0, rs = 0, rw = 1; reg [7:0] din = 0; wire [7:0] q; wire irq;
    acia ua (.clk(clk32), .E(ed[4]), .reset(arst), .din(din), .sel(sel), .rs(rs), .rw(rw), .dout(q), .irq(irq), .tx(), .rx(rx[1]), .dout_strobe());
    initial ua.serial_clk = 0;
    reg [7:0] sent [0:N-1]; integer n = 0, g = 0, bad = 0, fz = 0, k; reg [1:0] st = 0; reg cr = 0, eq = 0;
    always @(posedge clk32) begin eq <= ed[4];
        if (ed[4] & ~eq & ~arst) begin
            if (st == 3) begin if (g < n && q !== sent[g]) bad = bad + 1; g = g + 1; end
            if (!cr && st == 0) begin st <= 1; cr <= 1; sel <= 1; rs <= 0; rw <= 0; din <= 8'h95; end
            else if (st == 0 && irq) begin st <= 3; sel <= 1; rs <= 1; rw <= 1; end
            else begin st <= 0; sel <= 0; rw <= 1; end
        end
    end
    integer sd = 5;
    initial begin
        #500 rst = 0; #20000 arst = 0; #200000;
        while (n < N) begin @(posedge cpu); #1; if (free > 2 && ($random(sd) & 7) != 0) begin d = $random(sd); sent[n] = d; n = n + 1; we = 1; @(posedge cpu); #1 we = 0; @(posedge cpu); end
            else #((({$random(sd)}) % 400) * 1000); end
        #60000000;
        $display("S21 MIDI IN under load, %0s sender: %0d sent, %0d received, %0d wrong, %0d freezes: %0s", OLD ? "old" : "new", N, g, bad, fz, (g == N && bad == 0) ? "PASS" : "FAIL"); $finish;
    end
    always begin #(20000000 + ({$random(sd)} % 30000000)); @(posedge clk); pause = 1; fz = fz + 1; #(1000000 + ({$random(sd)} % 9000000)); @(posedge clk); pause = 0; end
endmodule
