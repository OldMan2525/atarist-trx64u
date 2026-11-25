// S9 bench for the control path of rtl/st_core.v: the register block, the HOLD / IKBD ROM copy / machine release sequence, the c_ port
// hand-over between st_mem and ikbd_rom_ld, the BUFGCE clocks (average machine clock) and the Freeze path. The machine itself is a
// port-only stub of atarist_m65 (tools/gen_stub.py: the real port list, outputs tied 0), the DDR2 is a model with random latency.
// The machine's behaviour is S2-S8's business; this is the wiring.
`timescale 1ns / 1ps
module tb_core;
    // clocks (the real periods: base 1000/29 MHz = 29 ns, ui 75 MHz, cpu 100 MHz, sys 31.53 MHz, mclk 12.288 MHz)
    reg base_raw = 1'b0, ui_clk = 1'b0, cpu_clk = 1'b0, sys_clk = 1'b0, mclk = 1'b0;
    always #14.5 base_raw = ~base_raw;
    always #6.667 ui_clk = ~ui_clk;
    always #5 cpu_clk = ~cpu_clk;
    always #15.86 sys_clk = ~sys_clk;
    always #40.69 mclk = ~mclk;
    reg cpu_rst = 1'b1, ui_rst = 1'b1, sys_rst = 1'b1;
    reg reset_req = 1'b0, pause_req = 1'b0;
    // register window
    reg cw_we = 1'b0, cw_re = 1'b0; reg [16:0] cw_addr = 17'd0; reg [7:0] cw_wdata = 8'd0;
    wire [7:0] cw_rdata; wire cw_ack, cw_irq, px_we, px_re;
    // DDR2 c_ port model
    wire [26:0] c_addr; wire [2:0] c_cmd; wire c_en; reg c_rdy = 1'b0; wire [127:0] c_wdf_data; wire [15:0] c_wdf_mask; wire c_wdf_wren;
    reg c_wdf_rdy = 1'b1; reg [127:0] c_rd_data = 128'd0; reg c_rd_valid = 1'b0;
    wire [26:0] e_addr; wire [2:0] e_cmd; wire e_en; wire [127:0] e_wdf_data; wire [15:0] e_wdf_mask; wire e_wdf_wren;
    reg e_rd_valid = 1'b0; integer e_cnt = -1; integer e_reads = 0;
    wire paused, running, drv_led; wire [3:0] pix_color; wire [9:0] pix_x; wire [8:0] pix_y;
    wire signed [23:0] audio_l, audio_r;
    st_core dut (
        .sys_clk(sys_clk), .sys_rst(sys_rst), .cpu_clk(cpu_clk), .cpu_rst(cpu_rst), .mclk(mclk), .ui_clk(ui_clk), .ui_rst(ui_rst),
        .base_raw(base_raw), .reset_req(reset_req), .pause_req(pause_req), .paused(paused), .running(running),
        .keys(64'd0), .joy1(5'd0), .joy2(5'd0), .restore(1'b0),
        .c_addr(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_rdy), .c_wdf_data(c_wdf_data), .c_wdf_mask(c_wdf_mask),
        .c_wdf_wren(c_wdf_wren), .c_wdf_rdy(c_wdf_rdy), .c_rd_data(c_rd_data), .c_rd_valid(c_rd_valid),
        .e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en), .e_rdy(1'b1), .e_wdf_data(e_wdf_data), .e_wdf_mask(e_wdf_mask),
        .e_wdf_wren(e_wdf_wren), .e_rd_valid(e_rd_valid),
        .pix_color(pix_color), .pix_x(pix_x), .pix_y(pix_y), .audio_sample_en(1'b0), .audio_l(audio_l), .audio_r(audio_r),
        .cw_we(cw_we), .cw_re(cw_re), .cw_addr(cw_addr), .cw_wdata(cw_wdata), .cw_rdata(cw_rdata), .cw_ack(cw_ack), .cw_irq(cw_irq),
        .px_we(px_we), .px_re(px_re), .px_rdata(8'd0), .px_ev_vsync(1'b0), .px_ev_flip(1'b0),
        .build(32'h12345678), .ddr_cal(64'd0), .drv_led(drv_led));

    // the IKBD ROM image in the window: line i, byte j = (i*16+j) * 7 + 3 (never all 0x00 / 0xFF)
    function [7:0] rom_byte(input integer k);
        rom_byte = (k * 7 + 3) & 255;
    endfunction
    reg rom_present = 1'b0;
    integer exp_sum, k;
    reg [127:0] line_data;
    integer jj;
    // c_ model: a read command is taken when c_en & c_rdy, the data comes 3..10 clocks later
    reg [31:0] seed = 32'h51ed270b;
    integer rd_cnt = 0; reg rd_pend = 1'b0; reg [26:0] rd_a = 27'd0;
    integer c_cmds = 0, st_mem_cmds = 0, bad_addr = 0;
    always @(posedge ui_clk) begin
        seed <= {seed[30:0], seed[31] ^ seed[21] ^ seed[1] ^ seed[0]};
        c_rdy <= seed[3] | seed[5];
        c_rd_valid <= 1'b0; e_rd_valid <= 1'b0;
        // the e_ port: reads are answered with zeros 4 clocks later (the floppy server reads the boot sector for its BPB: not valid -> default size)
        if (e_en && e_cmd == 3'b001) begin e_reads = e_reads + 1; if (e_cnt < 0) e_cnt = 4; end
        if (e_cnt == 0) begin c_rd_data <= 128'd0; e_rd_valid <= 1'b1; e_cnt = -1; end else if (e_cnt > 0) e_cnt = e_cnt - 1;
        if (c_en && c_rdy && c_cmd == 3'b001) begin
            c_cmds = c_cmds + 1; rd_pend <= 1'b1; rd_cnt <= 3 + seed[10:8]; rd_a <= c_addr;
            if (c_addr < 27'h0A30000 || c_addr >= 27'h0A30000 + 27'd2048) bad_addr = bad_addr + 1;
        end
        if (rd_pend) begin
            if (rd_cnt == 0) begin
                for (jj = 0; jj < 16; jj = jj + 1) line_data[8*jj +: 8] = rom_present ? rom_byte((rd_a - 27'h0A30000) * 2 + jj) : 8'h00;
                c_rd_data <= line_data; c_rd_valid <= 1'b1; rd_pend <= 1'b0;
            end else rd_cnt <= rd_cnt - 1;
        end
    end

    // register access
    reg [7:0] rv;
    task wr(input [11:0] a, input [7:0] d);
        begin @(posedge cpu_clk); cw_addr <= {5'd0, a}; cw_wdata <= d; cw_we <= 1'b1; @(posedge cpu_clk); cw_we <= 1'b0; repeat (4) @(posedge cpu_clk); end
    endtask
    task rd(input [11:0] a);
        begin
            repeat (4) @(posedge cpu_clk);   // the acknowledge of the previous access is over
            @(posedge cpu_clk); cw_addr <= {5'd0, a}; cw_re <= 1'b1; @(posedge cpu_clk); cw_re <= 1'b0;
            while (!cw_ack) @(posedge cpu_clk);
            @(posedge cpu_clk); rv = cw_rdata;
        end
    endtask
    integer errors = 0;
    task chk(input cond, input [255:0] what);
        begin if (!cond) begin errors = errors + 1; $display("FAIL: %0s at %0t", what, $time); end end
    endtask

    // the machine clock: count its edges and the real time of a window
    integer ed = 0; time t0, t1;
    always @(posedge dut.clk32) ed = ed + 1;
    // the ikbd write port and the machine release must not overlap: init has to stay high until the copy is done
    integer ld_writes = 0, ld_wr_while_run = 0, init_fell_early = 0;
    always @(posedge ui_clk) if (dut.ik_ld_we) begin ld_writes = ld_writes + 1; if (dut.running) ld_wr_while_run = ld_wr_while_run + 1; end
    reg running_d = 1'b0;
    always @(posedge dut.clk) begin
        running_d <= dut.running;
        if (dut.running && !running_d && (dut.ld_busy || !dut.ld_done)) init_fell_early = init_fell_early + 1;
    end
    // c_ port: while the copier owns it st_mem must not drive a command (the mux is by ldsel)
    integer mux_viol = 0;
    always @(posedge ui_clk) if (dut.ldsel && dut.m_c_en) mux_viol = mux_viol + 1;

    initial begin
        repeat (20) @(posedge cpu_clk); cpu_rst <= 1'b0; sys_rst <= 1'b0;
        repeat (20) @(posedge ui_clk); ui_rst <= 1'b0;
        // 1. registers
        rd(12'h000); chk(rv == "A", "ID0"); rd(12'h001); chk(rv == "T", "ID1"); rd(12'h002); chk(rv == "S", "ID2"); rd(12'h003); chk(rv == "T", "ID3");
        rd(12'h004); chk(rv == 8'hC0, "CAPS"); rd(12'h008); chk(rv == 8'h78, "BUILD0"); rd(12'h00C); chk(rv == 8'h1F, "FEATURES");
        rd(12'h0A0); chk(rv == 8'h01, "CTRL after power-up = HOLD"); rd(12'h0A2); chk(rv == 8'hA0, "MACH_CFG default (narrow border + crop = Hidden)");
        wr(12'h0A1, 8'h03); rd(12'h0A1); chk(rv == 8'h03, "MEM_CFG write/read");
        wr(12'h0A2, 8'h2B); rd(12'h0A2); chk(rv == 8'h2B, "MACH_CFG write/read");
        wr(12'h0D0, 8'h00); wr(12'h0D1, 8'h00); wr(12'h0D2, 8'h50); wr(12'h0D3, 8'h01);
        rd(12'h0D0); chk(rv == 8'h00, "FB_BASE0"); rd(12'h0D3); chk(rv == 8'h01, "FB_BASE3 (default 0x01500000 kept)"); rd(12'h0D2); chk(rv == 8'h50, "FB_BASE2");
        rd(12'h0C0); chk(rv == 8'd52, "X0_COL default"); rd(12'h0C2); chk(rv == 8'd19, "Y0_COL default");
        wr(12'h100, 8'h01); rd(12'h100); chk(rv == 8'h01, "FLOPPY0 present");
        // 2. the power-up copy found no ROM in the window: blank, IKBD held, the machine held (HOLD = 1)
        repeat (12000) @(posedge ui_clk);
        rd(12'h0A8); $display("STATUS before the ROM is in: %02x", rv);
        chk(rv[0] == 1'b1 && rv[1] == 1'b0, "hold at power-up"); chk(rv[4] == 1'b1, "err_blank flag"); chk(rv[6] == 1'b1, "IKBD held");
        chk(!dut.running, "machine in init at power-up");
        // 3. the machine clock keeps running during init: average rate over 200 us
        t0 = $time; ed = 0; #200000; t1 = $time;
        $display("machine clock during init: %0d edges in %0d ns = %0f MHz", ed, t1 - t0, ed * 1000.0 / (t1 - t0));
        chk(ed * 1000.0 / (t1 - t0) > 32.0 && ed * 1000.0 / (t1 - t0) < 32.2, "machine clock 32.08 MHz");
        // 4. the app puts the ROM in, then releases HOLD
        rom_present = 1'b1; exp_sum = 0; ld_writes = 0; c_cmds = 0;
        for (k = 0; k < 4096; k = k + 1) exp_sum = exp_sum + rom_byte(k);
        wr(12'h0A0, 8'h00);
        repeat (6) @(posedge ui_clk);
        chk(!dut.running, "machine still held right after HOLD = 0 (the copy has not finished)");
        repeat (12000) @(posedge ui_clk);
        rd(12'h0A8); $display("STATUS after the copy: %02x", rv);
        chk(rv[3] == 1'b1 && rv[4] == 1'b0 && rv[5] == 1'b0 && rv[6] == 1'b0, "IKBD ROM loaded, no error, IKBD released");
        chk(rv[1] == 1'b1 && rv[0] == 1'b0, "machine running");
        rd(12'h0B4); k = rv; rd(12'h0B5); k = k + 256 * rv;
        $display("IKBD sum %0d (expected %0d mod 65536), ld writes %0d", k, exp_sum % 65536, ld_writes);
        chk(k == exp_sum % 65536, "IKBD ROM sum");
        chk(ld_writes == 4096, "4096 ROM writes");
        chk(ld_wr_while_run == 0, "no ROM write while the machine runs");
        chk(init_fell_early == 0, "machine released only after the copy");
        chk(mux_viol == 0, "c_ mux: st_mem silent while the copier owns the port");
        chk(bad_addr == 0, "all copier reads inside the IKBD area");
        chk(c_cmds == 256, "256 copier read commands");
        // 5. Freeze
        pause_req <= 1'b1; repeat (200) @(posedge sys_clk);
        chk(paused == 1'b1, "paused answers"); rd(12'h0A8); chk(rv[2] == 1'b1, "STATUS paused");
        ed = 0; #20000; chk(ed == 0, "no machine edges while frozen");
        pause_req <= 1'b0; repeat (200) @(posedge sys_clk); chk(paused == 1'b0, "paused falls"); ed = 0; #20000; chk(ed > 500, "machine runs again");
        // 6. cold reset: HOLD = 1 then 0 starts the copy again and the machine comes back
        wr(12'h0A0, 8'h01); repeat (50) @(posedge ui_clk); chk(!dut.running, "HOLD = 1 stops the machine");
        ld_writes = 0; wr(12'h0A0, 8'h00); repeat (12000) @(posedge ui_clk);
        chk(dut.running, "machine back after the cold reset"); chk(ld_writes == 4096, "second copy: 4096 ROM writes");
        // 7. reload with a ROM that is missing again: the machine still starts, the IKBD stays held, STATUS says blank
        rom_present = 1'b0; wr(12'h0A0, 8'h01); repeat (50) @(posedge ui_clk); wr(12'h0A0, 8'h00); repeat (12000) @(posedge ui_clk);
        rd(12'h0A8); chk(rv[4] == 1'b1 && rv[6] == 1'b1 && rv[1] == 1'b1, "blank ROM: IKBD held, machine runs, flag set");
        $display("S9 core bench: errors %0d, mux %0d", errors, mux_viol);
        if (errors == 0) $display("S9 core bench: PASS"); else $display("S9 core bench: FAIL");
        $finish;
    end
    initial begin #60000000; $display("S9 core bench: FAIL (timeout)"); $finish; end
endmodule
