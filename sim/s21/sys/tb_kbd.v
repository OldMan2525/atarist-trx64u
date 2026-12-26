// S21: the whole core with the keyboard at work: kbd.s hammers the memory (so the machine lags and catches up) and logs every byte its keyboard ACIA
// receives; the bench reads the same bytes off the HD6301's line in the HD6301's own time. PASS: both lists are the same (the
// last byte may still be on its way), no overrun, no framing error. With the free IKBD clock of v0.3.8 (rtl before S21) it fails: codes damaged, keys lost.
`timescale 1ns / 1ps
module tb_kbd;
    integer LAT = 26; initial if ($value$plusargs("lat=%d", LAT)) ;
    reg clk = 0, ui = 0, cpu = 0, sys = 0, mclk = 0;
    always #14.5 clk = ~clk; always #6.667 ui = ~ui; always #5 cpu = ~cpu; always #15.86 sys = ~sys; always #40.69 mclk = ~mclk;
    reg rst = 1, frz = 0;
    wire [26:0] ca, ea; wire [2:0] cc, ec; wire cen, een; reg grc = 0, gre = 0; wire [127:0] cd, ed; wire [15:0] cm, em; wire cww, eww;
    reg [127:0] rd = 0; reg crv = 0, erv = 0;
    reg we = 0, re = 0; reg [16:0] a = 0; reg [7:0] d = 0; wire [7:0] q; wire ack;
    st_core dut (.sys_clk(sys), .sys_rst(rst), .cpu_clk(cpu), .cpu_rst(rst), .mclk(mclk), .ui_clk(ui), .ui_rst(rst), .base_raw(clk), .reset_req(1'b0), .pause_req(frz), .paused(), .running(),
        .keys(keys), .joy1(5'd0), .joy2(5'd0), .restore(1'b0),
        .c_addr(ca), .c_cmd(cc), .c_en(cen), .c_rdy(grc), .c_wdf_data(cd), .c_wdf_mask(cm), .c_wdf_wren(cww), .c_wdf_rdy(1'b1), .c_rd_data(rd), .c_rd_valid(crv),
        .e_addr(ea), .e_cmd(ec), .e_en(een), .e_rdy(gre), .e_wdf_data(ed), .e_wdf_mask(em), .e_wdf_wren(eww), .e_rd_valid(erv),
        .pix_color(), .pix_x(), .pix_y(), .audio_sample_en(1'b0), .audio_l(), .audio_r(),
        .cw_we(we), .cw_re(re), .cw_addr(a), .cw_wdata(d), .cw_rdata(q), .cw_ack(ack), .cw_irq(), .px_we(), .px_re(), .px_rdata(8'd0), .px_ev_vsync(1'b0), .px_ev_flip(1'b0),
        .build(32'd0), .ddr_cal(64'd0), .drv_led());
    // DDR2: the 16 MB window (16-bit unit addresses 0x800000..); c before e; busy stretches of up to 6 us for e (the pixel layer reading its lines) and refresh gaps
    reg [127:0] m [0:1048575];
    reg [127:0] pd [0:31]; reg pt [0:31]; integer pl [0:31]; reg [4:0] wp = 0, rp = 0; integer t = 0, eb = 0, cb = 0; reg [31:0] r = 32'h2468ACE1; integer i, stall_e = 0;
    wire [19:0] cx = ca[22:3], ex = ea[22:3];
    always @(posedge ui) begin
        t <= t + 1; r <= {r[30:0], r[31] ^ r[21] ^ r[1] ^ r[0]}; grc <= 0; gre <= 0; crv <= 0; erv <= 0;
        if (eb != 0) eb <= eb - 1; else if (r[9:0] == 0) eb <= r[18:10];
        if (cb != 0) cb <= cb - 1; else if (r[8:0] == 5) cb <= 20;
        if (cen && !grc && cb == 0 && r[3:0] != 0) begin grc <= 1;
            if (cc == 0) begin for (i = 0; i < 16; i = i + 1) if (!cm[i]) m[cx][8*i +: 8] = cd[8*i +: 8]; end
            else begin pd[wp] = m[cx]; pt[wp] = 0; pl[wp] = t + LAT; wp = wp + 1; end
        end else if (een && !gre && cb == 0 && eb == 0 && !(cen && !grc)) begin gre <= 1;
            if (ec == 0) begin for (i = 0; i < 16; i = i + 1) if (!em[i]) m[ex][8*i +: 8] = ed[8*i +: 8]; end
            else begin pd[wp] = m[ex]; pt[wp] = 1; pl[wp] = t + LAT; wp = wp + 1; end
        end
        if (rp != wp && t >= pl[rp]) begin rd <= pd[rp]; if (pt[rp]) erv <= 1; else crv <= 1; rp = rp + 1; end
    end
    task w(input [11:0] x, input [7:0] v); begin @(posedge cpu); #1 we = 1; a = x; d = v; @(posedge cpu); #1 we = 0; repeat (4) @(posedge cpu); end endtask
    task g(input [11:0] x, output [7:0] v); begin @(posedge cpu); #1 re = 1; a = x; @(posedge cpu); #1 re = 0; while (!ack) @(posedge cpu); #1 v = q; repeat (3) @(posedge cpu); end endtask
    reg [63:0] keys = 0; reg [7:0] rom [0:196607]; reg [7:0] ik [0:4095]; reg [7:0] ex_b [0:65535]; integer k, n = 0, got, bad = 0, MS = 900, warm = 0, lagm = 0; reg [7:0] b;
    function [7:0] by(input [22:0] x); by = m[x >> 4][8*(x & 15) +: 8]; endfunction
    wire [15:0] mark = {by(23'h600), by(23'h601)}, errs = {by(23'h602), by(23'h603)}, cnt = {by(23'h604), by(23'h605)};
    // the reference receiver: 256 clk2 a bit, in the HD6301's own clock
    integer tc = 0, ts = 0; reg [7:0] tb;
    always @(posedge dut.machine.clk_2) if (!dut.machine.ikbd_reset) begin
        if (ts == 0) begin if (!dut.machine.ikbd_tx) begin ts <= 1; tc <= 383; end end
        else if (tc != 0) tc <= tc - 1;
        else begin tc <= 255; if (ts <= 8) begin tb = {dut.machine.ikbd_tx, tb[7:1]}; ts <= ts + 1; end else begin ts <= 0; ex_b[n] = tb; n = n + 1; end end
    end
    integer pk;
    integer hb = 0, he = 0; always @(posedge clk) begin if (dut.mem_hold) hb <= hb + 1; he <= he + 1; if (he == 344830) begin if ($test$plusargs("stall")) $display("    10 ms: held %0d of 344830 base clocks, lag %0d; accesses %0d misses %0d stalled %0d", hb, dut.u_ce.lag, dut.st_cycles, dut.st_miss, dut.st_stalled); hb <= 0; he <= 0; end end
    always @(posedge clk) if (dut.u_ce.lag > lagm) lagm <= dut.u_ce.lag;
    initial begin
        for (k = 0; k < 1048576; k = k + 1) m[k] = 0;
        for (k = 0; k < 196608; k = k + 1) rom[k] = 8'hFF;
        $readmemh("kbd.hex", rom); $readmemh("ikbd.hex", ik);
        for (k = 0; k < 196608; k = k + 1) m[20'h40000 + (k >> 4)][8*(k & 15) +: 8] = rom[k];
        for (k = 0; k < 4096; k = k + 1) m[20'h46000 + (k >> 4)][8*(k & 15) +: 8] = ik[k];
        if ($value$plusargs("ms=%d", MS)) ;
        #2000 rst = 0; #20000;
        w(12'h0A1, 8'h03); w(12'h0A2, 8'h2C); w(12'h0A3, 8'h01); w(12'h0A0, 8'h00);
        for (k = 0; k < MS; k = k + 1) begin
            #1000000;
            if (k > 100 && k % 5 == 0) begin pk = 9 + (k / 10) % 6; keys[pk] = (k % 10 == 0); end
            if (k % 100 == 99) $display("  %0d ms: HD6301 sent %0d, 68000 has %0d, errors %0d, lag now %0d, max %0d machine clocks, lost %0d, mark %h", k + 1, n, cnt, errs, dut.u_ce.lag, lagm, dut.u_ce.st_lost, mark);
        end
        keys = 0; #60000000;
        got = cnt;
        if (n - got > 1 || got > n) $display("  counts differ: %0d of %0d", got, n);
        for (k = 0; k < n && k < got; k = k + 1) if (by(23'h1000 + k) !== ex_b[k]) begin bad = bad + 1; if (bad < 8) $display("  byte %0d: sent %h, received %h", k, ex_b[k], by(23'h1000 + k)); end
        $display("S21 whole core keyboard: %0d bytes sent, %0d received, %0d differ, %0d ACIA errors, lag max %0d: %0s", n, got, bad, errs, lagm, (n > 50 && (n - got) >= 0 && (n - got) <= 1 && bad == 0 && errs == 0) ? "PASS" : "FAIL");
        $finish;
    end
endmodule
