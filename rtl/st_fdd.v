// S8: the floppy sector server of the Atari ST core. It answers the MiSTer "SD" interface of fdc1772 (atarist_m65: img_mounted, img_size,
// sd_lba / sd_rd / sd_wr / sd_ack / sd_buff_*) from two raw disk images (.st) that lie in the core's DDR2 window, one slot per drive
// (A: = drive 0, B: = drive 1), like the DF0..DF3 of the Amiga core (amiga_sdc.v, which this module follows). The application's window
// slot code (winslot.h) puts the file into the slot and announces it with MOUNT; every sector the machine writes is logged by track
// (dirty-track log, `dlog_*`), and the application writes the marked tracks back to the file. Written for this project.
//
// ---- What fdc1772 (IMG_TYPE = 1) does with the interface, read from the MegaST sources (S4-patched tree)
//  * One shared `sd_ack` for both drives; the request is `sd_rd[fdn]` / `sd_wr[fdn]`, held until the controller sees `sd_ack` high (it
//    clears the request then); the transfer ends when `sd_ack` falls. `sd_lba` = 512-byte sector number in the image, track-major,
//    side 0 then side 1 inside a track (the .st layout): lba = (spt * track << ds) + (side ? 0 : spt) + sector - 1.
//  * The sector buffer is 256 words of 16 bit. Read: the server writes word `sd_buff_addr` with `sd_buff_wr` while `sd_ack` is high.
//    Write: the controller's RAM puts word `sd_buff_addr` on `sd_buff_din` one clock after the address. Word w = {byte 2w+1, byte 2w}
//    (little endian pair, the byte order of the file) = bits [16w+15:16w] of a 128-bit DDR2 burst: nothing to swap.
//  * `img_mounted[d]` rising edge: fdc1772 takes `img_size` at that moment and derives the geometry from it ALONE (sectors per track from
//    the sectors per side: 79..85 tracks of 9, 10, 11 or 12; single or double sided from the sector count). No size, no disk.
//  * The write protect input of the controller is `cfg_fdc_wp[d]` (img_wp[d]), not the image: `img_wp` here is the read-only flag of
//    the slot for S9 to OR with the menu setting. A write that arrives for a read-only drive anyway is dropped (counted).
//
// ---- Size of the image (winslot.h tells the core only "mounted", not the size)
//   1. `size_ovr0/1` (bytes), when the application writes it before MOUNT: used as is (src 1).
//   2. else the BPB of the boot sector, read from the slot at the announcement: 512 bytes per sector, sectors per track 9..12, 1 or 2
//      sides, 360..2040 sectors in total, total = spt * sides * tracks with 79..85 tracks (src 2): size = total * 512.
//   3. else SIZE_DEFAULT = 737,280 (720 KB, 80 x 2 x 9, the commonest .st) (src 3). Game and demo disks often have no BPB; TOS ignores it too.
//   40-track images and images with 86+ tracks are not understood by fdc1772 itself. Images up to 1 MiB (the slot) fit; the dirty log names
//   chunks of 11 sectors (5632 bytes = the Amiga's track_bytes), at most 160 of them: winslot's max_image for the ST is 901,120.
//
// ---- Clocks
//   `clk` is the UNGATED base clock (st_ce's), the machine runs on its BUFGCE. `m_edge` = st_ce.ce (the base edge is a machine edge).
//   `ce_q` = m_edge registered: the base clock after a machine edge. The server's state machine takes one STEP per ce_q and its
//   outputs change in that clock only, so a stall pauses it and the machine's own flops (which change at the machine edge itself) are
//   never raced. The registered ce_q (not the combinational st_ce.ce) keeps this module off the critical CE path.
//   Consequence, found in the first bench run: a step is one base clock AFTER its machine edge, so when two machine edges follow each
//   other directly the second one still sees the value the first one saw (the update lands in the same base clock). One step's output is
//   therefore NOT guaranteed to be sampled by exactly one machine edge; it is guaranteed to be sampled by at least one if it is HELD FOR
//   TWO STEPS (the edge after the next step's edge is at least two base clocks after the first). So: every word of a sector read is held
//   two steps (the controller's RAM write is the same word at the same address twice: harmless), the write-side address is held three
//   steps before `sd_buff_din` is taken, and levels (ack, img_mounted, img_size) are held for many steps.
//   The DDR2 side runs on ui_clk through two small asynchronous FIFOs (as amiga_sdc): `b_*` is the general e_ port client, burst of
//   128 bit = 16 bytes at a time, address in 16-bit words, `b_valid` held until `b_ready`, read data valid with `b_ready`.
//   App registers (`mount_tgl`, `present`, `ro`, `size_ovr*`) are quasi static from another clock domain (the host's cpu_clk/sys_clk): the
//   application writes the size before the MOUNT toggle, the toggle and the flags go through synchronisers here.
//
// ---- Window layout (word address = byte / 2), WIN_W = st_mem's BASE (the window start). Defaults: DF0 at window offset 0x700000
//   (right after the four frame buffers at 0x500000 + 4 x 0x80000), DF1 at 0x800000, 1 MiB each. The application's slot spec must match.
`timescale 1ns / 1ps
module st_fdd #(
    parameter [26:0] WIN_W         = 27'h0800000,   // word address of the window start (st_mem BASE)
    parameter [26:0] SLOT_W        = 27'h0380000,   // DF0 at window offset 0x700000 (word offset)
    parameter [26:0] STRIDE_W      = 27'h0080000,   // 1 MiB between the slots
    parameter [31:0] SIZE_DEFAULT  = 32'd737280
) (
    input  wire         clk,                         // the ungated base clock
    input  wire         rst,                         // synchronous to clk
    input  wire         m_edge,                      // st_ce.ce
    input  wire         flush,                       // the machine is in reset (peripheral_reset): drop the transfer in progress
    // fdc1772 / atarist_m65 (all seen by the machine on its gated clock, they change once per machine edge)
    output reg  [1:0]   img_mounted = 2'd0,
    output reg  [31:0]  img_size = 32'd0,
    output wire [1:0]   img_wp,                      // read-only flag of the slot, per drive (S9: cfg_fdc_wp = menu | img_wp)
    input  wire [1:0]   sd_rd,
    input  wire [1:0]   sd_wr,
    input  wire [31:0]  sd_lba,
    output reg          sd_ack = 1'b0,
    output reg  [7:0]   sd_buff_addr = 8'd0,
    output reg  [15:0]  sd_buff_dout = 16'd0,
    output reg          sd_buff_wr = 1'b0,
    input  wire [15:0]  sd_buff_din,
    // application (quasi static, other clock domain)
    input  wire [1:0]   mount_tgl,                   // toggles at every MOUNT write of drive d
    input  wire [1:0]   present,                     // a disk is in drive d (MOUNT b0)
    input  wire [1:0]   ro,                          // the disk of drive d is read only
    input  wire [31:0]  size_ovr0,                   // image size in bytes written by the application, 0 = unknown
    input  wire [31:0]  size_ovr1,
    // dirty log of sector writes: {drive[1:0], track[7:0]} (track = lba / 11); read side on rclk (the host's cpu_clk)
    input  wire         rclk,
    input  wire         dlog_rd,                     // pop
    output wire         dlog_empty,
    output wire [9:0]   dlog_head,
    output reg          dlog_ovf = 1'b0,             // sticky: an entry was lost (log full); level on clk, the register block synchronises it
    input  wire         dlog_ovf_clr_tgl,
    // DDR2 e_ port client (ui_clk)
    input  wire         ui_clk,
    input  wire         ui_rst,
    output wire         b_valid,
    output wire         b_we,
    output wire [26:0]  b_addr,
    output wire [127:0] b_data,
    input  wire         b_ready,
    input  wire [127:0] b_rdata,
    // status (clk domain, quasi static for the register block)
    output wire         busy,                        // a transfer or an announcement is in progress
    output wire         quiet,                       // nothing in the queue or on the DDR2 port
    output reg  [15:0]  st_rd = 16'd0,               // sectors read
    output reg  [15:0]  st_wr = 16'd0,               // sectors written
    output reg  [15:0]  st_drop = 16'd0,             // writes dropped (read only, absent disk, lba out of the slot)
    output reg  [3:0]   st_geo = 4'd0,               // {src B[1:0], src A[1:0]}: 0 empty, 1 application size, 2 BPB, 3 default
    output reg  [31:0]  st_size = 32'd0              // the size announced last
);
    localparam [26:0] D0_W = WIN_W + SLOT_W;
    localparam [26:0] D1_W = WIN_W + SLOT_W + STRIDE_W;

    // ---- clocks and application inputs
    reg ce_q = 1'b0;
    always @(posedge clk) ce_q <= m_edge & ~rst;
    wire stp = ce_q;

    reg [1:0] mt_a = 2'd0, mt_b = 2'd0, mt_c = 2'd0;
    (* ASYNC_REG = "TRUE" *) reg [1:0] pr_a = 2'd0, pr_b = 2'd0, ro_a = 2'd0, ro_b = 2'd0;
    (* ASYNC_REG = "TRUE" *) reg [2:0] oc_s = 3'd0;
    reg [31:0] ov0_s = 32'd0, ov1_s = 32'd0;
    always @(posedge clk) begin
        mt_a <= mount_tgl; mt_b <= mt_a; mt_c <= mt_b;
        pr_a <= present; pr_b <= pr_a; ro_a <= ro; ro_b <= ro_a;
        oc_s <= {oc_s[1:0], dlog_ovf_clr_tgl};
        ov0_s <= size_ovr0; ov1_s <= size_ovr1;
    end
    assign img_wp = ro_b;

    // ---- DDR2 side: commands from clk to ui_clk, answers back
    reg          cq_wr = 1'b0;
    reg  [155:0] cq_wdata = 156'd0;                  // {we, addr[26:0], data[127:0]}
    wire         cq_full, cq_empty;
    wire [155:0] cq_rdata;
    reg          cq_rd = 1'b0;
    st_afifo_rr #(.W(156), .AW(2)) cq (.wclk(clk), .wrst(rst), .wr(cq_wr), .wdata(cq_wdata), .full(cq_full),
        .rclk(ui_clk), .rrst(ui_rst), .rd(cq_rd), .rdata(cq_rdata), .empty(cq_empty));
    reg          rq_rd = 1'b0;
    wire         rq_full, rq_empty;
    wire [127:0] rq_rdata;
    reg          rq_wr = 1'b0;
    reg  [127:0] rq_wdata = 128'd0;
    st_afifo_rr #(.W(128), .AW(2)) rq (.wclk(ui_clk), .wrst(ui_rst), .wr(rq_wr), .wdata(rq_wdata), .full(rq_full),
        .rclk(clk), .rrst(rst), .rd(rq_rd), .rdata(rq_rdata), .empty(rq_empty));

    reg  [1:0]   us = 2'd0;
    reg          u_we = 1'b0;
    reg  [26:0]  u_addr = 27'd0;
    reg  [127:0] u_data = 128'd0;
    assign b_valid = (us == 2'd1);
    assign b_we = u_we;
    assign b_addr = u_addr;
    assign b_data = u_data;
    reg          ui_idle = 1'b1;
    always @(posedge ui_clk) begin
        cq_rd <= 1'b0; rq_wr <= 1'b0;
        if (ui_rst) us <= 2'd0;
        else case (us)
        2'd0: if (!cq_empty && !cq_rd) begin
            {u_we, u_addr, u_data} <= cq_rdata; cq_rd <= 1'b1; us <= 2'd1; ui_idle <= 1'b0;
        end else ui_idle <= cq_empty;
        2'd1: if (b_ready) begin
            if (!u_we) begin rq_wdata <= b_rdata; rq_wr <= 1'b1; end
            us <= 2'd0;
        end
        default: us <= 2'd0;
        endcase
    end
    (* ASYNC_REG = "TRUE" *) reg [1:0] idle_s = 2'b11;
    always @(posedge clk) idle_s <= {idle_s[0], ui_idle};

    // ---- dirty log (write side here, read side on rclk)
    reg          dirty_wr = 1'b0;
    reg  [9:0]   dirty_val = 10'd0;
    wire         dl_full;
    st_afifo_rr #(.W(10), .AW(4)) dlog (.wclk(clk), .wrst(rst), .wr(dirty_wr), .wdata(dirty_val), .full(dl_full),
        .rclk(rclk), .rrst(1'b0), .rd(dlog_rd), .rdata(dlog_head), .empty(dlog_empty));
    always @(posedge clk) begin
        if (dirty_wr && dl_full) dlog_ovf <= 1'b1;
        if (oc_s[2] ^ oc_s[1]) dlog_ovf <= 1'b0;
    end

    // ---- machine side
    localparam [3:0] S_IDLE = 4'd0, S_ARD = 4'd1, S_ACALC = 4'd2, S_ASIZE = 4'd3, S_APULSE = 4'd4, S_AHOLD = 4'd5,
                     S_RRUN = 4'd6, S_RFIN = 4'd7, S_WADDR = 4'd8, S_WCAP = 4'd9, S_WPUSH = 4'd10, S_WDRAIN = 4'd11,
                     S_WLOG = 4'd12, S_FIN = 4'd13;
    reg [3:0]   s = S_IDLE;
    reg         drv = 1'b0;                          // the drive of the transfer / announcement
    reg         zf = 1'b0;                           // no DDR2 access: read gives zeros (absent disk, lba outside the slot)
    reg         wpd = 1'b0;                          // write dropped (read only or zf)
    reg [26:0]  a_cur = 27'd0;
    reg [10:0]  lba_r = 11'd0;
    reg [5:0]   issued = 6'd0, got = 6'd0;
    reg [8:0]   wcnt = 9'd0;
    reg [2:0]   bi = 3'd0;
    reg [1:0]   ph = 2'd0;                           // sub-step: a word is held two steps (read) / the address three steps (write)
    reg [127:0] wacc = 128'd0;
    reg [5:0]   wburst = 6'd0;
    reg [3:0]   wait_c = 4'd0;
    reg [1:0]   pop_w = 2'd0;                        // after a pop of rq: rdata / empty are old for two clocks
    reg [1:0]   mnt_pend = 2'd0;
    // announcement
    reg [31:0]  asz = 32'd0;
    reg [1:0]   asrc = 2'd0;
    reg [15:0]  bpb_bps = 16'd0, bpb_tot = 16'd0, bpb_spt = 16'd0, bpb_sid = 16'd0;
    reg [11:0]  rem = 12'd0;
    reg [7:0]   ntr = 8'd0;
    reg [4:0]   prod = 5'd0;
    reg [3:0]   hold_c = 4'd0;
    reg         drn = 1'b0;                          // draining after a flush
    reg [5:0]   drc = 6'd0;

    assign busy = (s != S_IDLE);
    assign quiet = idle_s[1] & ~cq_wr & (s == S_IDLE);

    wire        d_n    = sd_rd[1] | sd_wr[1];
    wire        any_rd = |sd_rd;
    wire        any_wr = |sd_wr;
    wire        lba_in = (sd_lba[31:11] == 21'd0);
    wire        pres_n = d_n ? pr_b[1] : pr_b[0];
    wire        ro_n   = d_n ? ro_b[1] : ro_b[0];
    wire [31:0] ovr_a  = drv ? ov1_s : ov0_s;
    wire        line_ok = !rq_empty && (pop_w == 2'd0);

    // lba / 11 exactly for lba < 2048 (multiply by ceil(2^16 / 11) = 5958; exact below 2^15)
    wire [26:0] trk_m = {16'd0, lba_r} * 27'd5958;
    wire [7:0]  trk   = trk_m[23:16];
    wire [9:0]  dval  = {1'b0, drv, trk};

    // BPB checks (after both lines are in)
    wire        bpb_fix = (bpb_bps == 16'd512) && (bpb_spt >= 16'd9) && (bpb_spt <= 16'd12) && (bpb_sid >= 16'd1) && (bpb_sid <= 16'd2) &&
                          (bpb_tot >= 16'd360) && (bpb_tot <= 16'd2040);

    always @(posedge clk) begin
        cq_wr <= 1'b0; rq_rd <= 1'b0; dirty_wr <= 1'b0;
        pop_w <= {1'b0, pop_w[1]};
        if (stp) begin
            case (s)
            S_IDLE: begin
                if (mnt_pend != 2'b00 && !drn) begin
                    // disk change: one announcement at a time, drive A first
                    drv <= ~mnt_pend[0];
                    mnt_pend[0] <= 1'b0;
                    if (mnt_pend[0] == 1'b0) mnt_pend[1] <= 1'b0;
                    if (mnt_pend[0] ? pr_b[0] : pr_b[1]) begin
                        a_cur <= mnt_pend[0] ? D0_W : D1_W;
                        issued <= 6'd0; got <= 6'd0;
                        if (mnt_pend[0] ? (ov0_s != 32'd0) : (ov1_s != 32'd0)) begin
                            asz <= mnt_pend[0] ? ov0_s : ov1_s; asrc <= 2'd1; s <= S_ASIZE;
                        end else s <= S_ARD;
                    end else begin
                        asz <= 32'd0; asrc <= 2'd0; s <= S_ASIZE;
                    end
                end else if ((any_rd || any_wr) && !drn) begin
                    drv   <= d_n;
                    lba_r <= sd_lba[10:0];
                    zf    <= ~(lba_in & pres_n);
                    wpd   <= any_wr & (ro_n | ~lba_in | ~pres_n);
                    a_cur <= (d_n ? D1_W : D0_W) + {8'd0, sd_lba[10:0], 8'd0};
                    sd_ack <= 1'b1;
                    issued <= 6'd0; got <= 6'd0; wcnt <= 9'd0; bi <= 3'd0; ph <= 2'd0; wburst <= 6'd0; wait_c <= 4'd0;
                    s <= any_rd ? S_RRUN : S_WADDR;
                end
            end
            // ------------------------------------------------ announcement: size from the BPB
            S_ARD: begin
                if (issued != 6'd2 && !cq_full && !cq_wr) begin
                    cq_wr <= 1'b1; cq_wdata <= {1'b0, a_cur, 128'd0};
                    a_cur <= a_cur + 27'd8; issued <= issued + 6'd1;
                end
                if (line_ok) begin
                    rq_rd <= 1'b1; pop_w <= 2'd3; got <= got + 6'd1;
                    if (got == 6'd0) bpb_bps <= {rq_rdata[8*12 +: 8], rq_rdata[8*11 +: 8]};
                    else begin
                        bpb_tot <= {rq_rdata[8*4 +: 8], rq_rdata[8*3 +: 8]};          // 0x13, 0x14
                        bpb_spt <= {rq_rdata[8*9 +: 8], rq_rdata[8*8 +: 8]};          // 0x18, 0x19
                        bpb_sid <= {rq_rdata[8*11 +: 8], rq_rdata[8*10 +: 8]};        // 0x1A, 0x1B
                        s <= S_ACALC; hold_c <= 4'd0;
                    end
                end
            end
            S_ACALC: begin
                // hold_c 0: the registers are in; 1: set up the loop; 2: subtract spt * sides until nothing is left
                if (hold_c == 4'd0) hold_c <= 4'd1;
                else if (hold_c == 4'd1) begin
                    rem <= bpb_tot[11:0]; ntr <= 8'd0; prod <= bpb_sid[1] ? {bpb_spt[3:0], 1'b0} : {1'b0, bpb_spt[3:0]};
                    hold_c <= 4'd2;
                    if (!bpb_fix) begin asz <= SIZE_DEFAULT; asrc <= 2'd3; s <= S_ASIZE; end
                end else begin
                    if (rem >= {7'd0, prod}) begin rem <= rem - {7'd0, prod}; ntr <= ntr + 8'd1; end
                    else begin
                        if (rem == 12'd0 && ntr >= 8'd79 && ntr <= 8'd85) begin asz <= {11'd0, bpb_tot[11:0], 9'd0}; asrc <= 2'd2; end
                        else begin asz <= SIZE_DEFAULT; asrc <= 2'd3; end
                        s <= S_ASIZE;
                    end
                end
            end
            S_ASIZE: begin
                img_size <= asz; hold_c <= 4'd0; s <= S_APULSE;
            end
            S_APULSE: begin
                img_mounted <= drv ? 2'b10 : 2'b01;
                st_size <= asz;
                if (drv) st_geo[3:2] <= asrc; else st_geo[1:0] <= asrc;
                hold_c <= 4'd0; s <= S_AHOLD;
            end
            S_AHOLD: begin
                hold_c <= hold_c + 4'd1;
                if (hold_c == 4'd3) img_mounted <= 2'b00;
                if (hold_c == 4'd7) s <= S_IDLE;
            end
            // ------------------------------------------------ read: up to 4 bursts in flight, 8 words per burst
            S_RRUN: begin
                if (!zf && issued != 6'd32 && (issued - got) < 6'd4 && !cq_full && !cq_wr) begin
                    cq_wr <= 1'b1; cq_wdata <= {1'b0, a_cur, 128'd0};
                    a_cur <= a_cur + 27'd8; issued <= issued + 6'd1;
                end
                if (ph[0]) begin
                    // second step of the word: it has been seen by a machine edge, go on
                    ph <= 2'd0;
                    wcnt <= wcnt + 9'd1;
                    if (bi == 3'd7) begin
                        bi <= 3'd0;
                        if (!zf) begin rq_rd <= 1'b1; pop_w <= 2'd3; got <= got + 6'd1; end
                    end else bi <= bi + 3'd1;
                    if (wcnt == 9'd255) s <= S_RFIN;
                end else if (zf || line_ok) begin
                    sd_buff_wr <= 1'b1; sd_buff_addr <= wcnt[7:0];
                    sd_buff_dout <= zf ? 16'd0 : rq_rdata[16*bi +: 16];
                    ph <= 2'd1;
                end else sd_buff_wr <= 1'b0;
            end
            S_RFIN: begin
                sd_buff_wr <= 1'b0; sd_ack <= 1'b0; if (!flush) st_rd <= st_rd + 16'd1; s <= S_IDLE;
            end
            // ------------------------------------------------ write: two steps per word, a burst every 8 words
            S_WADDR: begin
                sd_buff_addr <= wcnt[7:0]; ph <= 2'd0; s <= S_WCAP;
            end
            S_WCAP: begin
                // the address has been held for three steps: a machine edge has latched it and the RAM's registered output is the word
                if (ph != 2'd2) ph <= ph + 2'd1;
                else begin
                    wacc <= {sd_buff_din, wacc[127:16]};
                    wcnt <= wcnt + 9'd1;
                    if (wcnt[2:0] == 3'd7) s <= S_WPUSH; else s <= S_WADDR;
                end
            end
            S_WPUSH: begin
                if (wpd) begin
                    if (wcnt == 9'd256) s <= S_FIN; else s <= S_WADDR;
                end else if (!cq_full && !cq_wr && !flush) begin     // not in the clock of a reset: wburst below must be what has been sent
                    cq_wr <= 1'b1; cq_wdata <= {1'b1, a_cur, wacc};
                    a_cur <= a_cur + 27'd8; wburst <= wburst + 6'd1;
                    if (wcnt == 9'd256) begin s <= S_WDRAIN; wait_c <= 4'd0; end else s <= S_WADDR;
                end
            end
            S_WDRAIN: begin
                // wait until the ui side has issued everything (it needs a few clocks to see the queue)
                if (wait_c != 4'd15) wait_c <= wait_c + 4'd1;
                else if (idle_s[1] && !cq_wr) s <= S_WLOG;
            end
            S_WLOG: begin
                dirty_wr <= 1'b1; dirty_val <= dval; s <= S_FIN;
            end
            S_FIN: begin
                sd_ack <= 1'b0;
                if (!flush) begin if (wpd) st_drop <= st_drop + 16'd1; else st_wr <= st_wr + 16'd1; end
                s <= S_IDLE;
            end
            default: s <= S_IDLE;
            endcase
        end
        // the machine in reset (or this module in reset): drop the transfer. A sector write that had begun to reach the DDR2 is logged
        // (its track differs from the file now); a read leaves commands in the queue and answers in the answer FIFO: drain them, or the
        // next sector would be assembled from them.
        if (flush && (s == S_WPUSH || s == S_WDRAIN || s == S_WADDR || s == S_WCAP) && wburst != 6'd0 && !wpd) begin
            dirty_wr <= 1'b1; dirty_val <= dval;
        end
        if (rst || flush) begin
            s <= S_IDLE; sd_ack <= 1'b0; sd_buff_wr <= 1'b0; img_mounted <= 2'b00;
            drn <= 1'b1; drc <= 6'd0;
        end else if (drn) begin
            if (!rq_empty && !rq_rd && pop_w == 2'd0) begin rq_rd <= 1'b1; pop_w <= 2'd3; drc <= 6'd0; end
            else if (drc != 6'd40) drc <= drc + 6'd1;
            else if (idle_s[1] && rq_empty) drn <= 1'b0;
            else drc <= 6'd0;
        end
        // an announcement that a flush cut off is made again; a MOUNT toggle seen in this very clock keeps its flag (so this block is last)
        if (flush && s >= S_ARD && s <= S_AHOLD) mnt_pend[drv] <= 1'b1;
        if (mt_b[0] != mt_c[0]) mnt_pend[0] <= 1'b1;
        if (mt_b[1] != mt_c[1]) mnt_pend[1] <= 1'b1;
        if (rst) mnt_pend <= 2'b00;
    end
endmodule
