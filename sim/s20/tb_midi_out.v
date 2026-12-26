// S20: MegaST's acia.v (the MIDI ACIA, as atarist_m65 instantiates it) sends bytes on the gated machine clock; st_midi_rx reads them. The real st_ce
// with random memory holds, long stalls and Freezes in the middle of bytes. PASS: every byte in order, no overflow; then an overflow is seen and cleared.
`timescale 1ns / 1ps
module tb_midi_out;
    localparam N = 400;
    reg clk = 0; always #14.5 clk = ~clk; reg cpu = 0; always #5 cpu = ~cpu;
    reg rst = 1, hold = 0, frz = 0, stall = 0; wire ce;
    st_ce #(.FTW(32'd3996109113)) u_ce (.clk(clk), .rst(rst), .hold(hold), .freeze(frz), .stall(stall), .ce(ce), .st_edges(), .st_blocked(), .st_lost(), .st_lag_max(), .lag());
    reg gl; always @(clk or ce) if (!clk) gl = ce; wire clk32 = clk & gl;                     // BUFGCE
    reg mrst = 1, sel = 0, rs = 0, rw = 1; reg [7:0] din = 0; wire [7:0] dout; wire tx; reg [4:0] ec = 0; always @(posedge clk32) ec <= ec + 1; wire E = ec[4];
    acia a (.clk(clk32), .E(E), .reset(mrst), .din(din), .sel(sel), .rs(rs), .rw(rw), .dout(dout), .irq(), .tx(tx), .rx(1'b1), .dout_strobe());
    reg pop = 0, oc = 0; wire [7:0] q; wire empty, ovf;
    st_midi_rx #(.AW(`FAW)) dut (.clk(clk), .rst(rst), .ce(ce), .rxd(tx | mrst), .rclk(cpu), .rrst(rst), .pop(pop), .ovf_clr_tgl(oc), .data(q), .empty(empty), .ovf(ovf));
    integer seed = 5, nr = 0, bad = 0, i; reg [7:0] s [0:N+99]; reg drain = 1; reg done = 0; integer fz = 0;
    always @(posedge clk) begin hold <= ({$random(seed)} % 12) == 0; end
    initial forever begin #(({$random(seed)} % 200000) + 20000); frz = 1; fz = fz + 1; #(({$random(seed)} % 300000)); frz = 0; #30000 stall = 1; #(({$random(seed)} % 9000)) stall = 0; end
    task acc(input r, input reg wr_, input [7:0] v); begin @(posedge clk32); #1; while (ec != 5'd20) begin @(posedge clk32); #1; end sel = 1; rs = r; rw = ~wr_; din = v; while (ec != 5'd18) begin @(posedge clk32); #1; end sel = 0; rw = 1; end endtask
    reg [7:0] st;
    task send(input [7:0] v); begin st = 0; while (!st[1]) begin @(posedge clk32); #1 sel = 1; rs = 0; rw = 1; #1 st = dout; sel = 0; end acc(1, 1, v); repeat(80) @(posedge clk32); end endtask
    initial forever begin @(posedge cpu); #1; if (drain && !empty) begin if (q !== s[nr]) begin bad = bad + 1; if (bad < 5) $display("byte %0d: %h want %h", nr, q, s[nr]); end nr = nr + 1; pop = 1; @(posedge cpu); #1 pop = 0; repeat (20) @(posedge cpu); end end
    initial begin
        #500 rst = 0; repeat (200) @(posedge clk32); mrst = 0; acc(0, 1, 8'h03); acc(0, 1, 8'h15);            // master reset, then / 16, 8N1
        for (i = 0; i < N; i = i + 1) begin s[i] = (i < 4) ? {8{i[0]}} : $random(seed); send(s[i]); end
        #2000000; if (nr != N || ovf) bad = bad + 1;
        $display("S20 midi out: %0d of %0d bytes, %0d freezes, %0d wrong, overflow %0d", nr, N, fz, bad, ovf);
        drain = 0; for (i = 0; i < (1 << `FAW) + 3; i = i + 1) send(8'h55); #2000000; if (!ovf) begin bad = bad + 1; $display("overflow not reported"); end
        oc = ~oc; #1000; if (ovf) begin bad = bad + 1; $display("overflow not cleared"); end
        $display("S20 midi out: %0s", bad == 0 ? "PASS" : "FAIL"); $finish;
    end
endmodule
