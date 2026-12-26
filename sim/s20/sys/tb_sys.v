// S20: the WHOLE core (st_core with MegaST's real atarist_m65: fx68k, GSTMCU, blitter, ACIAs, HD6301) on a DDR2 model that is busy at random, running
// vik.s from the TOS area: the Viking card's RAM is cleared, scribbled over and blitted, bytes go out of the MIDI port. PASS: STATUS b7 is up; the frame
// buffer holds, pixel for pixel, what the card's RAM in the DDR2 holds; the machine's edges were never granted without data; all 64 MIDI bytes
// arrive in the register window. +nostall (control, plusarg) is not needed: tb_vfb_busy has it.
`timescale 1ns / 1ps
module tb_sys;
    reg clk = 0, ui = 0, cpu = 0, sys = 0, mclk = 0;
    always #14.5 clk = ~clk; always #6.667 ui = ~ui; always #5 cpu = ~cpu; always #15.86 sys = ~sys; always #40.69 mclk = ~mclk;
    reg rst = 1, frz = 0;
    wire [26:0] ca, ea; wire [2:0] cc, ec; wire cen, een; reg grc = 0, gre = 0; wire [127:0] cd, ed; wire [15:0] cm, em; wire cww, eww;
    reg [127:0] rd = 0; reg crv = 0, erv = 0;
    reg we = 0, re = 0; reg [16:0] a = 0; reg [7:0] d = 0; wire [7:0] q; wire ack;
    st_core dut (.sys_clk(sys), .sys_rst(rst), .cpu_clk(cpu), .cpu_rst(rst), .mclk(mclk), .ui_clk(ui), .ui_rst(rst), .base_raw(clk), .reset_req(1'b0), .pause_req(frz), .paused(), .running(),
        .keys(64'd0), .joy1(5'd0), .joy2(5'd0), .restore(1'b0),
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
            else begin pd[wp] = m[cx]; pt[wp] = 0; pl[wp] = t + 14; wp = wp + 1; end
        end else if (een && !gre && cb == 0 && eb == 0 && !(cen && !grc)) begin gre <= 1;
            if (ec == 0) begin for (i = 0; i < 16; i = i + 1) if (!em[i]) m[ex][8*i +: 8] = ed[8*i +: 8]; end
            else begin pd[wp] = m[ex]; pt[wp] = 1; pl[wp] = t + 14; wp = wp + 1; end
        end
        if (rp != wp && t >= pl[rp]) begin rd <= pd[rp]; if (pt[rp]) erv <= 1; else crv <= 1; rp = rp + 1; end
    end
    task w(input [11:0] x, input [7:0] v); begin @(posedge cpu); #1 we = 1; a = x; d = v; @(posedge cpu); #1 we = 0; repeat (4) @(posedge cpu); end endtask
    task g(input [11:0] x, output [7:0] v); begin @(posedge cpu); #1 re = 1; a = x; @(posedge cpu); #1 re = 0; while (!ack) @(posedge cpu); #1 v = q; repeat (3) @(posedge cpu); end endtask
    reg [7:0] rom [0:196607]; reg [7:0] ik [0:4095]; integer k, j, f, bad = 0, nm = 0, mbad = 0, black = 0, step = 0; reg [7:0] s; reg [15:0] vw; reg [127:0] h, l; reg done = 0;
    wire [15:0] mark = {m[20'h00060][7:0], m[20'h00060][15:8]};            // $600
    initial begin
        for (k = 0; k < 1048576; k = k + 1) m[k] = {4{32'hCAFE0000 ^ k}};             // what a DDR2 holds after another program
        for (k = 0; k < 196608; k = k + 1) rom[k] = 8'hFF;
        $readmemh("vik.hex", rom); $readmemh("ikbd.hex", ik);
        for (k = 0; k < 196608; k = k + 1) m[20'h40000 + (k >> 4)][8*(k & 15) +: 8] = rom[k];
        for (k = 0; k < 4096; k = k + 1) m[20'h46000 + (k >> 4)][8*(k & 15) +: 8] = ik[k];
        for (k = 20'h90000; k < 20'h94000; k = k + 1) m[k] = 128'd0;                  // as the release hook: the card's RAM white, the frame buffer white
        for (k = 20'hA0000; k < 20'hC8000; k = k + 1) m[k] = {128{1'b1}};
        #2000 rst = 0; #20000;
        w(12'h0A1, 8'h00); w(12'h0A2, 8'h2C); w(12'h0A3, 8'h09); w(12'h0A0, 8'h00);
        while (!done) begin
            #200000; step = step + 1; if (step > 4000) begin $display("timeout"); done = 1; bad = 1; end
            if (step % 97 == 0) begin frz = 1; #300000 frz = 0; end                   // a Freeze (the menu) now and then
            g(12'h1D8, s); while (s[0]) begin g(12'h1D9, s); if (s !== (8'h90 ^ nm[7:0])) mbad = mbad + 1; nm = nm + 1; w(12'h1DA, 8'h00); #100; g(12'h1D8, s); end
            if (mark == 16'h600D && nm >= 64) done = 1;
        end
        #300000; g(12'h0A8, s);
        for (k = 0; k < 81920; k = k + 1) begin
            vw = {m[20'h90000 + (k >> 3)][16*(k & 7) +: 8], m[20'h90000 + (k >> 3)][16*(k & 7) + 8 +: 8]};
            for (j = 0; j < 8; j = j + 1) begin h[16*j +: 16] = vw[15-j] ? 16'h0000 : 16'hFFFF; l[16*j +: 16] = vw[7-j] ? 16'h0000 : 16'hFFFF; black = black + vw[15-j] + vw[7-j]; end
            if (m[20'hA0000 + 2*k] !== h || m[20'hA0000 + 2*k + 1] !== l) begin bad = bad + 1; if (bad < 6) $display("  word %0d: ram %h, pixels differ", k, vw); end
        end
        $display("S20 whole core: STATUS %h, %0d Viking writes, %0d black pixels, words that differ %0d, drops %0d, st_viol %0d, lag max %0d, lost ticks %0d; MIDI OUT %0d bytes, %0d wrong",
                 s, dut.vk_writes, black, bad, dut.vk_drops, dut.st_viol, dut.st_lag_max, dut.st_lost, nm, mbad);
        $display("S20 whole core: %0s", (s[7] && bad == 0 && dut.vk_drops == 0 && dut.st_viol == 0 && dut.vk_writes > 90000 && black > 200000 && nm == 64 && mbad == 0) ? "PASS" : "FAIL");
        $finish;
    end
endmodule
