// S9: the Atari ST core behind the host's layer-2 socket (what rtl/layer2_atarist.v wraps). Written for this project.
// The machine is MegaST's atarist_m65 (BRAM_MEM = 2, IKBD_EXT_LOAD = 1, patched: cores/atarist/rtl/megast-trx.patch); everything
// around it is S3-S8's modules. See PLAN.md S2-S8 for the design of each; this file only wires them.
//
// Clocks (PLAN S2, S5):
//   base  clk   = MMCM output (mmcm_ddr CLKOUT3, 34.483 MHz) through a BUFG: st_ce, st_mem (cache side), st_fdd, st_audio (write side),
//                 st_mouse, st_ikbd_ce, the configuration copy and the counters. Never gated.
//   clk32       = BUFGCE(base, CE = st_ce.ce): the machine (atarist_m65 clk_32, clk_96 tied to it: only the Viking card and the SDRAM
//                 controller use it, both are off) and the pixel side of st_pixw. 32.0833 MHz on average, stops while st_mem waits.
//   clk2        = BUFG(st_ikbd_ce.clk2): the IKBD's 2.005 MHz, a toggle flop (S21: 8 machine edges a half period = at least 8 base clocks). Not a
//                 BUFGCE pulse: HD63701 runs its core on the falling edge and its ports on the rising edge, so a pulse one base clock wide left
//                 those paths 14.5 ns (route WNS -2.6 ns, PLAN S9). st_timing.xdc makes it a generated clock (divide by 16 = the shortest
//                 phases); every edge is still a base edge, so the crossings to the base clock and the machine clock are timed, no CDC.
//   ui_clk      = the DDR2 ports c_* (st_mem, ikbd_rom_ld) and e_* (st_pixw, st_fdd through st_eport).
//   cpu_clk     = the register block (st_regs). mclk = audio out. sys_clk = host keys / joysticks / reset / pause, the dummy scaler raster.
// All of these meet only in synchronisers, quasi static values and the async FIFOs inside the modules; the base clock is one clock group
// in mono/st_timing.xdc (set_clock_groups -asynchronous against every other clock).
//
// Start order (CTRL b0 HOLD = 1 after power-up): the application puts TOS, IKBD ROM and the disks into the DDR2 window, then writes
// HOLD = 0. The falling edge starts ikbd_rom_ld (it copies the 4 KB ROM into the IKBD's BRAM); the machine stays in init until the copy
// is done (a failed copy does not hold the machine: IKBD stays in reset and STATUS says why).
`timescale 1ns / 1ps
module st_core #(
    parameter [31:0] ST_FTW   = 32'd3996109113,   // st_ce:  2^32 * 32.083333 / 34.483 (base = 1000 / 29 MHz)
    parameter integer OVERLAY = 0,               // frame writer debug overlay (S16: off for release)
    parameter integer BRINGUP_GREY = 0            // S11-BRINGUP: palette 0 dark grey in st_pixw (S16: off for release)
) (
    input  wire         sys_clk,
    input  wire         sys_rst,
    input  wire         cpu_clk,
    input  wire         cpu_rst,
    input  wire         mclk,
    input  wire         ui_clk,
    input  wire         ui_rst,
    input  wire         base_raw,                 // the MMCM output, unbuffered (top.v)
    input  wire         reset_req,                // the application's machine reset (sys_clk)
    input  wire         pause_req,                // Freeze (sys_clk)
    output wire         paused,                   // sys_clk
    output wire         running,
    // host inputs (sys_clk, quasi static)
    input  wire [63:0]  keys,
    input  wire [4:0]   joy1,
    input  wire [4:0]   joy2,
    input  wire         restore,
    // the DDR2 ports (ui_clk): c_* real time, e_* general
    output wire [26:0]  c_addr,
    output wire [2:0]   c_cmd,
    output wire         c_en,
    input  wire         c_rdy,
    output wire [127:0] c_wdf_data,
    output wire [15:0]  c_wdf_mask,
    output wire         c_wdf_wren,
    input  wire         c_wdf_rdy,
    input  wire [127:0] c_rd_data,
    input  wire         c_rd_valid,
    output wire [26:0]  e_addr,
    output wire [2:0]   e_cmd,
    output wire         e_en,
    input  wire         e_rdy,
    output wire [127:0] e_wdf_data,
    output wire [15:0]  e_wdf_mask,
    output wire         e_wdf_wren,
    input  wire         e_rd_valid,
    // the dummy raster the host's scaler locks to
    output reg  [3:0]   pix_color = 4'd0,
    output wire [9:0]   pix_x,
    output wire [8:0]   pix_y,
    // audio
    input  wire         audio_sample_en,          // mclk, once per host audio frame (48 kHz)
    output wire signed [23:0] audio_l,
    output wire signed [23:0] audio_r,
    // register window (cpu_clk)
    input  wire         cw_we,
    input  wire         cw_re,
    input  wire [16:0]  cw_addr,
    input  wire [7:0]   cw_wdata,
    output wire [7:0]   cw_rdata,
    output wire         cw_ack,
    output wire         cw_irq,
    output wire         px_we,
    output wire         px_re,
    input  wire [7:0]   px_rdata,
    input  wire         px_ev_vsync,
    input  wire         px_ev_flip,
    input  wire [31:0]  build,
    input  wire [63:0]  ddr_cal,
    output wire         drv_led                   // a floppy motor runs (sys_clk): the register's floppy activity, S11 may use it
);
    // ------------------------------------------------------------------------------------------------ clocks
    wire clk, clk32, clk2;
    wire ce, ik_ce, mem_hold;
    BUFG   bg_base (.I(base_raw), .O(clk));
    BUFGCE bg_st   (.I(base_raw), .CE(ce),    .O(clk32));
    wire   ik_clk2;                                   // st_ikbd_ce's toggle flop (u_ikce/clk2_reg: st_timing.xdc names it)
    BUFG   bg_ik   (.I(ik_clk2), .O(clk2));

    // ------------------------------------------------------------------------------------------------ resets, hold, pause (base clock)
    (* ASYNC_REG = "TRUE" *) reg [2:0] rb_s = 3'b111;
    always @(posedge clk) rb_s <= {rb_s[1:0], cpu_rst};
    wire rst_b = rb_s[2];

    (* ASYNC_REG = "TRUE" *) reg [1:0] rq_s = 2'b00, pz_s = 2'b00;
    always @(posedge clk) begin rq_s <= {rq_s[0], reset_req}; pz_s <= {pz_s[0], pause_req}; end

    // registers (cpu_clk) and the machine configuration: copied into the base clock at the commit toggle
    wire [7:0] r_ctrl, r_mem, r_mach, r_misc, r_flp, r_key, r_mouse, r_joy;
    wire       r_cfgtgl;
    wire [1:0] r_mount, r_present, r_ro;
    wire [31:0] r_sz0, r_sz1;
    wire [7:0] r_mdx, r_mdy; wire [2:0] r_mbtn; wire r_mtgl;
    // S16: USB MIDI -> the ST's MIDI IN (st_midi on cpu_clk, the serial line synchronised into the ST clock)
    wire midi_we; wire [7:0] midi_d; wire [6:0] midi_free; wire midi_line;
    wire r_v60;
    wire [63:0] r_rtc; wire r_rtc_tgl;             // S19: the clock time (quasi static) and its load toggle (cpu_clk)
    (* ASYNC_REG = "TRUE" *) reg [1:0] rtc_tgl_s = 2'b00;
    always @(posedge clk) rtc_tgl_s <= {rtc_tgl_s[0], r_rtc_tgl};                                    // S18: VMODE b0 (cpu_clk), the idle raster's standard
    // S21: the machine's time for u_midi: mtk2 changes every 32 machine edges, three flops into cpu_clk, each change is one tick
    reg mtk = 1'b0; always @(posedge clk) if (ik_ce) mtk <= ~mtk;                                  // changes every 16 machine edges
    reg mtk2 = 1'b0; always @(posedge clk) if (ik_ce & mtk) mtk2 <= ~mtk2;                         // changes every 32
    (* ASYNC_REG = "TRUE" *) reg [2:0] mtk_s = 3'b000; always @(posedge cpu_clk) mtk_s <= {mtk_s[1:0], mtk2};
    st_midi #(.DIV(32)) u_midi (.clk(cpu_clk), .rst(cpu_rst), .tick(mtk_s[2] ^ mtk_s[1]), .we(midi_we), .d(midi_d), .free(midi_free), .txd(midi_line));
    (* ASYNC_REG = "TRUE" *) reg [1:0] midi_rx_s = 2'b11;
    always @(posedge clk) midi_rx_s <= {midi_rx_s[0], midi_line};
    // S20: the ST's MIDI OUT -> the application (USB MIDI): read in machine time (ce), a 2 KB FIFO into cpu_clk
    wire midi_out, mrx_empty, mrx_ovf, mrx_pop, mrx_oclr; wire [7:0] mrx_data;
    (* ASYNC_REG = "TRUE" *) reg [2:0] mrx_rst_s = 3'b111;       // the FIFO's reset in cpu_clk = the base clock's reset source
    always @(posedge cpu_clk) mrx_rst_s <= {mrx_rst_s[1:0], cpu_rst};
    st_midi_rx u_midi_rx (.clk(clk), .rst(rst_b), .ce(ce), .rxd(midi_out | init_r), .rclk(cpu_clk), .rrst(mrx_rst_s[2]), .pop(mrx_pop), .ovf_clr_tgl(mrx_oclr),
        .data(mrx_data), .empty(mrx_empty), .ovf(mrx_ovf));
    wire [9:0] r_x0c, r_x0m; wire [8:0] r_y0c, r_y0m;
    wire [31:0] r_fbb, r_fbs;
    wire [3:0] r_statsel;
    wire       r_dpop, r_dovfclr;

    (* ASYNC_REG = "TRUE" *) reg [2:0] cfg_s = 3'b000;
    reg [7:0] mem_b = 8'h00, mach_b = 8'h20, misc_b = 8'h00, flp_b = 8'h00;
    always @(posedge clk) begin
        cfg_s <= {cfg_s[1:0], r_cfgtgl};
        if (cfg_s[2] ^ cfg_s[1]) begin mem_b <= r_mem; mach_b <= r_mach; misc_b <= r_misc; flp_b <= r_flp; end
    end
    // keys, joysticks and the layout / joystick / mouse settings are quasi static: two flip-flops into the base clock
    // (no ASYNC_REG on the wide vectors: they would pack into slices; the base clock is its own clock group, nothing is timed across)
    reg [63:0] keys_s1 = 64'd0, keys_s2 = 64'd0;
    reg [4:0]  j1_s1 = 5'd0, j1_s2 = 5'd0, j2_s1 = 5'd0, j2_s2 = 5'd0;
    reg        rs_s1 = 1'b0, rs_s2 = 1'b0;
    reg [7:0]  kc_s1 = 8'd0, kc_s2 = 8'd0, mc_s1 = 8'd0, mc_s2 = 8'd0, jc_s1 = 8'd0, jc_s2 = 8'd0;
    always @(posedge clk) begin
        keys_s1 <= keys;  keys_s2 <= keys_s1;
        j1_s1 <= joy1;    j1_s2 <= j1_s1;
        j2_s1 <= joy2;    j2_s2 <= j2_s1;
        rs_s1 <= restore;  rs_s2 <= rs_s1;
        kc_s1 <= r_key;   kc_s2 <= kc_s1;
        mc_s1 <= r_mouse; mc_s2 <= mc_s1;
        jc_s1 <= r_joy;   jc_s2 <= jc_s1;
    end

    // ---- HOLD and the IKBD ROM copy (ui_clk)
    wire ld_busy, ld_hold, ld_done, ld_err_blank, ld_err_to, ui_idle;
    wire [15:0] ld_sum;
    (* ASYNC_REG = "TRUE" *) reg [2:0] hs_ui = 3'b111;          // CTRL b0 from cpu_clk, [2] one clock older
    reg [4:0] gs_ui = 5'd0;                                      // the go pulse stretched: covers the clocks until `busy` is up
    always @(posedge ui_clk) begin
        hs_ui <= {hs_ui[1:0], r_ctrl[0]};
        gs_ui <= {gs_ui[3:0], hs_ui[2] & ~hs_ui[1]};
    end
    wire go_ui = gs_ui[0];
    wire mh_ui = hs_ui[1] | hs_ui[2] | (|gs_ui) | ld_busy;       // the machine is held: HOLD, or the ROM is being copied
    (* ASYNC_REG = "TRUE" *) reg [1:0] mh_b = 2'b11;
    reg init_r = 1'b1, rst_in_r = 1'b0, pause_eff = 1'b0;
    always @(posedge clk) begin
        mh_b <= {mh_b[0], mh_ui};
        init_r <= rst_b | mh_b[1];
        rst_in_r <= rq_s[1];
        pause_eff <= pz_s[1] & ~init_r;
    end
    assign running = ~init_r;

    // ------------------------------------------------------------------------------------------------ the machine
    // memory port (clk32 domain, seen by st_mem as the values a flop on the machine clock sees)
    wire        viking_hdmi;                              // S14: atarist_m65: the card's picture is shown (256 accesses to its RAM after the driver loads)
    wire        mem_clk_8_en, mem_req, mem_we, mem_rom_oe;
    wire [15:0] mem_din, mem_dout, mem_rom_dout;
    wire [23:0] mem_addr, mem_rom_addr;
    wire [1:0]  mem_ds;
    // floppy (st_fdd <-> fdc1772 through atarist_m65)
    wire [1:0]  img_mounted, fd_sd_rd, fd_sd_wr, img_wp;
    wire [31:0] img_size, fd_sd_lba;
    wire        fd_sd_ack, fd_sd_buff_wr;
    wire [7:0]  fd_sd_buff_addr;
    wire [15:0] fd_sd_buff_dout, fd_sd_buff_din;
    // S17: the ACSI hard disks (st_hdd). atarist_m65 shares img_size and the sector buffer signals between fdc1772 and acsi_ctrl: muxed here
    wire [1:0]  hd_mounted, hd_rd, hd_wr, hd_ack, hd_mtgl, hd_pres;
    wire [31:0] hd_lba, hd_isize, hd_sz0, hd_sz1, hd_rlba;
    wire [15:0] hd_bdin, hd_bdout;
    wire [7:0]  hd_baddr;
    wire        hd_bwr, hd_ssel, hd_rtgl, hd_rwr, hd_runit, hd_dtgl, hd_busy;
    wire        hd_any = |hd_ack;
    wire [31:0] m_img_size  = hd_ssel ? hd_isize : img_size;
    wire [7:0]  m_buff_addr = hd_any ? hd_baddr : fd_sd_buff_addr;
    wire [15:0] m_buff_dout = hd_any ? hd_bdout : fd_sd_buff_dout;
    wire        m_buff_wr   = hd_any ? hd_bwr   : fd_sd_buff_wr;
    // IKBD ROM load port
    wire        ik_ld_we; wire [11:0] ik_ld_a; wire [7:0] ik_ld_d;
    // inputs
    wire [119:0] kbd_matrix;
    wire [5:0]  joy_mouse; wire [4:0] joy_stick; wire [20:0] ste_pad0, ste_pad1; wire [24:0] ps2_mouse;
    // video
    wire [7:0]  video_r, video_g, video_b;
    wire        video_hs, video_vs, video_hblank, video_vblank, video_ce, video_31khz;
    // audio from the machine (clk32, unsigned, bit 15 = 0)
    wire [15:0] m_audio_l, m_audio_r;
    wire        floppy_led;                   // high while a floppy drive is selected (a level in clk32)
    wire [15:0] sdram_dq_nc;

    wire [2:0]  cfg_mem3 = {1'b0, mem_b[1:0]};
    // S12 (Opus): the write-protect line per drive, as TOS sees it in the controller's status (MegaST's fdc1772: `fd_writeprot =
    // img_wp[fdn]`, status bit 6 on type-1 and write commands). TOS notices a disk change ONLY through this line (its VBL polls it);
    // MegaST's fdc1772 has no disk-change signal (upstream's later `wpc_busy`), so the running ST never saw a swap made in the menu.
    // Now, as a real drive: protected while the drive is empty, and for 200 ms of machine time after every mount or eject (st_fdd's
    // `img_mounted` pulse, or a change of the app's `present`); the menu's write protect is live (r_flp through two flops, no reset).
    // st_fdwp.v; bench sim/s12/tb_fdwp.v.
    wire [1:0]  cfg_fdc_wp;
    st_fdwp u_fdwp (.clk(clk), .ce(ce), .flp_wp(r_flp[1:0]), .present(r_present), .img_mounted(img_mounted), .img_wp(img_wp), .wp(cfg_fdc_wp));

    atarist_m65 #(.BRAM_MEM(2), .IKBD_EXT_LOAD(1)) machine (
        .clk_32(clk32), .clk_96(clk32), .clk_2(clk2),
        .ikbd_ld_clk(ui_clk), .ikbd_ld_we(ik_ld_we), .ikbd_ld_a(ik_ld_a), .ikbd_ld_d(ik_ld_d), .ikbd_hold(ld_hold),
        .init(init_r), .reset_in(rst_in_r),
        .cfg_mem(cfg_mem3), .cfg_ste(mach_b[0]), .cfg_mste(mach_b[1]), .cfg_blitter(mach_b[2]), .cfg_mono(mach_b[3]),
        .cfg_psg_stereo(mach_b[4]), .cfg_narrow_brd(mach_b[5]), .cfg_mde60(mach_b[6]), .cfg_fdc_wp(cfg_fdc_wp),
        .cfg_viking(misc_b[3]), .cfg_ste_pads(misc_b[2]), .cfg_cubase(1'b0), .cfg_crop(mach_b[7]),
        .cfg_real_floppy(1'b0), .cfg_fdc_retry(1'b0),
        .rtc({rtc_tgl_s[1], r_rtc}),                 // S19: the board's time from the app (st_regs 1B0-1B8)
        .dio_download(1'b0), .dio_addr(23'd0), .dio_data(16'd0), .dio_strobe(1'b0), .dio_strobe_ack(),
        .tos192k_in(misc_b[0]), .cart_loaded(misc_b[1]),
        .img_mounted(img_mounted), .img_readonly(1'b0), .img_size(m_img_size), .sd_lba(fd_sd_lba), .sd_rd(fd_sd_rd), .sd_wr(fd_sd_wr),
        .sd_ack(fd_sd_ack), .sd_buff_addr(m_buff_addr), .sd_buff_dout(m_buff_dout), .sd_buff_din(fd_sd_buff_din),
        .sd_buff_wr(m_buff_wr),
        .hd_img_mounted(hd_mounted), .hd_sd_lba(hd_lba), .hd_sd_rd(hd_rd), .hd_sd_wr(hd_wr), .hd_sd_ack(hd_ack), .hd_sd_buff_din(hd_bdin),
        .kbd_matrix(kbd_matrix), .joy_mouse(joy_mouse), .joy_stick(joy_stick), .ste_pad0(ste_pad0), .ste_pad1(ste_pad1),
        .ps2_mouse(ps2_mouse),
        .uart_rxd(1'b1), .uart_txd(), .uart_cts(1'b1), .uart_rts(), .uart_dtr(), .midi_rxd(midi_rx_s[1]), .midi_txd(midi_out),
        .par_din(8'hFF), .par_dout(), .par_dout_en(), .par_strobe(), .par_busy(1'b1),
        .video_r(video_r), .video_g(video_g), .video_b(video_b), .video_hs(video_hs), .video_vs(video_vs),
        .video_hblank(video_hblank), .video_vblank(video_vblank), .video_ce(video_ce), .video_31khz(video_31khz),
        .viking_hdmi(viking_hdmi), .viking_fb_we(), .viking_fb_addr(), .viking_fb_data(),   // S14: st_vfb mirrors the card's RAM writes instead
        .audio_l(m_audio_l), .audio_r(m_audio_r),
        .floppy_led(floppy_led), .hd_led(),
        .rfd_sel_a(), .rfd_motor(), .rfd_side(), .rfd_dir_in(), .rfd_step(), .rfd_wgate(), .rfd_wdata(),
        .rfd_rdata(1'b0), .rfd_index(1'b0), .rfd_track0(1'b0), .rfd_wprot(1'b0),
        .sdram_clk(), .sdram_cke(), .sdram_ras_n(), .sdram_cas_n(), .sdram_we_n(), .sdram_cs_n(), .sdram_ba(), .sdram_a(),
        .sdram_dqml(), .sdram_dqmh(), .sdram_dq(sdram_dq_nc),
        .sdram_ext_en(1'b0), .sdram_ext_cmd(4'b0111), .sdram_ext_a(13'd0), .sdram_ext_ba(2'b00), .sdram_ext_dqm(2'b00),
        .sdram_ext_dout(16'd0), .sdram_ext_doe(1'b0), .sdram_ext_din(), .sdram_ext_ready(),
        .dbg_kbd_bytes(), .dbg_fdc_idx(8'd0), .dbg_fdc_entry(), .dbg_fdc_count(),
        .mem_clk_8_en(mem_clk_8_en), .mem_din(mem_din), .mem_addr(mem_addr), .mem_ds(mem_ds), .mem_req(mem_req), .mem_we(mem_we),
        .mem_dout(mem_dout), .mem_rom_oe(mem_rom_oe), .mem_rom_addr(mem_rom_addr), .mem_rom_dout(mem_rom_dout));

    // ------------------------------------------------------------------------------------------------ clock enables, memory
    wire        vk_stall;                                 // S20: st_vfb's FIFO is nearly full: the machine waits, no Viking pixel is lost
    wire [31:0] st_edges, st_blocked, st_lost; wire [17:0] st_lag_max, st_lag;
    st_ce #(.FTW(ST_FTW)) u_ce (.clk(clk), .rst(rst_b), .hold(mem_hold), .freeze(pause_eff), .stall(vk_stall), .ce(ce),
        .st_edges(st_edges), .st_blocked(st_blocked), .st_lost(st_lost), .st_lag_max(st_lag_max), .lag(st_lag));
    st_ikbd_ce u_ikce (.clk(clk), .rst(rst_b), .m_edge(ce), .clk2(ik_clk2), .ce(ik_ce));   // S21: from the machine's edges, no free NCO any more

    // the DDR2 real-time port c_*: st_mem, and ikbd_rom_ld while it copies (st_mem is idle then, the machine is held)
    wire [26:0] m_c_addr; wire [2:0] m_c_cmd; wire m_c_en, m_c_wdf_wren; wire [127:0] m_c_wdf_data; wire [15:0] m_c_wdf_mask;
    wire [26:0] l_c_addr; wire [2:0] l_c_cmd; wire l_c_en;
    wire mem_quiet, mem_take;
    wire [31:0] st_cycles, st_reads, st_miss, st_writes, st_pf, st_rowr, st_stalled, st_hold_clk, st_viol, st_age_max;
    st_mem #(.ROM_WR(0)) u_mem (
        .clk(clk), .rst(rst_b), .flush(init_r), .m_edge(ce), .hold(mem_hold),
        .clk_8_en(mem_clk_8_en), .req(mem_req), .we(mem_we), .ds(mem_ds), .addr(mem_addr), .din(mem_din), .dout(mem_dout),
        .rom_oe(mem_rom_oe), .rom_addr(mem_rom_addr), .rom_dout(mem_rom_dout), .take_o(mem_take), .quiet(mem_quiet), .ui_idle(ui_idle),
        .ui_clk(ui_clk), .ui_rst(ui_rst), .c_addr(m_c_addr), .c_cmd(m_c_cmd), .c_en(m_c_en), .c_rdy(c_rdy),
        .c_wdf_data(m_c_wdf_data), .c_wdf_mask(m_c_wdf_mask), .c_wdf_wren(m_c_wdf_wren), .c_wdf_rdy(c_wdf_rdy),
        .c_rd_data(c_rd_data), .c_rd_valid(c_rd_valid),
        .st_cycles(st_cycles), .st_reads(st_reads), .st_miss(st_miss), .st_writes(st_writes), .st_pf(st_pf), .st_rowr(st_rowr),
        .st_stalled(st_stalled), .st_hold_clk(st_hold_clk), .st_viol(st_viol), .st_age_max(st_age_max));

    ikbd_rom_ld u_ikld (
        .ui_clk(ui_clk), .ui_rst(ui_rst), .go(go_ui), .st_idle(ui_idle), .busy(ld_busy), .hold(ld_hold), .done(ld_done),
        .err_blank(ld_err_blank), .err_to(ld_err_to), .sum(ld_sum),
        .c_addr(l_c_addr), .c_cmd(l_c_cmd), .c_en(l_c_en), .c_rdy(c_rdy), .c_rd_data(c_rd_data), .c_rd_valid(c_rd_valid),
        .ld_we(ik_ld_we), .ld_a(ik_ld_a), .ld_d(ik_ld_d));
    // the copier takes the port from the clock after it has seen st_mem idle with `busy` up, and gives it back when `busy` falls
    reg ldsel = 1'b0;
    always @(posedge ui_clk) begin
        if (ui_rst | ~ld_busy) ldsel <= 1'b0;
        else if (ui_idle) ldsel <= 1'b1;
    end
    assign c_addr     = ldsel ? l_c_addr : m_c_addr;
    assign c_cmd      = ldsel ? l_c_cmd  : m_c_cmd;
    assign c_en       = ldsel ? l_c_en   : m_c_en;
    assign c_wdf_data = m_c_wdf_data;
    assign c_wdf_mask = ldsel ? 16'hFFFF : m_c_wdf_mask;
    assign c_wdf_wren = ldsel ? 1'b0     : m_c_wdf_wren;

    // ------------------------------------------------------------------------------------------------ floppy
    wire        dlog_empty, dlog_ovf; wire [9:0] dlog_head;
    wire        b_valid, b_we, b_ready; wire [26:0] b_addr; wire [127:0] b_data, b_rdata;
    wire        fdd_busy, fdd_quiet;
    wire        fa_valid, fa_we, fa_ready, hb_valid, hb_we, hb_ready; wire [26:0] fa_addr, hb_addr; wire [127:0] fa_data, hb_data;
    // S17: st_fdd (A) and st_hdd (B) share st_eport's b_* port
    st_bmux u_bmux (.clk(ui_clk), .rst(ui_rst),
        .a_valid(fa_valid), .a_we(fa_we), .a_addr(fa_addr), .a_data(fa_data), .a_ready(fa_ready),
        .b_valid(hb_valid), .b_we(hb_we), .b_addr(hb_addr), .b_data(hb_data), .b_ready(hb_ready),
        .o_valid(b_valid), .o_we(b_we), .o_addr(b_addr), .o_data(b_data), .o_ready(b_ready));
    st_hdd u_hdd (
        .clk(clk), .rst(rst_b), .m_edge(ce), .flush(init_r),
        .img_mounted(hd_mounted), .img_size(hd_isize), .size_sel(hd_ssel), .sd_rd(hd_rd), .sd_wr(hd_wr), .sd_lba(hd_lba),
        .sd_ack(hd_ack), .sd_buff_addr(hd_baddr), .sd_buff_dout(hd_bdout), .sd_buff_wr(hd_bwr), .sd_buff_din(hd_bdin),
        .mount_tgl(hd_mtgl), .present(hd_pres), .size0(hd_sz0), .size1(hd_sz1),
        .req_tgl(hd_rtgl), .req_wr(hd_rwr), .req_unit(hd_runit), .req_lba(hd_rlba), .done_tgl(hd_dtgl),
        .ui_clk(ui_clk), .ui_rst(ui_rst), .b_valid(hb_valid), .b_we(hb_we), .b_addr(hb_addr), .b_data(hb_data), .b_ready(hb_ready),
        .b_rdata(b_rdata), .busy(hd_busy));
    wire [15:0] fdd_rd, fdd_wr, fdd_drop; wire [3:0] fdd_geo; wire [31:0] fdd_size;
    st_fdd u_fdd (
        .clk(clk), .rst(rst_b), .m_edge(ce), .flush(init_r),
        .img_mounted(img_mounted), .img_size(img_size), .img_wp(img_wp), .sd_rd(fd_sd_rd), .sd_wr(fd_sd_wr), .sd_lba(fd_sd_lba),
        .sd_ack(fd_sd_ack), .sd_buff_addr(fd_sd_buff_addr), .sd_buff_dout(fd_sd_buff_dout), .sd_buff_wr(fd_sd_buff_wr),
        .sd_buff_din(fd_sd_buff_din),
        .mount_tgl(r_mount), .present(r_present), .ro(r_ro), .size_ovr0(r_sz0), .size_ovr1(r_sz1),
        .rclk(cpu_clk), .dlog_rd(r_dpop), .dlog_empty(dlog_empty), .dlog_head(dlog_head), .dlog_ovf(dlog_ovf),
        .dlog_ovf_clr_tgl(r_dovfclr),
        .ui_clk(ui_clk), .ui_rst(ui_rst), .b_valid(fa_valid), .b_we(fa_we), .b_addr(fa_addr), .b_data(fa_data), .b_ready(fa_ready),
        .b_rdata(b_rdata),
        .busy(fdd_busy), .quiet(fdd_quiet), .st_rd(fdd_rd), .st_wr(fdd_wr), .st_drop(fdd_drop), .st_geo(fdd_geo), .st_size(fdd_size));
    // floppy activity for the case LED: st_fdd serving sectors (clk, two flops into sys_clk). S12 (Opus): not `floppy_led` (a drive
    // selected): TOS selects the drives in every VBL to read write protect, and the host stretches each blip to 50 ms (case_leds.v),
    // so the LED flashed all the time with no disk activity.
    (* ASYNC_REG = "TRUE" *) reg [1:0] dl_s = 2'b00;
    always @(posedge sys_clk) dl_s <= {dl_s[0], fdd_busy | hd_busy};   // S17: and the hard disks
    assign drv_led = dl_s[1];

    // ------------------------------------------------------------------------------------------------ picture: frame writer and the e_ port
    // the pixel side runs on clk32: reset, mono flag and the window offsets are copied into it (quasi static)
    reg        pw_rst = 1'b1;
    reg        pw_mono = 1'b0;
    always @(posedge clk32) begin pw_rst <= init_r; pw_mono <= video_31khz; end
    reg [9:0] x0c_s1 = 10'd0, x0c_s2 = 10'd0, x0m_s1 = 10'd0, x0m_s2 = 10'd0;
    reg [8:0] y0c_s1 = 9'd0, y0c_s2 = 9'd0, y0m_s1 = 9'd0, y0m_s2 = 9'd0;
    always @(posedge clk32) begin
        x0c_s1 <= r_x0c; x0c_s2 <= x0c_s1; x0m_s1 <= r_x0m; x0m_s2 <= x0m_s1;
        y0c_s1 <= r_y0c; y0c_s2 <= y0c_s1; y0m_s1 <= r_y0m; y0m_s2 <= y0m_s1;
    end
    wire [9:0] pw_x0 = pw_mono ? x0m_s2 : x0c_s2;
    wire [8:0] pw_y0 = pw_mono ? y0m_s2 : y0c_s2;

    wire        pw_frame_tgl, pw_quiet; wire [7:0] pw_latest, pw_seq; wire [15:0] pw_over, pw_short;
    wire [26:0] a_addr; wire [2:0] a_cmd; wire a_en, a_rdy; wire [127:0] a_data;      // st_pixw
    wire [26:0] m_addr; wire [2:0] m_cmd; wire m_en, m_rdy; wire [127:0] m_data;      // S14: st_vfb's merge of st_pixw and the card -> st_eport port A
    // the overlay words (bring-up): last RAM word address, last TOS fetch address, stalled accesses, IKBD load flags + frame sequence
    reg [15:0] ov_w0 = 16'd0, ov_w1 = 16'd0;
    always @(posedge clk32) begin
        if (mem_req) ov_w0 <= mem_addr[15:0];
        if (mem_rom_oe) ov_w1 <= mem_rom_addr[15:0];
    end
    // registered here (PLAN S9): st_pixw takes `ovl` straight into its glyph logic at a frame start, so an unregistered input became a
    // 9-level path into the line buffer, and the loader flags come from ui_clk (two flops into clk32; the rest is the ST clock already)
    (* ASYNC_REG = "TRUE" *) reg [2:0] ldf_s1 = 3'd0, ldf_s2 = 3'd0;     // {done, err_to, err_blank}
    reg [63:0] ovl = 64'd0;
    always @(posedge clk32) begin
        ldf_s1 <= {ld_done, ld_err_to, ld_err_blank}; ldf_s2 <= ldf_s1;
        // S12: four pages, one per 64 frames (pw_seq[7:6], about 1.3 s each at 50 Hz), the first digit is the page letter. The register page of
        // the app cannot read STAT_VAL, so the stall counters come out on the screen. Every ratio lives inside ONE page (same instant):
        //   A: {A, last RAM word address[11:0], last TOS fetch word address, stalled accesses[15:0], seq, flags}   (as S11, w0 minus its top digit)
        //   B: {B, machine edges granted[31:4] (st_edges / 16), stall clocks (st_hold_clk, base clocks with hold) [31:0]}   stall % = w2w3 / (16 * w0w1 without B)
        //   C: {C, accesses taken[31:4] (st_cycles / 16), stalled accesses (st_stalled) [31:0]}                              stalled share of accesses
        //   D: {D, catch-up ticks lost[11:0], longest wait (st_age_max, base clocks)[15:0], FB_OVERRUNS, SHORT_LINES}
        // st_edges wraps after 134 s (2^32 / 32.08 MHz): read page B within about two minutes of the core start.
        case (pw_seq[7:6])
        2'd0:    ovl <= {4'hA, ov_w0[11:0], ov_w1, st_stalled[15:0], pw_seq, 1'b0, ldf_s2, init_r, 3'd0};
        2'd1:    ovl <= {4'hB, st_edges[31:4], st_hold_clk};
        2'd2:    ovl <= {4'hC, st_cycles[31:4], st_stalled};
        default: ovl <= {4'hD, st_lost[11:0], st_age_max[15:0], pw_over, pw_short};
        endcase
    end
    st_pixw #(.OVERLAY(OVERLAY), .BRINGUP_GREY(BRINGUP_GREY)) u_pixw (
        .clk(clk32), .rst(pw_rst), .ce(video_ce), .r(video_r[7:4]), .g(video_g[7:4]), .b(video_b[7:4]),
        .hblank(video_hblank), .vblank(video_vblank), .mono(pw_mono), .x0(pw_x0), .y0(pw_y0), .ovl(ovl),
        .quiet(pw_quiet), .frame_tgl(pw_frame_tgl), .latest(pw_latest), .seq(pw_seq), .overruns(pw_over), .short_lines(pw_short),
        .fb_base(r_fbb), .fb_stride(r_fbs),
        .ui_clk(ui_clk), .ui_rst(ui_rst), .e_addr(a_addr), .e_cmd(a_cmd), .e_en(a_en), .e_rdy(a_rdy), .e_wdf_data(a_data),
        .e_wdf_mask(), .e_wdf_wren());
    // S14: the Viking card's picture: every write st_mem takes to the card's RAM ($C00000, word 0x600000) -> RGB565 at window 0xA00000
    wire        vk_w = mem_take & mem_req & mem_we & (mem_addr[23:17] == 7'b0110000);
    wire [15:0] vk_drops; wire [31:0] vk_writes;
    st_vfb u_vfb (.clk(clk), .rst(rst_b), .w(vk_w), .ds(mem_ds), .off(mem_addr[16:0]), .din(mem_din), .drops(vk_drops), .writes(vk_writes), .stall(vk_stall),
        .ui_clk(ui_clk), .ui_rst(ui_rst), .p_addr(a_addr), .p_cmd(a_cmd), .p_en(a_en), .p_data(a_data), .p_rdy(a_rdy),
        .o_addr(m_addr), .o_cmd(m_cmd), .o_en(m_en), .o_data(m_data), .o_rdy(m_rdy));
    st_eport u_eport (
        .ui_clk(ui_clk), .ui_rst(ui_rst), .a_addr(m_addr), .a_cmd(m_cmd), .a_en(m_en), .a_data(m_data), .a_rdy(m_rdy),
        .b_valid(b_valid), .b_we(b_we), .b_addr(b_addr), .b_data(b_data), .b_ready(b_ready), .b_rdata(b_rdata),
        .e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en), .e_rdy(e_rdy), .e_wdf_data(e_wdf_data), .e_wdf_mask(e_wdf_mask),
        .e_wdf_wren(e_wdf_wren), .e_rd_valid(e_rd_valid), .rd_data(c_rd_data));

    // ------------------------------------------------------------------------------------------------ keys, joysticks, mouse
    wire [119:0] kbd_matrix_raw;
    wire [63:0] kl_use, kl_lat, keys_f;
    st_shlk u_shlk (.k_in(keys_s2), .clk(clk), .k_out(keys_f));                               // S15: SHIFT LOCK survives the host's poll blips (st_keys.v)
    st_klatch u_klatch (.clk(clk), .keys(keys_f), .held(kl_use), .lat(kl_lat));             // S12: a held key keeps the shift it went down with
    st_keys u_keys (.keys(keys_f), .restore(rs_s2), .layout(kc_s2[0]), .ks_use(kl_use), .ks_lat(kl_lat), .matrix_ext(kbd_matrix_raw));
    st_kdelay u_kdelay (.clk(clk), .hold(pause_eff), .m_in(kbd_matrix_raw), .m_out(kbd_matrix));   // S12: the shift lines go before the key (st_keys.v)
    st_joy  u_joy  (.joy1(j1_s2), .joy2(j2_s2), .cfg(jc_s2[1:0]), .joy_mouse(joy_mouse), .joy_stick(joy_stick),
                    .ste_pad0(ste_pad0), .ste_pad1(ste_pad1));
    wire [15:0] ms_words, ms_sat;
    st_mouse u_mouse (.clk(clk), .rst(rst_b), .ce2(ik_ce), .mouse_dx(r_mdx), .mouse_dy(r_mdy), .mouse_btn(r_mbtn), .mouse_tgl(r_mtgl),
                      .cfg(mc_s2[2:0]), .ps2_mouse(ps2_mouse), .st_words(ms_words), .st_sat(ms_sat));

    // ------------------------------------------------------------------------------------------------ audio
    wire [15:0] au_under, au_over; wire [10:0] au_fill, au_fmin, au_fmax;
    st_audio u_audio (
        .clk(clk), .m_edge(ce), .left(m_audio_l), .right(m_audio_r), .mclk(mclk), .sample_en(audio_sample_en),
        .mute(pause_eff), .clr(init_r), .audio_l(audio_l), .audio_r(audio_r),
        .st_under(au_under), .st_over(au_over), .st_fill(au_fill), .st_fmin(au_fmin), .st_fmax(au_fmax), .st_pairs());

    // ------------------------------------------------------------------------------------------------ registers and counters
    // the selected counter (STAT_SEL is quasi static, two flops into the base clock); the audio KPIs live in mclk: taken twice, accepted when equal
    reg [3:0] ss_s1 = 4'd0, ss_s2 = 4'd0;
    reg [31:0] av_a = 32'd0, av_b = 32'd0, av_c = 32'd0, sv_r = 32'd0;
    always @(posedge clk) begin
        ss_s1 <= r_statsel; ss_s2 <= ss_s1;
        av_a <= (ss_s2 == 4'd8) ? {au_over, au_under} : (ss_s2 == 4'd9) ? {5'd0, au_fmax, 5'd0, au_fmin} : {21'd0, au_fill};
        av_b <= av_a; if (av_a == av_b) av_c <= av_b;
        case (ss_s2)
        4'd0:  sv_r <= st_cycles;
        4'd1:  sv_r <= st_miss;
        4'd2:  sv_r <= st_writes;
        4'd3:  sv_r <= st_pf;
        4'd4:  sv_r <= st_hold_clk;
        4'd5:  sv_r <= st_stalled;
        4'd6:  sv_r <= st_age_max;
        4'd7:  sv_r <= st_viol;
        4'd8:  sv_r <= av_c;
        4'd9:  sv_r <= av_c;
        4'd10: sv_r <= av_c;
        4'd11: sv_r <= {st_lost[15:0], 4'd0, st_lag_max[11:0]};
        4'd12: sv_r <= {fdd_wr, fdd_rd};
        4'd13: sv_r <= {fdd_drop, 12'd0, fdd_geo};
        4'd14: sv_r <= fdd_size;
        default: sv_r <= {ms_words, st_blocked[15:0]};
        endcase
    end
    // Freeze: held and every DDR2 access that the cache and the floppy server began is done (the frame writer finishes on its own)
    reg [4:0] qcnt = 5'd0;
    reg       paused_b = 1'b0;
    always @(posedge clk) begin
        if (!pause_eff || ce || !(mem_quiet && fdd_quiet && !ld_busy)) qcnt <= 5'd0;
        else if (qcnt != 5'd31) qcnt <= qcnt + 5'd1;
        paused_b <= pause_eff && (qcnt == 5'd31);
    end
    wire [7:0] status = {viking_hdmi, ld_hold, ld_err_to, ld_err_blank, ld_done, paused_b, ~init_r, init_r};   // S14: b7 the Viking card's picture is active

    (* ASYNC_REG = "TRUE" *) reg [1:0] pd_s = 2'b00;
    always @(posedge sys_clk) pd_s <= {pd_s[0], paused_b};
    assign paused = pd_s[1];

    st_regs u_regs (
        .clk(cpu_clk), .we(cw_we), .re(cw_re), .addr(cw_addr), .wdata(cw_wdata), .rdata(cw_rdata), .ack(cw_ack), .irq(cw_irq),
        .build(build), .ddr_cal(ddr_cal), .px_we(px_we), .px_re(px_re), .px_rdata(px_rdata), .ev_vsync(px_ev_vsync), .ev_flip(px_ev_flip),
        .ctrl(r_ctrl), .mem_cfg(r_mem), .mach_cfg(r_mach), .misc_cfg(r_misc), .flp_cfg(r_flp), .key_cfg(r_key), .mouse_cfg(r_mouse),
        .joy_cfg(r_joy), .cfg_tgl(r_cfgtgl), .mount_tgl(r_mount), .present(r_present), .ro(r_ro), .size_ovr0(r_sz0), .size_ovr1(r_sz1),
        .mouse_dx(r_mdx), .mouse_dy(r_mdy), .mouse_btn(r_mbtn), .mouse_tgl(r_mtgl), .midi_we(midi_we), .midi_d(midi_d), .midi_free(midi_free), .mrx_data(mrx_data), .mrx_empty(mrx_empty), .mrx_ovf(mrx_ovf), .mrx_pop(mrx_pop), .mrx_ovf_clr_tgl(mrx_oclr), .vmode60(r_v60), .rtc_v(r_rtc), .rtc_tgl(r_rtc_tgl),
        .hd_mount_tgl(hd_mtgl), .hd_present(hd_pres), .hd_size0(hd_sz0), .hd_size1(hd_sz1), .hd_req_tgl(hd_rtgl), .hd_req_wr(hd_rwr),
        .hd_req_unit(hd_runit), .hd_req_lba(hd_rlba), .hd_done_tgl(hd_dtgl),
        .x0_col(r_x0c), .y0_col(r_y0c), .x0_mono(r_x0m), .y0_mono(r_y0m), .fb_base(r_fbb), .fb_stride(r_fbs),
        .stat_sel(r_statsel), .dlog_pop(r_dpop), .dlog_ovf_clr_tgl(r_dovfclr),
        .status(status), .frame_tgl(pw_frame_tgl), .latest(pw_latest), .seq(pw_seq), .overruns(pw_over), .short_lines(pw_short),
        .ld_sum(ld_sum), .stat_val(sv_r), .dlog_empty(dlog_empty), .dlog_head(dlog_head), .dlog_ovf(dlog_ovf));

    // ------------------------------------------------------------------------------------------------ the idle raster for the host's scaler and A/V port
    // S18 (notes/large-core-60hz-menu-recipe.md in rix-multicore-management): one dot = 4 sys_clk; VMODE b0 (2 flops into sys_clk) picks
    // 60 Hz: 501 x 263 dots (2004 x 263 sys_clk = 59.82 Hz, < 288 lines: av_rgb runs the A/V port at 60 Hz) or 50 Hz: 504 x 312 (50.12 Hz).
    // 10-bit counters (9 bits truncate). Colour 0, as amiga_core.v. The app's "Video system" op writes VMODE with picture_set_system.
    (* ASYNC_REG = "TRUE" *) reg [1:0] v60_s = 2'b11;
    always @(posedge sys_clk) v60_s <= {v60_s[0], r_v60};
    reg [1:0] dph = 2'd0; reg [9:0] dx = 10'd0, dy = 10'd0;
    wire [9:0] dx_last = v60_s[1] ? 10'd500 : 10'd503;
    wire [9:0] dy_last = v60_s[1] ? 10'd262 : 10'd311;
    always @(posedge sys_clk) begin
        dph <= dph + 2'd1;
        if (dph == 2'd3) begin
            if (dx >= dx_last) begin dx <= 10'd0; dy <= (dy >= dy_last) ? 10'd0 : dy + 10'd1; end
            else dx <= dx + 10'd1;
        end
        pix_color <= 4'd0;
    end
    assign pix_x = dx;
    assign pix_y = dy[8:0];
endmodule
