// S9: the Atari ST core's register block at the application's core window (cw_*, cpu_clk, the bytes at 0x101A0000; the window
// trx_io.v answers for the C64 core). The shape (byte registers, a 32-bit word chosen by off[8:2] and registered, the byte by
// off[1:0] one clock later, ack two clocks after the request, two-sample agree for multi-bit values from other clocks, a commit
// toggle for the machine configuration, page 6 forwarded to the host's pixel layer) is that of cores/amiga1200/rtl/amiga_regs.v;
// the registers are the ST's. Written for this project.
//
// Page 0 (cw_addr[16] = 0, cw_addr[15:12] = 0), byte registers (A = the Amiga block has the same register at the same address):
//   000-003 ID "ATST"            004 CAPS 0xC0 (page 6 = the host's pixel layer, RGB565) A   005 CAPS2 0x02 (BUILD) A   006 CORE_VER 0x01 A
//   008-00B BUILD (USR_ACCESS) A
//   00C FEATURES (R) 0x7F (b5 MIDI IN, S16; b6 MIDI OUT, S20): b0 floppy dirty log (1F0), b1 audio KPIs in STAT_SEL 8..10, b2 catch-up KPI in STAT_SEL 11, b3 IKBD loader
//                    status (STATUS b3..b6, 0B4), b4 frame writer registers (0B0-0B3, 0C0-0D7)
//   010 IRQ_EN A   014 IRQ_CAUSE (write 1 clears) A   b0 a frame is complete (FB_LATEST new), b1 a floppy write is in the log,
//                    b6 output frame start (host), b7 page flip done (host)
//   020-027 DDR_CAL (the host's DDR2 calibration) A
//   0A0 CTRL     b0 HOLD (machine in reset, cache flushed; 1 after power-up: load TOS / IKBD ROM / images, then write 0: that starts the
//                IKBD ROM copy and releases the machine when it is in) A
//   0A1 MEM_CFG  b1:0 ST RAM 0 = 512 KB, 1 = 1 MB, 2 = 2 MB, 3 = 4 MB
//   0A2 MACH_CFG b0 STe, b1 Mega STe (16 MHz), b2 Blitter in ST mode, b3 SM124 monochrome monitor, b4 PSG stereo,
//                b5 narrow border (TOS_CONTROL_BORDER, default 1), b6 mono 60 Hz mode (0 = 71 Hz), b7 crop (blank the border)
//   0A3 MISC_CFG b0 the TOS is a 192 KB image (seen at $FC0000), b1 a cartridge image is in the window ($FA0000), b2 STe enhanced joystick ports, b3 Viking card (S14)
//   0A4 FLOPPY_CFG b1:0 menu write protect, drive B / A (cfg_fdc_wp = menu | the image's read-only flag)
//   (a write to CTRL, MEM_CFG..FLOPPY_CFG copies all configuration into the core: one commit toggle)
//   0A5 KEY_CFG b0 keyboard layout 0 US / 1 UK   0A6 MOUSE_CFG b2:0 (b0 registers' DY counts up, b1 invert X, b2 swap buttons)
//   0A7 JOY_CFG b1:0 (b0 swap the host's joystick ports, b1 port 0 off) A   (no commit: quasi static)
//   0A8 STATUS (R) b0 hold b1 running b2 paused (Freeze: machine held, every DDR2 access it began is done) b3 IKBD ROM loaded
//                  b4 IKBD ROM blank (the app did not put it in the window) b5 IKBD ROM load timed out b6 IKBD held in reset
//                  b7 the Viking card's picture is active (S14: atarist_m65 viking_hdmi)
//   0AA-0AB FRAMES (R, 16 bit: frames reported by the frame writer) A   0AC FB_LATEST (R) b7 valid, b1:0 buffer A
//   0AF FRAME_SEQ (R, 8 bit) A   0B0-0B1 FB_OVERRUNS (R, lines lost) A   0B2-0B3 SHORT_LINES (R)   0B4-0B5 IKBD_SUM (R, byte sum of the loaded ROM)
//   0B8 STAT_SEL (RW) A   0BC-0BF STAT_VAL (R, 32 bit, the selected counter) A
//       0 accesses, 1 misses, 2 writes, 3 prefetches, 4 stall clocks, 5 stalled accesses, 6 longest wait, 7 st_viol,
//       8 audio {over[15:0], under[15:0]}, 9 audio fill {5'd0, max[10:0], 5'd0, min[10:0]}, 10 audio fill now, 11 catch-up {lost ticks[15:0], 4'd0, deepest debt[11:0]},
//       12 floppy {wr[15:0], rd[15:0]}, 13 floppy {drop[15:0], 12'd0, geo[3:0]}, 14 floppy size announced last, 15 {mouse words[15:0], bits of the stall: blocked[15:0]}
//   0C0-0C1 X0_COL (W/R, 10 bit)  0C2-0C3 Y0_COL (9 bit)  0C4-0C5 X0_MONO  0C6-0C7 Y0_MONO: the frame writer's window offset in dots / lines (colour: 56 / 19 since S12 (52 / 19 in the first S12 build), was 104 / 41 in S11 and cut the left and showed the border at the right and bottom; mono 0 / 0)
//   0D0-0D3 FB_BASE (W/R, 32 bit, byte address of buffer 0; default 0x01500000)   0D4-0D7 FB_STRIDE (default 0x00080000)
//   100+16*d  FLOPPY d (0..1): +0 MOUNT (RW b0 present; any write announces the drive again to the TOS)  +1 RO (RW b0 read only)
//             +4..+7 SIZE (W only, 32 bit: image size in bytes, 0 = let the core read the BPB)
//   180+8u HD u (0..1, ACSI target u, S17): +0 MOUNT (RW b0 present; any write announces the disk to acsi_ctrl)  +4..7 SIZE (RW, bytes LE)
//   1A0 MBOX_STATUS (R) b0 request pending b1 write b2 unit b7:4 tag   1A4-1A7 MBOX_LBA (R, LE)   1A8 MBOX_DONE (W: the tag, b7:4) (S17;
//       the base's sector-server media kind, coreapp/src/sectors.cc; the staging sector is st_hdd's STAGE_W, window byte 0x980000)
//   1B0-1B7 RTC (RW: MegaST's rtc[63:0], BCD s min h day month year, weekday, 0x40)   1B8 RTC_LOAD (W: rtc[64] toggles: MegaST takes the time) (S19)
//   1C0 MOUSE_DX (W) A   1C1 MOUSE_DY (W: sends the pair) A   1C2 MOUSE_BTN (RW b2:0) A
//   1D0 MIDI_TX (W: one MIDI byte to the ST's MIDI IN, 31250 baud, st_midi; R: free FIFO slots 0..64) (S16; FEATURES b5)
//   1D4 VMODE (RW b0: 1 = the idle raster at 60 Hz, 501 x 263; 0 = 50 Hz, 504 x 312; reset 1) (S18, the large-core 60 Hz menu recipe)
//   1D8 MIDI_RX_ST (R b0 a byte is there, b1 bytes were lost: write 1 clears)   1D9 MIDI_RX (R: the oldest byte of the ST's MIDI OUT)   1DA MIDI_RX_POP (W: take it out) (S20; FEATURES b6)
//   1F0 DLOG_STATUS (R) b0 not empty b1 overflow (write 1 to b1 clears) A   1F1 DLOG_TRACK (R)   1F2 DLOG_DRIVE (R)   1F3 DLOG_POP (W) A
// Page 6 (0x6000-0x6FFF): forwarded to the host's pixel layer (PX_*) A. Everything else reads 0 and is acknowledged.
`timescale 1ns / 1ps
module st_regs #(
    parameter [31:0] FB_BASE_INIT   = 32'h01500000,
    parameter [31:0] FB_STRIDE_INIT = 32'h00080000
) (
    input  wire        clk,                          // cpu_clk
    input  wire        we,
    input  wire        re,
    input  wire [16:0] addr,
    input  wire [7:0]  wdata,
    output wire [7:0]  rdata,
    output wire        ack,
    output wire        irq,
    input  wire [31:0] build,
    input  wire [63:0] ddr_cal,
    output wire        px_we,
    output wire        px_re,
    input  wire [7:0]  px_rdata,
    input  wire        ev_vsync,
    input  wire        ev_flip,
    // configuration (cpu_clk values, quasi static)
    output reg  [7:0]  ctrl = 8'h01,
    output reg  [7:0]  mem_cfg = 8'h00,
    output reg  [7:0]  mach_cfg = 8'h20,
    output reg  [7:0]  misc_cfg = 8'h00,
    output reg  [7:0]  flp_cfg = 8'h00,
    output reg  [7:0]  key_cfg = 8'h00,
    output reg  [7:0]  mouse_cfg = 8'h00,
    output reg  [7:0]  joy_cfg = 8'h00,
    output reg         cfg_tgl = 1'b0,                // a write that the core has to copy the configuration for
    output reg  [1:0]  mount_tgl = 2'b00,
    output reg  [1:0]  present = 2'b00,
    output reg  [1:0]  ro = 2'b00,
    output reg  [31:0] size_ovr0 = 32'd0,
    output reg  [31:0] size_ovr1 = 32'd0,
    output reg  [7:0]  mouse_dx = 8'd0,
    output reg  [7:0]  mouse_dy = 8'd0,
    output reg  [2:0]  mouse_btn = 3'd0,
    output reg         mouse_tgl = 1'b0,
    output reg         midi_we = 1'b0,               // S16: one cpu_clk per MIDI byte (1D0 write)
    output reg  [7:0]  midi_d = 8'h00,
    input  wire [6:0]  midi_free,                    // S16: free MIDI FIFO slots (1D0 read)
    // S20: the ST's MIDI OUT (st_midi_rx; cpu_clk side of its FIFO)
    input  wire [7:0]  mrx_data,
    input  wire        mrx_empty,
    input  wire        mrx_ovf,                      // another clock, quasi static
    output reg         mrx_pop = 1'b0,
    output reg         mrx_ovf_clr_tgl = 1'b0,
    // S17: the two ACSI hard disks (st_hdd) and the base's sector mailbox (coreapp sectors.cc)
    output reg  [1:0]  hd_mount_tgl = 2'b00,
    output reg  [1:0]  hd_present = 2'b00,
    output reg  [31:0] hd_size0 = 32'd0,
    output reg  [31:0] hd_size1 = 32'd0,
    input  wire        hd_req_tgl,                   // st_hdd (clk): toggles at a new request, req_* stable from before until done
    input  wire        hd_req_wr,
    input  wire        hd_req_unit,
    input  wire [31:0] hd_req_lba,
    output reg         hd_done_tgl = 1'b0,           // = the request's toggle value once the application answered it
    // S19: the clock time for MegaST's `rtc` port (MiSTer format: [7:0] s, [15:8] min, [23:16] h, [31:24] day, [39:32] month, [47:40] year, BCD,
    // [55:48] weekday, [63:56] 0x40); the app writes it at release, then RTC_LOAD (1B8) toggles rtc_tgl (= rtc[64]: MegaST loads the time on its change)
    output reg  [63:0] rtc_v = {8'h40, 8'h01, 8'h26, 8'h09, 8'h28, 8'h14, 8'h35, 8'h07},
    output reg         rtc_tgl = 1'b0,
    output reg         vmode60 = 1'b1,               // S18: 1D4 VMODE b0: the idle raster 60 Hz (501 x 263) or 50 Hz (504 x 312), reset 1 (NTSC)
    output reg  [9:0]  x0_col = 10'd52,
    output reg  [8:0]  y0_col = 9'd19,
    output reg  [9:0]  x0_mono = 10'd0,
    output reg  [8:0]  y0_mono = 9'd0,
    output reg  [31:0] fb_base = FB_BASE_INIT,
    output reg  [31:0] fb_stride = FB_STRIDE_INIT,
    output reg  [3:0]  stat_sel = 4'd0,
    output reg         dlog_pop = 1'b0,
    output reg         dlog_ovf_clr_tgl = 1'b0,
    // from the core (other clocks; synchronised here)
    input  wire [7:0]  status,
    input  wire        frame_tgl,
    input  wire [7:0]  latest,
    input  wire [7:0]  seq,
    input  wire [15:0] overruns,
    input  wire [15:0] short_lines,
    input  wire [15:0] ld_sum,
    input  wire [31:0] stat_val,
    input  wire        dlog_empty,
    input  wire [9:0]  dlog_head,                    // {drive[1:0], track[7:0]}
    input  wire        dlog_ovf
);
    wire win  = addr[16];
    wire [3:0]  page = addr[15:12];
    wire [11:0] off  = addr[11:0];
    wire p0 = ~win & (page == 4'd0);
    assign px_we = we & ~win & (page == 4'd6);
    assign px_re = re & ~win & (page == 4'd6);

    // ---- synchronisers
    (* ASYNC_REG = "TRUE" *) reg [2:0] fd_s = 3'b000;
    (* ASYNC_REG = "TRUE" *) reg [1:0] de_s = 2'b11;
    always @(posedge clk) begin
        fd_s <= {fd_s[1:0], frame_tgl};
        de_s <= {de_s[0], dlog_empty};
    end
    wire fd_ev = fd_s[2] ^ fd_s[1];
    (* ASYNC_REG = "TRUE" *) reg [1:0] mo_s = 2'b00;
    always @(posedge clk) mo_s <= {mo_s[0], mrx_ovf};
    // multi-bit values: accepted when two samples in a row agree
    reg [7:0]  st_a = 8'd0, st_b = 8'd0, st_q = 8'd0, la_a = 8'd0, la_b = 8'd0, la_q = 8'd0, sq_a = 8'd0, sq_b = 8'd0, sq_q = 8'd0;
    reg [15:0] ov_a = 16'd0, ov_b = 16'd0, ov_q = 16'd0, sl_a = 16'd0, sl_b = 16'd0, sl_q = 16'd0, ls_a = 16'd0, ls_b = 16'd0, ls_q = 16'd0;
    reg [31:0] sv_a = 32'd0, sv_b = 32'd0, sv_q = 32'd0;
    reg        o_a = 1'b0, o_b = 1'b0, o_q = 1'b0;
    always @(posedge clk) begin
        st_a <= status;      st_b <= st_a;  if (st_a == st_b) st_q <= st_b;
        la_a <= latest;      la_b <= la_a;  if (la_a == la_b) la_q <= la_b;
        sq_a <= seq;         sq_b <= sq_a;  if (sq_a == sq_b) sq_q <= sq_b;
        ov_a <= overruns;    ov_b <= ov_a;  if (ov_a == ov_b) ov_q <= ov_b;
        sl_a <= short_lines; sl_b <= sl_a;  if (sl_a == sl_b) sl_q <= sl_b;
        ls_a <= ld_sum;      ls_b <= ls_a;  if (ls_a == ls_b) ls_q <= ls_b;
        sv_a <= stat_val;    sv_b <= sv_a;  if (sv_a == sv_b) sv_q <= sv_b;
        o_a <= dlog_ovf;     o_b <= o_a;    if (o_a == o_b) o_q <= o_b;
    end

    // ---- registers
    reg [15:0] frames = 16'd0;
    reg [7:0]  irq_en = 8'd0, cause = 8'd0;
    reg [7:0]  q = 8'd0;
    reg [31:0] wq = 32'd0;
    reg [1:0]  wsel = 2'd0;
    reg        q_p6 = 1'b0, ack_r = 1'b0, ack1 = 1'b0;
    reg        dne_d = 1'b1;
    (* ASYNC_REG = "TRUE" *) reg [2:0] hrq_s = 3'b000;   // S17
    reg        mb_pend = 1'b0, mb_wr = 1'b0, mb_unit = 1'b0, mb_req = 1'b0;
    reg [3:0]  mb_tag = 4'd0;
    reg [31:0] mb_lba = 32'd0;
    wire [9:0] d_hd = dlog_head;
    assign irq = |(irq_en & cause);
    assign rdata = q_p6 ? px_rdata : q;
    assign ack = ack_r;

    always @(posedge clk) begin
        dlog_pop <= 1'b0;
        midi_we <= 1'b0;
        mrx_pop <= 1'b0;
        dne_d <= de_s[1];
        cause <= cause | {ev_flip, ev_vsync, 4'b0000, (dne_d & ~de_s[1]), fd_ev};
        if (fd_ev) frames <= frames + 16'd1;
        // S17: a new request of st_hdd (req toggle seen through two flops): a new tag, the request's fields (stable since before the toggle)
        hrq_s <= {hrq_s[1:0], hd_req_tgl};
        if (hrq_s[2] != hrq_s[1]) begin
            mb_pend <= 1'b1; mb_tag <= mb_tag + 4'd1; mb_req <= hrq_s[1];
            mb_wr <= hd_req_wr; mb_unit <= hd_req_unit; mb_lba <= hd_req_lba;
        end

        if (we && p0) begin
            case (off)
            12'h010: irq_en <= wdata;
            12'h014: cause <= (cause & ~wdata) | {ev_flip, ev_vsync, 4'b0000, (dne_d & ~de_s[1]), fd_ev};
            12'h0A0: begin ctrl <= wdata; cfg_tgl <= ~cfg_tgl; end
            12'h0A1: begin mem_cfg <= wdata; cfg_tgl <= ~cfg_tgl; end
            12'h0A2: begin mach_cfg <= wdata; cfg_tgl <= ~cfg_tgl; end
            12'h0A3: begin misc_cfg <= wdata; cfg_tgl <= ~cfg_tgl; end
            12'h0A4: begin flp_cfg <= wdata; cfg_tgl <= ~cfg_tgl; end
            12'h0A5: key_cfg <= wdata;
            12'h0A6: mouse_cfg <= wdata;
            12'h0A7: joy_cfg <= wdata;
            12'h0B8: stat_sel <= wdata[3:0];
            12'h0C0: x0_col[7:0] <= wdata;     12'h0C1: x0_col[9:8] <= wdata[1:0];
            12'h0C2: y0_col[7:0] <= wdata;     12'h0C3: y0_col[8] <= wdata[0];
            12'h0C4: x0_mono[7:0] <= wdata;    12'h0C5: x0_mono[9:8] <= wdata[1:0];
            12'h0C6: y0_mono[7:0] <= wdata;    12'h0C7: y0_mono[8] <= wdata[0];
            12'h0D0: fb_base[7:0] <= wdata;    12'h0D1: fb_base[15:8] <= wdata;
            12'h0D2: fb_base[23:16] <= wdata;  12'h0D3: fb_base[31:24] <= wdata;
            12'h0D4: fb_stride[7:0] <= wdata;  12'h0D5: fb_stride[15:8] <= wdata;
            12'h0D6: fb_stride[23:16] <= wdata; 12'h0D7: fb_stride[31:24] <= wdata;
            12'h100: begin present[0] <= wdata[0]; mount_tgl[0] <= ~mount_tgl[0]; end
            12'h101: ro[0] <= wdata[0];
            12'h104: size_ovr0[7:0] <= wdata;  12'h105: size_ovr0[15:8] <= wdata;
            12'h106: size_ovr0[23:16] <= wdata; 12'h107: size_ovr0[31:24] <= wdata;
            12'h110: begin present[1] <= wdata[0]; mount_tgl[1] <= ~mount_tgl[1]; end
            12'h111: ro[1] <= wdata[0];
            12'h114: size_ovr1[7:0] <= wdata;  12'h115: size_ovr1[15:8] <= wdata;
            12'h116: size_ovr1[23:16] <= wdata; 12'h117: size_ovr1[31:24] <= wdata;
            12'h1C0: mouse_dx <= wdata;
            12'h1C1: begin mouse_dy <= wdata; mouse_tgl <= ~mouse_tgl; end
            12'h1C2: mouse_btn <= wdata[2:0];
            12'h1D0: begin midi_d <= wdata; midi_we <= 1'b1; end
            12'h1D4: vmode60 <= wdata[0];
            12'h1D8: if (wdata[1]) mrx_ovf_clr_tgl <= ~mrx_ovf_clr_tgl;
            12'h1DA: mrx_pop <= 1'b1;
            12'h1B0: rtc_v[7:0] <= wdata;   12'h1B1: rtc_v[15:8] <= wdata;  12'h1B2: rtc_v[23:16] <= wdata; 12'h1B3: rtc_v[31:24] <= wdata;
            12'h1B4: rtc_v[39:32] <= wdata; 12'h1B5: rtc_v[47:40] <= wdata; 12'h1B6: rtc_v[55:48] <= wdata; 12'h1B7: rtc_v[63:56] <= wdata;
            12'h1B8: rtc_tgl <= ~rtc_tgl;
            12'h180: begin hd_present[0] <= wdata[0]; hd_mount_tgl[0] <= ~hd_mount_tgl[0]; end
            12'h184: hd_size0[7:0] <= wdata;  12'h185: hd_size0[15:8] <= wdata;  12'h186: hd_size0[23:16] <= wdata;  12'h187: hd_size0[31:24] <= wdata;
            12'h188: begin hd_present[1] <= wdata[0]; hd_mount_tgl[1] <= ~hd_mount_tgl[1]; end
            12'h18C: hd_size1[7:0] <= wdata;  12'h18D: hd_size1[15:8] <= wdata;  12'h18E: hd_size1[23:16] <= wdata;  12'h18F: hd_size1[31:24] <= wdata;
            12'h1A8: if (mb_pend && wdata[7:4] == mb_tag) begin mb_pend <= 1'b0; hd_done_tgl <= mb_req; end
            12'h1F0: if (wdata[1]) dlog_ovf_clr_tgl <= ~dlog_ovf_clr_tgl;
            12'h1F3: dlog_pop <= 1'b1;
            default: ;
            endcase
        end

        // read: the word (32 bit) is chosen by off[11:2] and registered, the byte by off[1:0] one clock later;
        // the acknowledge comes two clocks after the request, so the data is there
        if (re) begin
            q_p6 <= (~win && page == 4'd6);
            wsel <= off[1:0];
            wq <= 32'h0;
            if (p0) begin
                case (off[11:2])
                10'h000: wq <= {"T", "S", "T", "A"};
                10'h001: wq <= {8'h00, 8'h01, 8'h02, 8'hC0};
                10'h002: wq <= build;
                10'h003: wq <= 32'h0000007F;
                10'h004: wq <= {24'd0, irq_en};
                10'h005: wq <= {24'd0, cause};
                10'h008: wq <= ddr_cal[31:0];
                10'h009: wq <= ddr_cal[63:32];
                10'h028: wq <= {misc_cfg, mach_cfg, mem_cfg, ctrl};
                10'h029: wq <= {joy_cfg, mouse_cfg, key_cfg, flp_cfg};
                10'h02A: wq <= {frames[15:8], frames[7:0], 8'h00, st_q};
                10'h02B: wq <= {sq_q, 16'd0, la_q};
                10'h02C: wq <= {sl_q, ov_q};
                10'h02D: wq <= {16'd0, ls_q};
                10'h02E: wq <= {28'd0, stat_sel};
                10'h02F: wq <= sv_q;
                10'h030: wq <= {7'd0, y0_col, 6'd0, x0_col};
                10'h031: wq <= {7'd0, y0_mono, 6'd0, x0_mono};
                10'h034: wq <= fb_base;
                10'h035: wq <= fb_stride;
                10'h040: wq <= {16'd0, 7'd0, ro[0], 7'd0, present[0]};
                10'h044: wq <= {16'd0, 7'd0, ro[1], 7'd0, present[1]};
                10'h070: wq <= {8'd0, 5'd0, mouse_btn, 16'd0};
                10'h074: wq <= {24'd0, 1'b0, midi_free};
                10'h075: wq <= {31'd0, vmode60};
                10'h076: wq <= {16'd0, mrx_data, 6'd0, mo_s[1], ~mrx_empty};
                10'h06C: wq <= rtc_v[31:0];
                10'h06D: wq <= rtc_v[63:32];
                10'h060: wq <= {31'd0, hd_present[0]};
                10'h061: wq <= hd_size0;
                10'h062: wq <= {31'd0, hd_present[1]};
                10'h063: wq <= hd_size1;
                10'h068: wq <= {24'd0, mb_tag, 1'b0, mb_unit, mb_wr, mb_pend};
                10'h069: wq <= mb_lba;
                10'h07C: wq <= {8'd0, 6'd0, d_hd[9:8], d_hd[7:0], 6'd0, o_q, ~de_s[1]};
                default: ;
                endcase
            end
        end
        q <= wq[8*wsel +: 8];
        ack1 <= re | we;
        ack_r <= ack1;
    end
endmodule
