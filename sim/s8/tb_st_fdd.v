// S8 bench for st_fdd (the floppy sector server). Two builds (-Ptb_st_fdd.FDC=0|1):
//
// FDC=0  (check 1, fast, randomised): the machine side is a model of what fdc1772 does with the sd_* interface (request held until sd_ack,
//        the transfer ends when sd_ack falls, 256-word sector RAM with the registered port A of fdc1772_dpram), driven on a GATED clock
//        (BUFGCE model on st_ce.ce with random `hold` bursts = cache-miss stalls), a DDR2 e_ port model with random latency and ready,
//        a reference array of both disks. Thousands of sector reads and writes in both drives with random lba (also outside the slot),
//        absent and read-only disks, disk changes with every kind of image size source (application size, BPB, default), machine resets
//        (flush) in the middle of transfers, a dirty-track log popped at random on another clock, a log overflow, a flush that cuts an
//        announcement. Every sector read is compared with the reference, the whole slot with the reference at every checkpoint, the dirty log
//        entries against the expected list, the counters, the announced size and the protocol (strobes only while sd_ack, 256 words, signals
//        only change on machine edges, e_ port stable while not taken, aligned, inside the slots).
// FDC=1  (check 2): the real fdc1772.sv (MegaST, IMG_TYPE 1, floppy.v) on the gated clock, driven like the 68000 would drive a WD1772:
//        restore, seek, read sector, write sector with drq-paced bytes. Images of 720 / 800 / 880 KB (BPB), without BPB, with the size
//        from the application. Every byte the controller returns is compared with the image, every written byte lands in the right DDR2
//        sector, the dirty log names the right track, a write protected drive gets the WP status and no sd_wr.
//
// Plusargs: +seed= +ops= (FDC=0: number of sector operations per round) +rounds= +rdy= (% e_rdy, 60) +lat= (max e_ latency, 6) +hold= (% of
//           machine edges that start a hold burst, 4) +ctrl=1|2|3 (negative controls, must FAIL) (FDC=1: -Ptb_st_fdd.FCLK=8000 would time the controller as on the ST (clk8m_en would then need to come every 4th edge: not done, 16x slower)) +flushp= (machine resets per 1000 machine edges, 2) +only=<n> (FDC=1: one scenario)
`timescale 1ns / 1ps
module tb_st_fdd;
    parameter FDC = 0;
    parameter FCLK = 2000;     // FDC=1: fdc1772's CLK_EN (kHz) while clk8m_en comes with every machine edge: 2000 = 16x faster than the ST's real 8 MHz / 8000

    localparam [26:0] WIN_W = 27'h0800000, SLOT_W = 27'h0380000, STRIDE_W = 27'h0080000;
    localparam [26:0] D0_W = WIN_W + SLOT_W;

    // ------------------------------------------------------------------ random numbers (xorshift, same in every simulator)
    reg [31:0] rs = 32'd1;
    function [31:0] rnd(input integer dummy);
        begin
            rs = rs ^ (rs << 13); rs = rs ^ (rs >> 17); rs = rs ^ (rs << 5);
            rnd = rs;
        end
    endfunction
    function integer rr(input integer n);   // 0 .. n-1
        reg [31:0] v;
        begin v = rnd(0); rr = (v >> 4) % n; end
    endfunction

    integer SEED, OPS, ROUNDS, RDYP, MAXLAT, HOLDP, CTRL, ONLY, FLUSHP, DBG;
    initial begin
        SEED = 1; OPS = 300; ROUNDS = 12; RDYP = 60; MAXLAT = 6; HOLDP = 4; CTRL = 0; ONLY = 0; FLUSHP = 2; DBG = 0;
        if ($value$plusargs("seed=%d", SEED)) ;
        if ($value$plusargs("ops=%d", OPS)) ;
        if ($value$plusargs("rounds=%d", ROUNDS)) ;
        if ($value$plusargs("rdy=%d", RDYP)) ;
        if ($value$plusargs("lat=%d", MAXLAT)) ;
        if ($value$plusargs("hold=%d", HOLDP)) ;
        if ($value$plusargs("ctrl=%d", CTRL)) ;
        if ($value$plusargs("only=%d", ONLY)) ;
        if ($value$plusargs("flushp=%d", FLUSHP)) ;
        if ($value$plusargs("dbg=%d", DBG)) ;
        rs = 32'h9E3779B9 ^ (SEED * 32'd2654435761);
        if (rs == 0) rs = 1;
    end

    integer errors = 0;
    task fail(input [8*72-1:0] msg);
        begin
            errors = errors + 1;
            if (errors <= 25) $display("S8 FAIL @%0t: %0s", $time, msg);
        end
    endtask

    // ------------------------------------------------------------------ clocks, reset
    reg clk = 1'b0, ui_clk = 1'b0, cpu_clk = 1'b0;
    always #14.706 clk = ~clk;                         // 34 MHz base
    always #6.667  ui_clk = ~ui_clk;                   // 75 MHz, asynchronous
    always #10.0   cpu_clk = ~cpu_clk;                 // 50 MHz (the register block's side of the dirty log)
    reg rst = 1'b1, ui_rst = 1'b1;
    initial begin
        repeat (20) @(posedge clk); rst <= 1'b0;
        repeat (7) @(posedge ui_clk); ui_rst <= 1'b0;
    end

    // ------------------------------------------------------------------ machine clock: st_ce + BUFGCE model
    reg  hold = 1'b0;
    integer hold_left = 0;
    always @(posedge clk) begin
        if (hold_left > 0) begin hold_left = hold_left - 1; hold <= (hold_left > 0); end
        else if (!rst && rr(100) < HOLDP) begin hold_left = 1 + rr(30); hold <= 1'b1; end
        else hold <= 1'b0;
    end
    wire m_edge;
    st_ce ce_i (.clk(clk), .rst(rst), .hold(hold), .freeze(1'b0), .stall(1'b0), .ce(m_edge), .st_edges(), .st_blocked(), .st_lost(), .st_lag_max(), .lag());
    reg ce_l = 1'b0;
    always @(clk or m_edge) if (!clk) ce_l = m_edge;
    wire mclk = clk & ce_l;

    // ------------------------------------------------------------------ DUT
    wire [1:0]  img_mounted, img_wp;
    wire [31:0] img_size;
    wire        sd_ack, sd_buff_wr;
    wire [7:0]  sd_buff_addr;
    wire [15:0] sd_buff_dout;
    wire [15:0] sd_buff_din;
    reg         flush = 1'b0;
    wire [1:0]  d_rd, d_wr;
    wire [31:0] d_lba;
    reg  [1:0]  app_tgl = 2'd0, app_pres = 2'd0, app_ro = 2'd0;
    reg  [31:0] app_ovr0 = 32'd0, app_ovr1 = 32'd0;
    reg         dlog_rd = 1'b0, ovf_clr = 1'b0;
    wire        dlog_empty, dlog_ovf;
    wire [9:0]  dlog_head;
    wire        b_valid, b_we, b_ready_w;
    wire [26:0] b_addr;
    wire [127:0] b_data, b_rdata;
    wire        busy, quiet;
    wire [15:0] st_rd, st_wr, st_drop;
    wire [3:0]  st_geo;
    wire [31:0] st_size;

    reg       b_ready = 1'b0;
    reg b_ready_prev = 1'b0;
    always @(posedge ui_clk) b_ready_prev <= b_ready;
    st_fdd #(.WIN_W(WIN_W), .SLOT_W(SLOT_W), .STRIDE_W(STRIDE_W)) dut (
        .clk(clk), .rst(rst), .m_edge(m_edge), .flush(flush),
        .img_mounted(img_mounted), .img_size(img_size), .img_wp(img_wp),
        .sd_rd(d_rd), .sd_wr(d_wr), .sd_lba(d_lba), .sd_ack(sd_ack), .sd_buff_addr(sd_buff_addr), .sd_buff_dout(sd_buff_dout),
        .sd_buff_wr(sd_buff_wr), .sd_buff_din(sd_buff_din),
        .mount_tgl(app_tgl), .present(app_pres), .ro(app_ro), .size_ovr0(app_ovr0), .size_ovr1(app_ovr1),
        .rclk(cpu_clk), .dlog_rd(dlog_rd), .dlog_empty(dlog_empty), .dlog_head(dlog_head), .dlog_ovf(dlog_ovf), .dlog_ovf_clr_tgl(ovf_clr),
        .ui_clk(ui_clk), .ui_rst(ui_rst), .b_valid(b_valid), .b_we(b_we), .b_addr(b_addr), .b_data(b_data), .b_ready(b_ready_w), .b_rdata(b_rdata),
        .busy(busy), .quiet(quiet), .st_rd(st_rd), .st_wr(st_wr), .st_drop(st_drop), .st_geo(st_geo), .st_size(st_size));

    // ------------------------------------------------------------------ DDR2 e_ port model: two slots of 1 MiB, 16-byte bursts
    reg [7:0] mem [0:2097151];
    reg [7:0] refimg [0:2097151];                       // what the slots should hold (the disks' contents)
    integer   zi;
    initial for (zi = 0; zi < 2097152; zi = zi + 1) begin mem[zi] = 8'h00; refimg[zi] = 8'h00; end
    assign b_ready_w = b_ready;
    integer   lat_left = -1;
    reg [26:0] pa; reg pwe; reg [127:0] pd;
    integer    ep_cmds = 0, ep_reads = 0, ep_writes = 0;
    reg [127:0] rline = 128'd0;
    integer    k;
    assign b_rdata = rline;
    reg was_valid = 1'b0;
    always @(posedge ui_clk) begin
        if (ui_rst) begin b_ready <= 1'b0; lat_left = -1; was_valid <= 1'b0; end
        else begin
            // protocol: what was offered stays until it is taken
            if (was_valid && !b_valid && !b_ready_prev) fail("e_ port: b_valid dropped without b_ready");
            if (was_valid && b_valid && !b_ready_prev && (b_addr !== pa || b_we !== pwe || (b_we && b_data !== pd))) fail("e_ port: request changed while waiting");
            b_ready <= 1'b0;
            if (b_valid && !b_ready) begin
                if (lat_left < 0) begin
                    pa = b_addr; pwe = b_we; pd = b_data;
                    if (b_addr[2:0] !== 3'd0) fail("e_ port: address not on a 16-byte burst");
                    if (b_addr < D0_W || b_addr >= D0_W + 2 * STRIDE_W) fail("e_ port: address outside the two slots");
                    lat_left = rr(MAXLAT + 1);
                end
                if (lat_left == 0 && rr(100) < RDYP) begin
                    b_ready <= 1'b1; lat_left = -1;
                    ep_cmds = ep_cmds + 1;
                    for (k = 0; k < 16; k = k + 1) rline[8*k +: 8] <= mem[(b_addr - D0_W) * 2 + k];
                    if (b_we) begin
                        ep_writes = ep_writes + 1;
                        for (k = 0; k < 16; k = k + 1) mem[(b_addr - D0_W) * 2 + k] = b_data[8*k +: 8];
                    end else ep_reads = ep_reads + 1;
                end else if (lat_left > 0) lat_left = lat_left - 1;
            end
            was_valid <= b_valid && !b_ready;
        end
    end

    // ------------------------------------------------------------------ images
    function [7:0] ibyte(input integer d, input integer gen, input integer i);
        reg [31:0] x;
        begin
            x = (i * 32'd2654435761) ^ (gen * 32'd40503) ^ (d * 32'd97) ^ 32'h5BD1E995;
            x = x ^ (x >> 15); x = x * 32'd2246822519; x = x ^ (x >> 13);
            ibyte = x[7:0] ^ x[19:12];
        end
    endfunction
    integer gen_n = 0;
    integer used_hi [0:1];                              // bytes of slot d that may be non-zero (the loops stop there)
    initial begin used_hi[0] = 0; used_hi[1] = 0; end
    // fills slot d (mem and refimg) with `size` bytes of pseudo-random data, zero beyond
    task fill_disk(input integer d, input integer size);
        integer i, hi;
        begin
            gen_n = gen_n + 1;
            hi = (size > used_hi[d]) ? size : used_hi[d];
            for (i = 0; i < hi; i = i + 1) begin
                mem[d * 1048576 + i]    = (i < size) ? ibyte(d, gen_n, i) : 8'h00;
                refimg[d * 1048576 + i] = mem[d * 1048576 + i];
            end
            used_hi[d] = size;
        end
    endtask
    task put_bpb(input integer d, input integer bps, input integer tot, input integer spt, input integer sides);
        integer o;
        begin
            o = d * 1048576;
            mem[o + 11] = bps[7:0]; mem[o + 12] = bps[15:8];
            mem[o + 19] = tot[7:0]; mem[o + 20] = tot[15:8];
            mem[o + 24] = spt[7:0]; mem[o + 25] = spt[15:8];
            mem[o + 26] = sides[7:0]; mem[o + 27] = sides[15:8];
            for (o = 11; o < 28; o = o + 1) refimg[d * 1048576 + o] = mem[d * 1048576 + o];
        end
    endtask

    // ------------------------------------------------------------------ what the machine side sees (both modes)
    reg [31:0] seen_size [0:1];
    integer    seen_cnt [0:1];
    reg [1:0]  mnt_d = 2'd0;
    integer    stable_viol = 0;
    initial begin seen_cnt[0] = 0; seen_cnt[1] = 0; seen_size[0] = 0; seen_size[1] = 0; end
    always @(posedge mclk) begin
        mnt_d <= img_mounted;
        // img_size is what it is at the rising edge of img_mounted[d], and stays so while the pulse is up
        if (img_mounted[0] && !mnt_d[0]) begin seen_size[0] = img_size; seen_cnt[0] = seen_cnt[0] + 1; end
        else if (img_mounted[0] && img_size !== seen_size[0]) stable_viol = stable_viol + 1;
        if (img_mounted[1] && !mnt_d[1]) begin seen_size[1] = img_size; seen_cnt[1] = seen_cnt[1] + 1; end
        else if (img_mounted[1] && img_size !== seen_size[1]) stable_viol = stable_viol + 1;
        if (img_mounted[1:0] == 2'b11) fail("both img_mounted bits up");
    end

    // the server's outputs towards the machine change only in the base clock after a machine edge (its step), or while it is reset / flushed
    reg [1:0] pm; reg [31:0] ps; reg pa_, pw_; reg [7:0] pad_; reg [15:0] pdo; reg ceq_p = 1'b0, fl_p = 1'b0;
    integer   chg_viol = 0;
    always @(posedge clk) begin
        if ((pm !== img_mounted || ps !== img_size || pa_ !== sd_ack || pw_ !== sd_buff_wr || pad_ !== sd_buff_addr || pdo !== sd_buff_dout) && !ceq_p && !fl_p && !rst) begin
            chg_viol = chg_viol + 1;
            if (chg_viol < 4) fail("a machine-side output changed outside a step");
        end
        pm <= img_mounted; ps <= img_size; pa_ <= sd_ack; pw_ <= sd_buff_wr; pad_ <= sd_buff_addr; pdo <= sd_buff_dout;
        ceq_p <= dut.ce_q; fl_p <= flush | rst;
    end

    // ------------------------------------------------------------------ dirty log reader on cpu_clk
    integer obs_n = 0;
    reg [9:0] obs [0:65535];
    reg pop_en = 1'b1;
    reg pop_wait = 1'b0;
    always @(posedge cpu_clk) begin
        dlog_rd <= 1'b0;
        if (pop_wait) pop_wait <= 1'b0;
        else if (pop_en && !dlog_empty && rr(100) < 50) begin
            obs[obs_n] = dlog_head; obs_n = obs_n + 1;
            if (DBG > 1) $display("S8 dbg %0t: OBS #%0d drive %0d track %0d", $time, obs_n - 1, dlog_head[8], dlog_head[7:0]);
            dlog_rd <= 1'b1; pop_wait <= 1'b1;
        end
    end
    // expected entries: {void, drive, track}
    integer exp_n = 0, void_n = 0;
    reg [9:0] expv [0:65535];
    reg       expvoid [0:65535];
    task exp_push(input integer d, input integer lba);
        integer t;
        begin
            t = lba / 11; if (CTRL == 2) t = lba / 10;
            expv[exp_n] = {1'b0, d[0], t[7:0]}; expvoid[exp_n] = 1'b0; exp_n = exp_n + 1;
            if (DBG > 1) $display("S8 dbg %0t: EXP #%0d drive %0d lba %0d -> track %0d", $time, exp_n - 1, d, lba, t);
        end
    endtask
    task log_check(input [8*24-1:0] where);
        integer i, j, nonvoid;
        begin
            // everything the server logged is popped; compare with the expected list without the voided entries
            nonvoid = 0; j = 0;
            for (i = 0; i < exp_n; i = i + 1) if (!expvoid[i]) begin
                if (j < obs_n && obs[j] !== expv[i]) begin
                    if (nonvoid == 0) $display("S8 log: first difference at entry %0d (expected index %0d): popped {drive %0d, track %0d}, expected {drive %0d, track %0d}; previous expected voids: %0d",
                                               j, i, obs[j][8], obs[j][7:0], expv[i][8], expv[i][7:0], void_n);
                    nonvoid = nonvoid + 1000000;
                    fail("dirty log entry differs");
                end
                j = j + 1;
            end
            nonvoid = j;
            if (nonvoid != obs_n) begin
                $display("S8 log %0s: expected %0d entries, popped %0d", where, nonvoid, obs_n);
                fail("dirty log: count differs");
            end
        end
    endtask

    // ------------------------------------------------------------------ the application: mounts, ejects
    integer exp_sz [0:1];          // what the server must announce next
    integer exp_geo [0:1];
    integer cnt_before0, cnt_before1;
    integer tot, spt_, sid_, trk_, sz;
    task app_announce(input integer d);   // MOUNT toggle for drive d, then wait for the announcement
        integer t0, tmo;
        begin
            t0 = seen_cnt[d];
            app_tgl[d] = ~app_tgl[d];
            tmo = 0;
            while (seen_cnt[d] == t0 && tmo < 2000000) begin @(posedge clk); tmo = tmo + 1; end
            if (seen_cnt[d] == t0) fail("no announcement after MOUNT");
            repeat (40) @(posedge clk);
        end
    endtask
    // kind: 0 BPB valid, 1 BPB invalid (default size), 2 application size, 3 zero image (no BPB), 4 eject, 5 BPB valid + application size
    task app_mount(input integer d, input integer kind, input integer ro_f);
        integer sx, e_sz, e_geo, v;
        begin
            if (kind == 4) begin
                app_pres[d] = 1'b0; app_ro[d] = 1'b0; if (d == 0) app_ovr0 = 0; else app_ovr1 = 0;
                e_sz = 0; e_geo = 0;
                for (sx = 0; sx < used_hi[d]; sx = sx + 1) begin mem[d*1048576 + sx] = 8'h00; refimg[d*1048576 + sx] = 8'h00; end
                used_hi[d] = 0;
            end else begin
                e_geo = 2;
                trk_ = 79 + rr(7); spt_ = 9 + rr(4); sid_ = 1 + rr(2);
                tot = trk_ * spt_ * sid_;
                sz = 737280;
                if (kind == 0 || kind == 5) begin
                    sz = tot * 512; fill_disk(d, sz); put_bpb(d, 512, tot, spt_, sid_); e_sz = sz;
                end else if (kind == 1) begin
                    fill_disk(d, 737280); e_sz = 737280; e_geo = 3;
                    v = rr(8);
                    case (v)
                    0: put_bpb(d, 1024, tot, spt_, sid_);
                    1: put_bpb(d, 512, tot, 8, sid_);
                    2: put_bpb(d, 512, tot, spt_, 3);
                    3: put_bpb(d, 512, tot + 1, spt_, sid_);
                    4: put_bpb(d, 512, 78 * spt_ * sid_, spt_, sid_);
                    5: put_bpb(d, 512, 86 * spt_ * sid_, spt_, sid_);
                    6: put_bpb(d, 512, 65535, spt_, sid_);
                    7: put_bpb(d, 512, 0, spt_, sid_);
                    endcase
                    if (rr(2) == 0) begin mem[d*1048576 + 12] = 8'h01; refimg[d*1048576 + 12] = 8'h01; mem[d*1048576 + 11] = 8'h00; refimg[d*1048576 + 11] = 8'h00; end
                end else if (kind == 3) begin
                    fill_disk(d, 0); e_sz = 737280; e_geo = 3;
                end else begin   // 2: the application's size
                    sz = 512 * (2 + rr(2046));
                    fill_disk(d, sz); put_bpb(d, 512, tot, spt_, sid_); e_sz = sz; e_geo = 1;
                end
                if (kind == 2 || kind == 5) begin
                    if (kind == 5) e_sz = tot * 512;
                    e_sz = (kind == 5) ? 512 * (3 + rr(2000)) : sz;
                    if (d == 0) app_ovr0 = e_sz; else app_ovr1 = e_sz;
                    e_geo = 1;
                end else begin
                    if (d == 0) app_ovr0 = 0; else app_ovr1 = 0;
                end
                app_pres[d] = 1'b1; app_ro[d] = ro_f[0];
            end
            exp_sz[d] = e_sz; exp_geo[d] = e_geo;
            repeat (6) @(posedge clk);                 // the size and the flags are there before the toggle
            app_announce(d);
            if (seen_size[d] !== e_sz[31:0]) begin
                $display("S8 announce drive %0d kind %0d: size %0d expected %0d", d, kind, seen_size[d], e_sz);
                fail("announced size differs");
            end
            if ((d == 0 ? st_geo[1:0] : st_geo[3:2]) !== e_geo[1:0]) begin
                $display("S8 announce drive %0d kind %0d: geo src %0d expected %0d", d, kind, (d == 0 ? st_geo[1:0] : st_geo[3:2]), e_geo);
                fail("size source differs");
            end
            if (img_wp[d] !== app_ro[d]) fail("img_wp differs from the read-only flag");
        end
    endtask

    // ================================================================== FDC = 0: the protocol model
    generate if (FDC == 0) begin : g_model
        reg [1:0]  m_rd = 2'd0, m_wr = 2'd0;
        reg [31:0] m_lba = 32'd0;
        reg [15:0] ram [0:255];
        reg [15:0] qa = 16'd0;
        reg        ackD = 1'b0;
        reg [15:0] wbuf [0:255];
        reg [255:0] seen_a;
        reg [15:0]  seen_d [0:255];
        integer    ms = 0;                              // 0 gap, 1 request up, 2 acked, 3 flush / settle
        integer    gap = 20, tmo = 0, strobes = 0;
        reg        pause = 1'b0;
        reg        dir_go = 1'b0, dir_noexp = 1'b0;     // a directed write from the test (log overflow)
        integer    dir_lba = 0;
        reg        op_wr, op_drv, op_zf, op_wpd;
        integer    op_lba;
        integer    ops_done = 0, n_rd = 0, n_wr = 0, n_drop = 0, n_zf = 0, n_flush = 0, n_abort = 0;
        integer    amb_rd = 0, amb_wr = 0, amb_drop = 0;   // transfers whose end and a machine reset were seen at the same machine edge: the counter may have counted them
        integer    flush_left = 0, flush_at = 0;
        reg        abort_wr = 1'b0; integer abort_drv, abort_lba;
        reg        settle = 1'b0;
        integer    i, base, sidx, ssz;
        reg [15:0] expw;
        integer    err_here;
        assign d_rd = m_rd;
        assign d_wr = m_wr;
        assign d_lba = m_lba;
        assign sd_buff_din = qa;
        wire idle_m = (ms == 0) && !settle;

        always @(posedge mclk) begin
            // the controller's sector RAM, port A (fdc1772_dpram): write while strobe & ack, registered read
            if (sd_buff_wr && sd_ack) begin ram[sd_buff_addr] <= sd_buff_dout; qa <= sd_buff_dout; end
            else qa <= ram[sd_buff_addr];
            ackD <= sd_ack;
            if (sd_buff_wr && !sd_ack) fail("strobe while sd_ack is low");
            if (sd_buff_wr && sd_ack && ms == 2 && op_wr) fail("strobe during a write");
            if (sd_ack) begin m_rd <= 2'b00; m_wr <= 2'b00; end
            if (flush) begin
                // the machine in reset: the controller drops everything
                if (ms == 2 && ackD && !sd_ack) begin
                    // the end of the transfer and the reset were seen at the same machine edge: the server's step may have been before the reset
                    if (!op_wr) amb_rd = amb_rd + 1; else if (op_wpd) amb_drop = amb_drop + 1; else amb_wr = amb_wr + 1;
                end
                if (ms == 1 || ms == 2) begin
                    abort_wr = op_wr && !op_zf && !op_wpd; abort_drv = op_drv; abort_lba = op_lba; n_abort = n_abort + 1;
                end
                m_rd <= 2'b00; m_wr <= 2'b00; ms = 3; settle = 1'b1;
            end else begin
                case (ms)
                0: begin
                    if (settle) begin
                        // after a flush: the server has to finish the drain; an aborted write may have changed the sector
                        if (!dut.drn && quiet && !flush) begin
                            if (abort_wr) begin
                                err_here = 0; base = abort_drv * 1048576 + abort_lba * 512;
                                begin : cmpb integer firstd; firstd = -1; for (i = 0; i < 512; i = i + 1) if (mem[base + i] !== refimg[base + i]) begin err_here = err_here + 1; if (firstd < 0) firstd = i; end if (DBG > 1 && err_here) $display("S8 dbg %0t: abort compare drive %0d lba %0d: %0d bytes differ, first at byte %0d (mem %02h ref %02h)", $time, abort_drv, abort_lba, err_here, firstd, mem[base+firstd], refimg[base+firstd]); end
                                if (err_here) begin
                                    for (i = 0; i < 512; i = i + 1) refimg[base + i] = mem[base + i];
                                    if (DBG > 1) $display("S8 dbg %0t: ABORTED WRITE kept #%0d", $time, exp_n - 1);
                                    expvoid[exp_n - 1] = 1'b0;
                                end else begin expvoid[exp_n - 1] = 1'b1; void_n = void_n + 1; if (DBG > 1) $display("S8 dbg %0t: VOID #%0d", $time, exp_n - 1); end
                                abort_wr = 1'b0;
                            end
                            settle = 1'b0;
                        end
                    end else if (gap > 0) gap = gap - 1;
                    else if (!pause || dir_go) begin
                        // a new operation
                        op_drv = rr(2); op_wr = (rr(100) < 50);
                        i = rr(100);
                        if (i < 80 && app_pres[op_drv]) op_lba = rr(exp_sz[op_drv] / 512 > 0 ? exp_sz[op_drv] / 512 : 1);
                        else if (i < 95) op_lba = rr(2048);
                        else op_lba = 2048 + rr(100000) + (rr(4) == 0 ? (1 << 20) : 0);
                        if (dir_go) begin op_drv = 1'b0; op_wr = 1'b1; op_lba = dir_lba; end
                        op_zf = !(op_lba < 2048 && app_pres[op_drv]);
                        op_wpd = op_wr && (app_ro[op_drv] || op_zf) && (CTRL != 3 || op_zf);
                        if (op_wr) begin
                            for (i = 0; i < 256; i = i + 1) begin wbuf[i] = rnd(0); ram[i] = wbuf[i]; end
                            m_wr[op_drv] <= 1'b1;
                            if (!op_wpd && !(dir_go && dir_noexp)) exp_push(op_drv, op_lba);
                            dir_go = 1'b0;
                        end else begin
                            for (i = 0; i < 256; i = i + 1) ram[i] = 16'hDEAD ^ rr(65536);
                            m_rd[op_drv] <= 1'b1;
                        end
                        m_lba <= op_lba;
                        seen_a = 256'd0; strobes = 0; tmo = 0; ms = 1;
                        if (DBG) $display("S8 dbg %0t: op %0s drive %0d lba %0d zf %0d wpd %0d", $time, op_wr ? "WR" : "RD", op_drv, op_lba, op_zf, op_wpd);
                    end
                end
                1: begin
                    tmo = tmo + 1;
                    if (sd_ack) ms = 2;
                    if (tmo > 100000) begin fail("request not acknowledged"); ms = 0; gap = 20; end
                end
                2: begin
                    tmo = tmo + 1;
                    if (sd_buff_wr && sd_ack) begin
                        // a word is held two steps, so one machine edge or two can see it: the same word at the same address twice is fine
                        if (seen_a[sd_buff_addr] && seen_d[sd_buff_addr] !== sd_buff_dout) fail("sector word rewritten with other data");
                        if (!seen_a[sd_buff_addr]) strobes = strobes + 1;
                        seen_a[sd_buff_addr] = 1'b1; seen_d[sd_buff_addr] = sd_buff_dout;
                    end
                    if (ackD && !sd_ack) begin
                        // the transfer is over
                        ops_done = ops_done + 1;
                        if (!op_wr) begin
                            n_rd = n_rd + 1;
                            if (strobes != 256) fail("read: not all 256 words written");
                            if (op_zf) n_zf = n_zf + 1;
                            err_here = 0;
                            for (i = 0; i < 256; i = i + 1) begin
                                if (op_zf) expw = 16'd0;
                                else expw = {refimg[op_drv * 1048576 + op_lba * 512 + 2*i + 1], refimg[op_drv * 1048576 + op_lba * 512 + 2*i]};
                                if (CTRL == 1) expw = {expw[7:0], expw[15:8]};
                                if (ram[i] !== expw) err_here = err_here + 1;
                            end
                            if (err_here) begin $display("S8 read drive %0d lba %0d: %0d words differ", op_drv, op_lba, err_here); fail("read data differs"); end
                        end else begin
                            if (strobes != 0) fail("write: strobes");
                            if (op_wpd) begin n_drop = n_drop + 1; end
                            else begin
                                n_wr = n_wr + 1;
                                for (i = 0; i < 256; i = i + 1) begin
                                    refimg[op_drv * 1048576 + op_lba * 512 + 2*i]     = wbuf[i][7:0];
                                    refimg[op_drv * 1048576 + op_lba * 512 + 2*i + 1] = wbuf[i][15:8];
                                end
                            end
                        end
                        gap = rr(5) == 0 ? rr(600) : rr(40);
                        ms = 0;
                    end
                    if (tmo > 100000) begin fail("transfer does not end"); ms = 0; gap = 20; end
                end
                default: ms = 0;
                endcase
            end
        end

        // machine resets at random times (never while the application is mounting: flush_ok)
        reg flush_ok = 1'b0;
        always @(posedge mclk) begin
            if (flush_left > 0) begin flush_left = flush_left - 1; flush <= (flush_left > 0); end
            else if (flush_ok && !settle && rr(1000) < FLUSHP) begin flush_left = 1 + rr(12); flush <= 1'b1; n_flush = n_flush + 1; end
            else flush <= 1'b0;
        end

        // -------------------------------------------------------------- the test
        integer rnd_i, kk, tgt, dd, tmo2, bad, jj;
        task checkpoint(input [8*24-1:0] where);
            integer i2, bad2;
            begin
                pause = 1'b1; flush_ok = 1'b0;
                tmo2 = 0;
                while (!(idle_m && quiet && !dut.drn && !flush && flush_left == 0) && tmo2 < 400000) begin @(posedge clk); tmo2 = tmo2 + 1; end
                if (tmo2 >= 400000) fail("checkpoint: the server does not become quiet");
                repeat (50) @(posedge clk);
                pop_en = 1'b1;
                tmo2 = 0;
                while (!dlog_empty && tmo2 < 100000) begin @(posedge cpu_clk); tmo2 = tmo2 + 1; end
                repeat (20) @(posedge cpu_clk);
                log_check(where);
                bad2 = 0;
                for (i2 = 0; i2 < 1048576; i2 = i2 + 1) if (mem[i2] !== refimg[i2]) bad2 = bad2 + 1;
                for (i2 = 0; i2 < 1048576; i2 = i2 + 1) if (mem[1048576 + i2] !== refimg[1048576 + i2]) bad2 = bad2 + 1;
                if (bad2 != 0) begin $display("S8 checkpoint %0s: %0d bytes of the slots differ from the reference", where, bad2); fail("slot content differs"); end
                if (st_rd < n_rd || st_rd > n_rd + amb_rd || st_wr < n_wr || st_wr > n_wr + amb_wr || st_drop < n_drop || st_drop > n_drop + amb_drop) begin
                    $display("S8 checkpoint %0s: st_rd %0d (%0d..%0d) st_wr %0d (%0d..%0d) st_drop %0d (%0d..%0d)", where, st_rd, n_rd, n_rd + amb_rd, st_wr, n_wr, n_wr + amb_wr, st_drop, n_drop, n_drop + amb_drop);
                    fail("counters differ");
                end
                if (dlog_ovf) fail("dirty log overflow flag set unexpectedly");
            end
        endtask

        initial begin : main
            wait (!rst && !ui_rst);
            repeat (100) @(posedge clk);
            // ---- both disks in
            $display("S8 rand: start (seed %0d, %0d rounds x %0d ops)", SEED, ROUNDS, OPS);
            app_mount(0, 0, (CTRL == 3));          // control 3: both disks read only, but the reference expects the writes to land
            app_mount(1, 0, (CTRL == 3));
            for (rnd_i = 0; rnd_i < ROUNDS; rnd_i = rnd_i + 1) begin
                // a few operations, then a disk change of some kind
                pause = 1'b0; flush_ok = 1'b1;
                tgt = ops_done + OPS;
                tmo2 = 0;
                while (ops_done < tgt && tmo2 < 50000000) begin @(posedge clk); tmo2 = tmo2 + 1; end
                if (ops_done < tgt) fail("operations do not finish");
                checkpoint("round");
                // application: change a disk (every kind in turn, random drive, random read-only)
                dd = rr(2); kk = rnd_i % 6;
                if (rnd_i % 3 == 2) begin
                    // a disk change in the middle of a pass: the model keeps running on the other drive's addresses; here: only after the checkpoint
                end
                app_mount(dd, kk, (rr(6) == 0));
                if (rr(3) == 0) app_mount(1 - dd, rr(6), (rr(6) == 0));
            end
            // ---- read-only toggled at run time (no new MOUNT): the flag follows
            app_ro[0] = 1'b1; repeat (20) @(posedge clk); if (img_wp[0] !== 1'b1) fail("img_wp does not follow ro");
            app_ro[0] = 1'b0; repeat (20) @(posedge clk); if (img_wp[0] !== 1'b0) fail("img_wp does not follow ro (off)");
            // ---- a flush that cuts an announcement: it is made again
            pause = 1'b1; flush_ok = 1'b0;
            checkpoint("before cut");
            begin : cut
                integer c0, w;
                app_mount(0, 3, 0);                    // something simple present
                c0 = seen_cnt[1];
                fill_disk(1, 737280); put_bpb(1, 512, 1440, 9, 2); app_pres[1] = 1'b1; app_ovr1 = 0; app_ro[1] = 1'b0;
                exp_sz[1] = 737280;
                repeat (6) @(posedge clk);
                app_tgl[1] = ~app_tgl[1];
                w = 0; while (!(busy) && w < 20000) begin @(posedge clk); w = w + 1; end
                repeat (3) @(posedge mclk);
                flush_left = 4; flush = 1'b1; n_flush = n_flush + 1;
                w = 0; while (seen_cnt[1] == c0 && w < 2000000) begin @(posedge clk); w = w + 1; end
                if (seen_cnt[1] == c0) fail("announcement lost after a flush");
                else if (seen_size[1] !== 32'd737280) fail("announcement after the flush has the wrong size");
                repeat (200) @(posedge clk);
            end
            // ---- log overflow: 20 writes with nobody popping
            checkpoint("before overflow");
            pop_en = 1'b0; pause = 1'b1;
            begin : ovf
                integer n0, w, o0;
                n0 = obs_n; o0 = ops_done;
                if (!app_pres[0]) fail("overflow test needs drive A: present");
                for (jj = 0; jj < 20; jj = jj + 1) begin
                    dir_lba = 11 * jj + 3; dir_noexp = (jj >= 16); dir_go = 1'b1;
                    w = 0; while (ops_done < o0 + jj + 1 && w < 400000) begin @(posedge clk); w = w + 1; end
                    if (ops_done < o0 + jj + 1) begin $display("S8 dbg: s=%0d drn=%0d quiet=%0d idle_s=%b mnt_pend=%b ms=%0d settle=%0d gap=%0d pause=%0d dir_go=%0d flush=%0d", dut.s, dut.drn, quiet, dut.idle_s, dut.mnt_pend, ms, settle, gap, pause, dir_go, flush); fail("directed write did not finish"); end
                end
                repeat (100) @(posedge clk);
                if (!dlog_ovf) fail("overflow flag not set after 20 unpopped entries");
                pop_en = 1'b1;
                w = 0; while (!dlog_empty && w < 100000) begin @(posedge cpu_clk); w = w + 1; end
                repeat (20) @(posedge cpu_clk);
                if (obs_n - n0 !== 16) begin $display("S8 overflow: %0d entries popped, 16 expected", obs_n - n0); fail("overflow: entry count"); end
                ovf_clr = ~ovf_clr; repeat (20) @(posedge clk);
                if (dlog_ovf) fail("overflow flag not cleared by the toggle");
            end
            checkpoint("final");
            $display("S8 rand: %0d operations (%0d reads, %0d of them zero-filled; %0d writes, %0d dropped), %0d machine resets (%0d cut a transfer), e_ port %0d reads %0d writes",
                     ops_done, n_rd, n_zf, n_wr, n_drop, n_flush, n_abort, ep_reads, ep_writes);
            $display("S8 rand: dirty log %0d entries popped, announce count A %0d B %0d, size not stable at the edge %0d", obs_n, seen_cnt[0], seen_cnt[1], stable_viol);
            if (stable_viol != 0) fail("img_size changed while img_mounted was up");
            if (errors == 0) $display("S8 rand: PASS"); else $display("S8 rand: FAIL (%0d)", errors);
            $finish;
        end
        initial begin
            #4000000000;
            $display("S8 rand: TIMEOUT"); $display("S8 rand: FAIL (timeout)"); $finish;
        end
    end endgenerate

    // ================================================================== FDC = 1: the real fdc1772
    generate if (FDC == 1) begin : g_fdc
        wire [1:0] f_rd, f_wr;
        wire [31:0] f_lba;
        wire [15:0] f_din;
        wire f_irq, f_drq;
        wire [7:0] f_dout;
        always @(fdc.fdd[0].floppy.index) if (DBG > 1) $display("S8 dbg %0t: index %b byte_cnt %0d dclk %b", $time, fdc.fdd[0].floppy.index, fdc.fdd[0].floppy.byte_cnt, fdc.fdd[0].floppy.data_clk);
        always @(fdc.sd_state or fdc.sd_card_read or fdc.fd_sector_hdr or fdc.data_transfer_start or fdc.data_transfer_done) if (DBG > 1) $display("S8 dbg %0t: sd_state %0d sdread %b hdr %b dts %b dtd %b sector %0d fdsec %0d track %0d ready %b spt %0d", $time, fdc.sd_state, fdc.sd_card_read, fdc.fd_sector_hdr, fdc.data_transfer_start, fdc.data_transfer_done, fdc.sector, fdc.fd_sector, fdc.track, fdc.fd_ready, fdc.fd_spt);
        always @(d_rd or d_wr or sd_ack or dut.s or sd_buff_wr) if (DBG > 1 && $time > 570000) $display("S8 dbg %0t: srv rd %b wr %b lba %0d ack %b s %0d strobe %b rd_cnt %0d busy %b", $time, d_rd, d_wr, d_lba, sd_ack, dut.s, sd_buff_wr, st_rd, busy);
        integer sd_wr_seen = 0, hb = 0;
        always @(posedge mclk) if (DBG > 1 && hb % 200000 == 5 && $time > 580000) $display("S8 dbg %0t: dut s %0d ph %0d wcnt %0d issued %0d got %0d zf %b cq_full %b rq_empty %b pop_w %0d b_valid %b b_ready %b", $time, dut.s, dut.ph, dut.wcnt, dut.issued, dut.got, dut.zf, dut.cq_full, dut.rq_empty, dut.pop_w, b_valid, b_ready_w);
        always @(posedge mclk) if (DBG > 1 && $time > 580700 && $time < 580900) $display("S8 dbg %0t: req lba_in %b pres_n %b d_n %b pr_b %b lba %h", $time, dut.lba_in, dut.pres_n, dut.d_n, dut.pr_b, dut.sd_lba);
        reg  [1:0] f_drive = 2'b11;                      // A: selected (low active)
        reg        f_side = 1'b1;                        // 1 = side 0
        reg        c_sel = 1'b0, c_rw = 1'b1;
        reg  [1:0] c_addr = 2'd0;
        reg  [7:0] c_din = 8'd0;
        reg  [1:0] f_wp = 2'b00;
        wire       f_en = 1'b1;
        // the controller has no power-up values for drq / irq / motor_spin_up_sequence (the ST resets it: floppy_reset = ~peripheral_reset)
        reg        f_rstn = 1'b0;
        initial begin
            #1 fdc.motor_spin_up_sequence = 4'd0; fdc.sd_rd = 2'd0; fdc.sd_wr = 2'd0; fdc.s_odd = 1'b0; fdc.sd_card_read = 1'b0; fdc.sd_card_write = 1'b0; fdc.step_rate_cnt = 16'd0; fdc.delay_cnt = 24'd0; fdc.step_pulse_cnt = 16'd0;
            fdc.motor_timeout_index = 4'd0; fdc.indexD = 1'b0; fdc.step_to = 8'd0; fdc.irq_set = 1'b0; fdc.drq_set = 1'b0;
            fdc.cpu_selD = 1'b0; fdc.cpu_rwD = 1'b1; fdc.fifo_cpuptr = 0; fdc.fifo_sdptr = 0; fdc.sd_state = 0; fdc.data_transfer_done = 1'b0;
            fdc.fdd[0].floppy.index_pulse_cnt = 0; fdc.fdd[0].floppy.index = 1'b1; fdc.fdd[0].floppy.step_inD = 0; fdc.fdd[0].floppy.step_outD = 0; fdc.fdd[0].floppy.step_busy = 0;
            fdc.fdd[0].floppy.byte_cnt = 0; fdc.fdd[0].floppy.index_pulse_start = 0; fdc.fdd[0].floppy.byte_clk_en = 0; fdc.fdd[0].floppy.clk_cnt2 = 0; fdc.fdd[0].floppy.spin_up_counter = 0;
            fdc.fdd[0].floppy.motor_onD = 0; fdc.fdd[0].floppy.data_clk = 0; fdc.fdd[0].floppy.data_clk_en = 0; fdc.fdd[0].floppy.clk_cnt = 0; fdc.fdd[0].floppy.sec_state = 0; fdc.fdd[0].floppy.sec_byte_cnt = 0;
            fdc.fdd[1].floppy.index_pulse_cnt = 0; fdc.fdd[1].floppy.index = 1'b1; fdc.fdd[1].floppy.step_inD = 0; fdc.fdd[1].floppy.step_outD = 0; fdc.fdd[1].floppy.step_busy = 0;
            fdc.fdd[1].floppy.byte_cnt = 0; fdc.fdd[1].floppy.index_pulse_start = 0; fdc.fdd[1].floppy.byte_clk_en = 0; fdc.fdd[1].floppy.clk_cnt2 = 0; fdc.fdd[1].floppy.spin_up_counter = 0;
            fdc.fdd[1].floppy.motor_onD = 0; fdc.fdd[1].floppy.data_clk = 0; fdc.fdd[1].floppy.data_clk_en = 0; fdc.fdd[1].floppy.clk_cnt = 0; fdc.fdd[1].floppy.sec_state = 0; fdc.fdd[1].floppy.sec_byte_cnt = 0;
            repeat (10) @(posedge mclk);
            f_rstn <= 1'b1;
        end
        assign d_rd = f_rd;
        assign d_wr = f_wr;
        assign d_lba = f_lba;
        assign sd_buff_din = f_din;
        fdc1772 #(.IMG_TYPE(1), .CLK_EN(FCLK)) fdc (
            .clkcpu(mclk), .clk8m_en(f_en),
            .floppy_drive(f_drive), .floppy_side(f_side), .floppy_reset(f_rstn), .floppy_step(), .floppy_motor(1'b0), .floppy_ready(),
            .irq(f_irq), .drq(f_drq), .cpu_addr(c_addr), .cpu_sel(c_sel), .cpu_rw(c_rw), .cpu_din(c_din), .cpu_dout(f_dout),
            .img_mounted(img_mounted), .img_wp(f_wp), .img_ds(1'b0), .img_size(img_size),
            .sd_lba(f_lba), .sd_rd(f_rd), .sd_wr(f_wr), .sd_ack(sd_ack),
            .sd_buff_addr(sd_buff_addr), .sd_dout(sd_buff_dout), .sd_din(f_din), .sd_dout_strobe(sd_buff_wr));

        always @(posedge mclk) begin
            hb = hb + 1;
            if (DBG > 1 && hb % 200000 == 0) $display("S8 dbg %0t: heartbeat %0d machine edges: busy %0d motor %0d irq %0d drq %0d | rate %0d spinc %0d sel %b mon %b idx %b rdy %b seq %0d mto %0d", $time, hb, fdc.busy, fdc.motor_on, f_irq, f_drq, fdc.fdd[0].floppy.rate, fdc.fdd[0].floppy.spin_up_counter, fdc.fdd[0].floppy.select, fdc.fdd[0].floppy.motor_on, fdc.fd_index, fdc.fd_ready, fdc.motor_spin_up_sequence, fdc.motor_timeout_index);
        end
        always @(posedge mclk) if (|f_wr) sd_wr_seen = sd_wr_seen + 1;

        task cwr(input [1:0] a, input [7:0] v);
            begin
                if (DBG) $display("S8 dbg %0t: cpu write reg %0d = %02h", $time, a, v);
                @(posedge mclk); c_addr <= a; c_din <= v; c_rw <= 1'b0; c_sel <= 1'b1;
                @(posedge mclk); @(posedge mclk); c_sel <= 1'b0; c_rw <= 1'b1;
                @(posedge mclk); @(posedge mclk);
            end
        endtask
        reg [7:0] rv;
        task crd(input [1:0] a);
            begin
                @(posedge mclk); c_addr <= a; c_rw <= 1'b1; c_sel <= 1'b1;
                @(posedge mclk); @(posedge mclk); rv = f_dout; c_sel <= 1'b0;
                if (DBG && a != 3) $display("S8 dbg %0t: cpu read reg %0d = %02h (%b) data_lost=%b drq=%b ready=%b wp=%b t0=%b idx=%b drv=%b fdn=%b wpin=%b pres=%b%b", $time, a, rv, rv, fdc.data_lost, fdc.drq, fdc.floppy_ready, fdc.fd_writeprot, fdc.fd_track0, fdc.fd_index, fdc.floppy_drive, fdc.fdn, fdc.img_wp, fdc.fdn_present[0], fdc.fdn_present[1]);
                @(posedge mclk); @(posedge mclk);
            end
        endtask
        integer tmo;
        task wait_irq;
            begin
                tmo = 0;
                while (!f_irq && tmo < 6000000) begin @(posedge mclk); tmo = tmo + 1; end
                if (!f_irq) fail("controller: no interrupt");
            end
        endtask
        task wait_drq;
            begin
                tmo = 0;
                while (!f_drq && !f_irq && tmo < 6000000) begin @(posedge mclk); tmo = tmo + 1; end
                if (!f_drq) fail("controller: no data request");
            end
        endtask
        reg [7:0] sbuf [0:511];
        task seldrive(input integer d);
            begin f_drive = 2'b11; repeat (2) @(posedge mclk); f_drive = d ? 2'b01 : 2'b10; repeat (4) @(posedge mclk); end
        endtask
        task restore;
            begin cwr(0, 8'h0B); wait_irq; crd(0); end            // h = 1: no wait for six rotations (simulation time); the status read clears the interrupt
        endtask
        task seek(input integer t);
            begin cwr(3, t[7:0]); cwr(0, 8'h1B); wait_irq; crd(0); if (rv[4] || rv[3]) fail("seek: status error"); end
        endtask
        // read one sector into sbuf
        task fread(input integer side, input integer sec);
            integer n;
            begin
                f_side = ~side[0]; cwr(2, sec[7:0]); cwr(0, 8'h80);
                for (n = 0; n < 512; n = n + 1) begin
                    wait_drq; crd(3); sbuf[n] = rv;
                end
                wait_irq; crd(0);
                if (rv[4] || rv[3] || rv[2]) begin $display("S8 fdc read side %0d sec %0d: status %02h", side, sec, rv); fail("read sector: status error"); end
            end
        endtask
        task fwrite(input integer side, input integer sec);
            integer n;
            begin
                f_side = ~side[0]; cwr(2, sec[7:0]); cwr(0, 8'hA0);
                for (n = 0; n < 512; n = n + 1) begin
                    wait_drq; cwr(3, sbuf[n]);
                end
                wait_irq; crd(0);
                if (rv[6] || rv[4] || rv[3] || rv[2]) begin $display("S8 fdc write side %0d sec %0d: status %02h", side, sec, rv); fail("write sector: status error"); end
            end
        endtask

        integer rsp, rsz, nread = 0, nwritten = 0, nbad;
        integer lba_f;
        // geometry of the image in the slot: spt, sides (what the test knows, not what the server announced)
        task check_read(input integer d, input integer spt, input integer sides, input integer track, input integer side, input integer sec);
            integer i, o;
            begin
                lba_f = (spt * track * sides) + side * spt + sec - 1;
                seek(track);
                fread(side, sec);
                nread = nread + 1; nbad = 0;
                o = d * 1048576 + lba_f * 512;
                for (i = 0; i < 512; i = i + 1) if (sbuf[i] !== refimg[o + i]) nbad = nbad + 1;
                if (nbad) begin $display("S8 fdc read drive %0d track %0d side %0d sec %0d (lba %0d): %0d bytes differ", d, track, side, sec, lba_f, nbad); fail("fdc read data differs"); end
                else $display("S8 fdc   read  drive %0d trk %2d side %0d sec %2d -> lba %4d: 512 bytes ok", d, track, side, sec, lba_f);
            end
        endtask
        task check_write(input integer d, input integer spt, input integer sides, input integer track, input integer side, input integer sec);
            integer i, o, n0;
            begin
                lba_f = (spt * track * sides) + side * spt + sec - 1;
                for (i = 0; i < 512; i = i + 1) sbuf[i] = rnd(0);
                seek(track);
                n0 = obs_n;
                fwrite(side, sec);
                nwritten = nwritten + 1;
                o = d * 1048576 + lba_f * 512;
                for (i = 0; i < 512; i = i + 1) refimg[o + i] = sbuf[i];
                repeat (2000) @(posedge clk);
                nbad = 0;
                for (i = 0; i < 512; i = i + 1) if (mem[o + i] !== sbuf[i]) nbad = nbad + 1;
                if (nbad) begin $display("S8 fdc write drive %0d lba %0d: %0d bytes wrong in the DDR2 model", d, lba_f, nbad); fail("fdc write: DDR2 content differs"); end
                exp_push(d, lba_f);
                $display("S8 fdc   write drive %0d trk %2d side %0d sec %2d -> lba %4d: 512 bytes in the slot", d, track, side, sec, lba_f);
            end
        endtask
        task geom_check(input integer d, input integer want_size, input integer want_src);
            begin
                if (seen_size[d] !== want_size[31:0] || (d == 0 ? st_geo[1:0] : st_geo[3:2]) !== want_src[1:0]) begin
                    $display("S8 fdc drive %0d: announced %0d src %0d, expected %0d src %0d", d, seen_size[d], (d == 0 ? st_geo[1:0] : st_geo[3:2]), want_size, want_src);
                    fail("fdc scenario: announcement");
                end
            end
        endtask
        task finish_log(input [8*24-1:0] where);
            integer w;
            begin
                pop_en = 1'b1;
                w = 0; while (!dlog_empty && w < 100000) begin @(posedge cpu_clk); w = w + 1; end
                repeat (20) @(posedge cpu_clk);
                log_check(where);
            end
        endtask
        task slot_check(input integer d, input [8*24-1:0] where);
            integer i, bad;
            begin
                bad = 0;
                for (i = 0; i < 1048576; i = i + 1) if (mem[d*1048576 + i] !== refimg[d*1048576 + i]) bad = bad + 1;
                if (bad) begin $display("S8 fdc %0s: %0d bytes of slot %0d differ from the reference", where, bad, d); fail("slot differs"); end
            end
        endtask

        initial begin : main
            wait (!rst && !ui_rst);
            repeat (100) @(posedge clk);
            wait (f_rstn);
            repeat (10) @(posedge mclk);
            $display("S8 fdc: start (CLK_EN %0d kHz, clk8m_en every machine edge)", FCLK);
            // 1: 720 KB, 9 sectors, BPB (the commonest .st)
            if (ONLY == 0 || ONLY == 1) begin
                fill_disk(0, 737280); put_bpb(0, 512, 1440, 9, 2); app_ovr0 = 0; app_pres[0] = 1'b1; app_ro[0] = 1'b0;
                repeat (6) @(posedge clk); app_announce(0); geom_check(0, 737280, 2);
                seldrive(0);
                check_read(0, 9, 2, 0, 0, 1);       // the boot sector
                check_read(0, 9, 2, 0, 1, 9);       // last sector of the first cylinder, side 1
                check_read(0, 9, 2, 5, 1, 3);
                check_write(0, 9, 2, 3, 0, 5);
                check_read(0, 9, 2, 3, 0, 5);       // what was written comes back through the controller
                check_read(0, 9, 2, 3, 0, 6);       // the neighbour is untouched
                finish_log("720K");
                slot_check(0, "720K");
            end
            // 2: 800 KB, 10 sectors, BPB, in drive B:
            if (ONLY == 0 || ONLY == 2) begin
                fill_disk(1, 819200); put_bpb(1, 512, 1600, 10, 2); app_ovr1 = 0; app_pres[1] = 1'b1; app_ro[1] = 1'b0;
                repeat (6) @(posedge clk); app_announce(1); geom_check(1, 819200, 2);
                seldrive(1);
                check_read(1, 10, 2, 0, 0, 1);
                check_read(1, 10, 2, 7, 1, 10);
                check_write(1, 10, 2, 11, 1, 4);
                check_read(1, 10, 2, 11, 1, 4);
                finish_log("800K");
                slot_check(1, "800K");
            end
            // 3: 880 KB, 11 sectors; the last sector of the last track
            if (ONLY == 0 || ONLY == 3) begin
                fill_disk(0, 901120); put_bpb(0, 512, 1760, 11, 2); app_ovr0 = 0; app_pres[0] = 1'b1; app_ro[0] = 1'b0;
                repeat (6) @(posedge clk); app_announce(0); geom_check(0, 901120, 2);
                seldrive(0);
                check_read(0, 11, 2, 79, 1, 11);   // lba 1759
                check_write(0, 11, 2, 79, 1, 11);
                check_read(0, 11, 2, 79, 1, 11);
                finish_log("880K");
                slot_check(0, "880K");
            end
            // 4: no BPB: 720 KB assumed
            if (ONLY == 0 || ONLY == 4) begin
                fill_disk(0, 737280); app_ovr0 = 0; app_pres[0] = 1'b1;
                put_bpb(0, 0, 0, 0, 0);
                repeat (6) @(posedge clk); app_announce(0); geom_check(0, 737280, 3);
                seldrive(0);
                check_read(0, 9, 2, 2, 1, 4);
                finish_log("no BPB");
            end
            // 5: the application gives the size (800 KB) over a BPB that says 720 KB
            if (ONLY == 0 || ONLY == 5) begin
                fill_disk(0, 819200); put_bpb(0, 512, 1440, 9, 2); app_ovr0 = 819200; app_pres[0] = 1'b1;
                repeat (6) @(posedge clk); app_announce(0); geom_check(0, 819200, 1);
                seldrive(0);
                check_read(0, 10, 2, 3, 1, 10);    // lba 79 with 10 sectors a track
                finish_log("app size");
                slot_check(0, "app size");
            end
            // 6: single sided 360 KB-class? (80 tracks x 9, one side = 720 sectors, 368,640 bytes): the controller takes sps = 720 -> 9 spt, single sided
            if (ONLY == 0 || ONLY == 6) begin
                fill_disk(0, 368640); put_bpb(0, 512, 720, 9, 1); app_ovr0 = 0; app_pres[0] = 1'b1;
                repeat (6) @(posedge clk); app_announce(0); geom_check(0, 368640, 2);
                seldrive(0);
                check_read(0, 9, 1, 4, 0, 7);      // single sided: lba = 9 * track + sec - 1
                finish_log("single sided");
            end
            // 7: write protect: the slot's read-only flag is the controller's WP input (S9 wires img_wp into cfg_fdc_wp)
            if (ONLY == 0 || ONLY == 7) begin
                fill_disk(0, 737280); put_bpb(0, 512, 1440, 9, 2); app_ovr0 = 0; app_pres[0] = 1'b1; app_ro[0] = 1'b1;
                repeat (6) @(posedge clk); app_announce(0);
                if (img_wp[0] !== 1'b1) fail("img_wp not set for a read only disk");
                f_wp = {1'b0, img_wp[0]};
                seldrive(0);
                seek(2);
                begin : wp
                    integer d00, i;
                    d00 = st_drop;
                    for (i = 0; i < 512; i = i + 1) sbuf[i] = rnd(0);
                    // fdc1772 only reports WP in the status and still raises sd_wr: the server must drop that write
                    f_side = 1'b1; cwr(2, 8'd3); cwr(0, 8'hA0);
                    for (i = 0; i < 512; i = i + 1) begin wait_drq; cwr(3, sbuf[i]); end
                    wait_irq; crd(0);
                    if (!rv[6]) begin $display("S8 fdc: status %02h on a write to a write protected disk", rv); fail("no WP status"); end
                    repeat (2000) @(posedge clk);
                    if (st_drop !== d00 + 1) fail("a write to a read only slot was not counted as dropped (controller WP)");
                    // the server's own guard: the controller is told the disk is writable but the slot says read only
                    f_wp = 2'b00;
                    for (i = 0; i < 512; i = i + 1) sbuf[i] = rnd(0);
                    f_side = 1'b1; cwr(2, 8'd3); cwr(0, 8'hA0);
                    for (i = 0; i < 512; i = i + 1) begin wait_drq; cwr(3, sbuf[i]); end
                    wait_irq; crd(0);
                    repeat (2000) @(posedge clk);
                    if (st_drop !== d00 + 2) fail("a write to a read only slot was not counted as dropped (server guard)");
                end
                slot_check(0, "read only");
                finish_log("read only");
            end
            // 8: eject: the controller sees an empty drive
            if (ONLY == 0 || ONLY == 8) begin
                app_pres[0] = 1'b0; app_ro[0] = 1'b0; app_ovr0 = 0;
                repeat (6) @(posedge clk); app_announce(0);
                geom_check(0, 0, 0);
                if (fdc.fdn_present[0] !== 1'b0) fail("the controller still has a disk in drive A");
            end
            $display("S8 fdc: %0d sector reads, %0d sector writes through the controller, %0d dirty entries, e_ port %0d reads %0d writes", nread, nwritten, obs_n, ep_reads, ep_writes);
            if (stable_viol != 0) fail("img_size changed while img_mounted was up");
            if (errors == 0) $display("S8 fdc: PASS"); else $display("S8 fdc: FAIL (%0d)", errors);
            $finish;
        end
        initial begin
            #9000000000;
            $display("S8 fdc: TIMEOUT"); $display("S8 fdc: FAIL (timeout)"); $finish;
        end
    end endgenerate
endmodule
