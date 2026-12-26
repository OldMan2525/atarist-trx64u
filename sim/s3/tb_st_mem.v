// S3 bench: st_mem + st_ce + a behavioural DDR2 (mig_ui_model from the TRX tree, random ready, fixed + random latency, frame-writer
// bursts that hold the port) against a reference array. The "machine" is a model of the ST's bus cycle on the gated clock, with the
// timing measured in the S2 sim (see st_mem.v):
//   - it counts machine edges (base edges with ce = 1), 4 per bus cycle. At edge A (mp = 3 before it) it presents the request of the
//     bus cycle and drops clk_8_en (which it raised after the edge before); the flops of the machine would see the old dout at edge
//     A+2 (mp = 1) and the new one at A+3 (mp = 2); a falling-edge flop at A+2.5 sees the new one too;
//   - st_mem takes the request in the base clock after A, reads the cache, and must change dout / rom_dout exactly at the base
//     edge that is machine edge A+2, with the clock enable low before it on a miss.
// Accesses are random RAM reads/writes (uniform, hot set, video-like streams, write-heavy small area, power-of-two strides, region
// borders), ROM fetches (TOS, cartridge, other regions) and writes to TOS (dropped), NACC in total (RAM requests + ROM fetches).
// Assertions (counted, printed, must all be 0):
//   early   dout / rom_dout differ from the old value at machine edge A+2 (they changed before A+2)
//   data    dout / rom_dout differ from the reference at an edge from A+3 on
//   offedge dout / rom_dout changed at a base edge that was not machine edge A+2
//   noready machine edge A+2 granted while the data were not there (the clock enable did not drop before it)
//   viol    st_mem's own st_viol, and st_cycles != the accesses the bench issued
// NOHOLD=1 (negative control): st_ce ignores hold; the assertions MUST fire.
// Reports: hits, misses, stalled accesses, stall fraction (blocked base clocks, in machine clocks, over machine time: the figure of
// S2 run d = 3.9 %) and the largest lag of the machine behind real time (S2 run d = 2.6 ms). In this bench they describe RANDOM cold
// traffic (25 % misses), not the EmuTOS mix: the stall budget is judged on the S2 sim's real traffic, not here.
`timescale 1ns/1ps
module tb_st_mem;
    parameter NACC       = 1000000;
    parameter RD_LAT     = 8;          // ui_clk cycles of the DDR2 model
    parameter MISS_LAT   = 4;
    parameter STALL_PCT  = 3;          // the DDR2 model's random not-ready
    parameter BURST_P10K = 30;         // frame-writer burst starts: per 10,000 ui clocks, while none runs
    parameter BURST_MAX  = 48;         // ui clocks a burst holds the port (1..BURST_MAX)
    parameter SEED       = 1;
    parameter NOHOLD     = 0;
    parameter [31:0] FTW = 32'd4052848999;      // 32.083333 / 34 MHz
    parameter real   F_BASE = 34.0;
    parameter real   F_ST   = 32.083333;

    localparam [26:0] BASE = 27'h0000000, TOS_BASE = 27'h0200000, CART_BASE = 27'h0220000, VIK_BASE = 27'h0240000;   // small DDR2 model: 8 MB (S14: Viking RAM)

    reg clk = 0, ui_clk = 0;
    always #14.706 clk = ~clk;          // 34 MHz
    always #6.667 ui_clk = ~ui_clk;     // 75 MHz
    reg rst = 1, flush = 1;
    integer cyc = 0;
    always @(posedge clk) begin cyc <= cyc + 1; if (cyc == 10) rst <= 0; if (cyc == 2500) flush <= 0; end

    // ---------------------------------------------------------------- DUT
    wire        ce, hold;               // ce is combinational: the BUFGCE's CE
    wire [31:0] ce_edges, ce_blocked, ce_lost;
    wire [17:0] ce_lag_max, ce_lag;
    st_ce #(.FTW(FTW)) cegen (.clk(clk), .rst(rst), .hold(NOHOLD ? 1'b0 : hold), .freeze(1'b0), .stall(1'b0), .ce(ce),
        .st_edges(ce_edges), .st_blocked(ce_blocked), .st_lost(ce_lost), .st_lag_max(ce_lag_max), .lag(ce_lag));

    reg        m_en = 0, m_req = 0, m_we = 0, m_rom_oe = 0;
    reg  [1:0] m_ds = 0;
    reg [23:0] m_addr = 0, m_rom_addr = 0;
    reg [15:0] m_din = 0;
    wire [15:0] dout, rom_dout;
    wire        take_o, quiet;

    wire ui_rst, calib;
    wire [26:0] c_addr; wire [2:0] c_cmd; wire c_en; wire [127:0] c_wdf_data; wire [15:0] c_wdf_mask; wire c_wdf_wren;
    wire [127:0] app_rd_data; wire app_rd_valid, app_rdy, app_wdf_rdy;
    wire [31:0] s_cycles, s_reads, s_miss, s_writes, s_pf, s_rowr, s_stalled, s_hold_clk, s_viol, s_age_max;

    // the frame writer: bursts that hold the port (the real-time port is served before it, but a burst under way is finished)
    reg [31:0] bs = 32'h1234567;
    reg        burst = 0; integer burst_n = 0;
    always @(posedge ui_clk) begin
        bs <= {bs[30:0], bs[31] ^ bs[21] ^ bs[1] ^ bs[0]};
        if (burst) begin if (burst_n <= 1) burst <= 0; burst_n <= burst_n - 1; end
        else if ((bs[13:0] % 10000) < BURST_P10K) begin burst <= 1; burst_n <= 1 + (bs[27:16] % BURST_MAX); end
    end
    wire c_is_rd = (c_cmd == 3'b001);
    mig_ui_model #(.MEM_WORDS(1 << 19), .RD_LAT(RD_LAT), .MISS(MISS_LAT), .STALL_PCT(STALL_PCT), .CALIB(100)) ddr (
        .ui_clk(ui_clk), .ui_rst(ui_rst), .calib_done(calib),
        .app_addr(c_addr), .app_cmd(c_cmd), .app_en(c_en & ~burst & (c_is_rd | app_wdf_rdy)), .app_rdy(app_rdy),
        .app_wdf_data(c_wdf_data), .app_wdf_mask(c_wdf_mask), .app_wdf_wren(c_wdf_wren & app_rdy & ~burst),
        .app_wdf_rdy(app_wdf_rdy), .app_rd_data(app_rd_data), .app_rd_data_valid(app_rd_valid));
    wire c_rdy = app_rdy & ~burst & (c_is_rd | app_wdf_rdy);

    st_mem #(.BASE(BASE), .TOS_BASE(TOS_BASE), .CART_BASE(CART_BASE), .VIK_BASE(VIK_BASE)) dut (
        .clk(clk), .rst(rst), .flush(flush), .m_edge(ce), .hold(hold),
        .clk_8_en(m_en), .req(m_req), .we(m_we), .ds(m_ds), .addr(m_addr), .din(m_din), .dout(dout),
        .rom_oe(m_rom_oe), .rom_addr(m_rom_addr), .rom_dout(rom_dout), .take_o(take_o), .quiet(quiet),
        .ui_clk(ui_clk), .ui_rst(ui_rst | ~calib), .c_addr(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_rdy),
        .c_wdf_data(c_wdf_data), .c_wdf_mask(c_wdf_mask), .c_wdf_wren(c_wdf_wren), .c_wdf_rdy(app_wdf_rdy),
        .c_rd_data(app_rd_data), .c_rd_valid(app_rd_valid),
        .st_cycles(s_cycles), .st_reads(s_reads), .st_miss(s_miss), .st_writes(s_writes), .st_pf(s_pf), .st_rowr(s_rowr),
        .st_stalled(s_stalled), .st_hold_clk(s_hold_clk), .st_viol(s_viol), .st_age_max(s_age_max));

    // ---------------------------------------------------------------- reference memory
    reg [15:0] ref_ram  [0:2097151];
    reg [15:0] ref_tos  [0:131071];
    reg [15:0] ref_cart [0:65535];
    reg [15:0] ref_vik  [0:131071];
    function [15:0] pat(input [1:0] rg, input [20:0] off);
        reg [31:0] x;
        begin
            x = ({11'd0, rg, off} + 32'd12345) * 32'h9E3779B1;
            pat = x[31:16] ^ x[15:0] ^ {off[7:0], off[15:8]};
        end
    endfunction
    integer i;
    reg [15:0] pv;
    initial begin
        for (i = 0; i < 2097152; i = i + 1) begin
            pv = pat(2'd0, i[20:0]); ref_ram[i] = pv;
            ddr.mem[(BASE + i) >> 3][16 * ((BASE + i) & 7) +: 16] = {pv[7:0], pv[15:8]};
        end
        for (i = 0; i < 131072; i = i + 1) begin
            pv = pat(2'd1, i[20:0]); ref_tos[i] = pv;
            ddr.mem[(TOS_BASE + i) >> 3][16 * ((TOS_BASE + i) & 7) +: 16] = {pv[7:0], pv[15:8]};
        end
        for (i = 0; i < 131072; i = i + 1) begin
            pv = pat(2'd3, i[20:0]); ref_vik[i] = pv;
            ddr.mem[(VIK_BASE + i) >> 3][16 * ((VIK_BASE + i) & 7) +: 16] = {pv[7:0], pv[15:8]};
        end
        for (i = 0; i < 65536; i = i + 1) begin
            pv = pat(2'd2, i[20:0]); ref_cart[i] = pv;
            ddr.mem[(CART_BASE + i) >> 3][16 * ((CART_BASE + i) & 7) +: 16] = {pv[7:0], pv[15:8]};
        end
    end
    function [15:0] rd_ref(input [23:0] a);
        begin
            if (a[23:21] == 3'b000)          rd_ref = ref_ram[a[20:0]];
            else if (a[23:17] == 7'b0111000) rd_ref = ref_tos[a[16:0]];
            else if (a[23:16] == 8'h7D)      rd_ref = ref_cart[a[15:0]];
            else if (a[23:17] == 7'b0110000) rd_ref = ref_vik[a[16:0]];
            else                             rd_ref = 16'hFFFF;
        end
    endfunction

    // ---------------------------------------------------------------- random numbers (the same in every simulator)
    reg [31:0] rs = SEED * 32'h2545F491 + 32'h1;
    task rnd; begin rs = rs ^ (rs << 13); rs = rs ^ (rs >> 17); rs = rs ^ (rs << 5); end endtask

    // ---------------------------------------------------------------- the machine
    integer mode = 0, mode_left = 0, n_issued = 0, n_ram = 0, n_rd = 0, n_wr = 0, n_rom = 0, n_none = 0, n_rowr = 0, n_skip = 0;
    reg [20:0] hot_base = 0, small_base = 0, sbase = 0, stride = 0;
    reg [20:0] sp0 = 0, sp1 = 0, sp2 = 0;
    integer    rr = 0;
    reg [23:0] lat = 0;                  // the address of the last access taken (bram_m65: addr_latch)
    reg [23:0] ga;
    reg        gw;
    reg [1:0]  mp = 0;
    reg [15:0] exp_dout = 0, exp_rom = 0, nx_dout = 0, nx_rom = 0;
    reg        nx_d = 0, nx_r = 0;
    integer e_early = 0, e_data = 0, e_off = 0, e_noready = 0, e_cnt = 0;
    reg        run = 0, done = 0;
    reg [15:0] dout_q = 0, rom_q = 0;
    reg        pce = 0; reg [1:0] pmp = 0;
    reg [15:0] wv;

    task gen_req;   // address and direction of the next RAM access, by mode
        begin
            gw = 0;
            case (mode)
            0: begin rnd; ga = {3'b000, rs[20:0]}; rnd; gw = (rs[7:0] < 77); end
            1: begin rnd; ga = {3'b000, hot_base + {9'd0, rs[11:0]}}; rnd; gw = (rs[7:0] < 90); end
            2: begin
                rr = (rr + 1) % 3;
                case (rr)
                0: begin ga = {3'b000, sp0}; sp0 = sp0 + 21'd1; end
                1: begin ga = {3'b000, sp1}; sp1 = sp1 + 21'd1 + (rs[3] ? 21'd1 : 21'd0); end
                default: begin ga = {3'b000, sp2}; sp2 = sp2 + 21'd1; end
                endcase
                rnd; if (rs[9:0] == 10'd7) sp0 = rs[30:10]; if (rs[9:0] == 10'd9) sp1 = rs[30:10]; if (rs[9:0] == 10'd11) sp2 = rs[30:10];
                gw = (rs[19:12] < 20);
            end
            3: begin rnd; ga = {3'b000, small_base + {13'd0, rs[7:0]}}; rnd; gw = (rs[7:0] < 150); end
            4: begin
                rnd; ga = {3'b000, sbase + (stride * {19'd0, rs[1:0]})};
                if (rs[5:2] == 4'd0) sbase = sbase + 21'd1;
                gw = (rs[15:8] < 40);
            end
            default: begin       // region borders, ROM / cartridge / unmapped addresses on the RAM port
                rnd;
                case (rs[2:0])
                0: ga = {3'b000, 21'h1FFFF8 + {18'd0, rs[5:3]}};            // the end of the RAM
                1: ga = {7'b0111000, rs[19:3]};                              // TOS
                2: ga = {8'h7D, rs[18:3]};                                   // cartridge
                3: ga = {4'hA, rs[23:4]};                                    // nothing there
                4: ga = {7'b0111000, 17'h1FFF8 + {14'd0, rs[5:3]}};         // the end of the TOS
                5: ga = {8'h7D, 16'hFFF8 + {13'd0, rs[5:3]}};               // the end of the cartridge
                6: ga = {3'b000, rs[23:3]};
                default: ga = rs[6] ? {7'b0110000, rs[23:7]} : {3'b001, rs[23:3]};   // S14: Viking RAM $C00000 / $400000.. nothing
                endcase
                rnd; gw = (rs[7:0] < 100);
            end
            endcase
        end
    endtask

    reg [31:0] rv;
    reg        iss_req, iss_rom;
    always @(posedge clk) begin
        pce <= ce; pmp <= mp; dout_q <= dout; rom_q <= rom_dout;
        // a change of dout / rom_dout is only allowed at the base edge that was machine edge A+2 (mp = 1 before it)
        if (cyc > 2600 && (dout !== dout_q || rom_dout !== rom_q) && !(pce && pmp == 2'd1)) begin
            e_off = e_off + 1;
            if (e_off < 5) $display("ASSERT offedge @%0t: dout %h->%h rom %h->%h (ce %b mp %0d)", $time, dout_q, dout, rom_q, rom_dout, pce, pmp);
        end
        if (ce) begin
            if (cyc > 2600) begin
                // the machine edge A+2 granted without the data
                if (dut.rel_now && !dut.ready_now) begin
                    e_noready = e_noready + 1;
                    if (e_noready < 5) $display("ASSERT noready @%0t: machine edge A+2 granted, no data (miss %0d)", $time, s_miss);
                end
                if (mp == 2'd1) begin
                    if (dout !== exp_dout || rom_dout !== exp_rom) begin
                        e_early = e_early + 1;
                        if (e_early < 5) $display("ASSERT early @%0t: dout %h (%h) rom %h (%h) before edge A+2 is over", $time, dout, exp_dout, rom_dout, exp_rom);
                    end
                    if (nx_d) begin exp_dout <= nx_dout; nx_d <= 0; end
                    if (nx_r) begin exp_rom  <= nx_rom;  nx_r <= 0; end
                end else if (dout !== exp_dout || rom_dout !== exp_rom) begin
                    e_data = e_data + 1;
                    if (e_data < 5) $display("ASSERT data @%0t mp %0d: dout %h want %h, rom %h want %h", $time, mp, dout, exp_dout, rom_dout, exp_rom);
                end
            end
            m_en <= (mp == 2'd2);
            mp <= mp + 2'd1;
            if (mp == 2'd3 && run && !done) begin
                // this edge is A: the machine presents the bus cycle's signals (flop outputs, valid after the edge)
                if (mode_left == 0) begin
                    rnd; mode = (rs[10:8] % 6); mode_left = 2000 + (rs[27:12] % 6000);
                    rnd; hot_base = {rs[20:12], 12'd0};
                    rnd; small_base = rs[20:0] & 21'h1FFF00;
                    rnd; sbase = rs[20:0] & 21'h1F0000; stride = (rs[27:24] % 3 == 0) ? 21'h2000 : ((rs[27:24] % 3 == 1) ? 21'h4000 : 21'h10000);
                    rnd; sp0 = rs[20:0]; sp1 = rs[30:10]; rnd; sp2 = rs[20:0];
                end
                mode_left = mode_left - 1;
                rnd; rv = rs;
                iss_req = (rv[7:0] < 145);
                m_req <= iss_req;
                // a ROM fetch address: mostly the next word of the TOS, jumps, now and then the same address again
                rnd;
                if (rs[7:0] < 12) m_rom_addr <= {7'b0111000, rs[26:10]};
                else if (rs[7:0] < 14) m_rom_addr <= {8'h7D, rs[25:10]};
                else if (rs[7:0] < 15) m_rom_addr <= {4'hB, rs[25:6]};
                else if (rs[7:0] < 60) m_rom_addr <= m_rom_addr;
                else m_rom_addr <= m_rom_addr + 24'd1;
                m_rom_oe <= (rs[15:8] < 200);
                iss_rom = 0;
                if (iss_req) begin
                    gen_req;
                    m_addr <= ga; m_we <= gw;
                    rnd; m_din <= rs[15:0];
                    m_ds <= (rs[17:16] == 2'd0) ? ((rs[19:18] == 2'd0) ? 2'b00 : rs[19:18]) : 2'b11;
                    n_ram = n_ram + 1;
                end else begin
                    m_we <= 0;
                end
            end
            if (mp == 2'd0) begin
                // this edge is A+1: the DUT has taken (or takes now) what the machine presented at A. Work out what it must answer.
                if (m_req) begin
                    n_issued = n_issued + 1;
                    lat = m_addr;
                    if (m_we) begin
                        n_wr = n_wr + 1;
                        wv = m_din;
                        if (m_addr[23:21] == 3'b000) begin
                            if (m_ds[1]) ref_ram[m_addr[20:0]][15:8] = m_din[15:8];
                            if (m_ds[0]) ref_ram[m_addr[20:0]][7:0]  = m_din[7:0];
                        end else if (m_addr[23:17] == 7'b0110000) begin             // S14: Viking RAM is written
                            if (m_ds[1]) ref_vik[m_addr[16:0]][15:8] = m_din[15:8];
                            if (m_ds[0]) ref_vik[m_addr[16:0]][7:0]  = m_din[7:0];
                        end else if (m_addr[23:17] == 7'b0111000 || m_addr[23:16] == 8'h7D) n_rowr = n_rowr + 1;   // dropped
                    end else begin
                        n_rd = n_rd + 1;
                        nx_dout <= rd_ref(m_addr); nx_d <= 1;
                        if (rd_ref(m_addr) == 16'hFFFF && !(m_addr[23:21] == 3'b000)) n_none = n_none + 1;
                    end
                end else if (m_rom_oe && lat != m_rom_addr) begin
                    n_issued = n_issued + 1; n_rom = n_rom + 1;
                    lat = m_rom_addr;
                    nx_rom <= rd_ref(m_rom_addr); nx_r <= 1;
                end else if (m_rom_oe) n_skip = n_skip + 1;
                if (n_issued >= NACC) done <= 1;
            end
        end
        if (cyc == 2700) run <= 1;
    end

    // ---------------------------------------------------------------- end
    integer last_n = 0, stuck = 0;
    reg fin = 0;
    always @(posedge clk) if (cyc > 2700 && !fin) begin
        if (cyc % 100000 == 0) begin
            if (n_issued == last_n) stuck = stuck + 1; else stuck = 0;
            last_n = n_issued;
        end
        if (stuck > 3) begin $display("FAIL: no progress (n=%0d)", n_issued); $finish; end
        if (done && mp == 2'd1 && ce) begin
            fin = 1;
            report;
        end
    end
    task report;
        real sf_m, sf_r, lag_us, hit_pct;
        integer bad;
        begin
            repeat (3) @(posedge clk);
            sf_m = 100.0 * ($itor(ce_blocked) * F_ST / F_BASE) / $itor(ce_edges);
            sf_r = 100.0 * $itor(ce_blocked) / $itor(cyc);
            lag_us = $itor(ce_lag_max) / F_ST;
            hit_pct = 100.0 * (1.0 - $itor(s_miss) / $itor(s_reads + 1));
            $display("S3 bench: %0d accesses (RAM reads %0d, writes %0d, ROM fetches %0d, ROM fetches skipped %0d, unmapped reads %0d, ROM writes dropped %0d)",
                     n_issued, n_rd, n_wr, n_rom, n_skip, n_none, n_rowr);
            $display("S3 bench: cache reads %0d, misses %0d (hit %0.1f %%), prefetches %0d, writes %0d, DDR2 RD_LAT %0d, bursts up to %0d ui clk, seed %0d",
                     s_reads, s_miss, hit_pct, s_pf, s_writes, RD_LAT, BURST_MAX, SEED);
            $display("S3 stall: %0d of %0d accesses stalled (%0.2f %%), hold %0d base clk, blocked %0d base clk = %0.2f %% of machine time (%0.2f %% of real time)",
                     s_stalled, s_cycles, 100.0 * $itor(s_stalled) / $itor(s_cycles), s_hold_clk, ce_blocked, sf_m, sf_r);
            $display("S3 lag: largest %0d machine clocks = %0.1f us (S2 run d: 2600 us), ticks lost %0d, longest answer %0d base clk",
                     ce_lag_max, lag_us, ce_lost, s_age_max);
            $display("S3 assert: early %0d, data %0d, offedge %0d, noready %0d, st_viol %0d, st_cycles %0d vs issued %0d, ROM writes seen %0d vs %0d",
                     e_early, e_data, e_off, e_noready, s_viol, s_cycles, n_issued, s_rowr, n_rowr);
            bad = e_early + e_data + e_off + e_noready + s_viol + ((s_cycles != n_issued) ? 1 : 0) + ((s_rowr != n_rowr) ? 1 : 0);
            if (NOHOLD) begin
                if (bad != 0) $display("CONTROL OK: without hold the assertions fire (%0d)", bad);
                else          $display("CONTROL FAIL: no assertion fired without hold");
            end else begin
                // ticks lost = the stall time of this random cold traffic exceeds what the NCO can catch up: information, not a failure
                if (bad == 0) $display("PASS");
                else          $display("FAIL (%0d assertion hits)", bad);
            end
            $finish;
        end
    endtask
    initial begin
        #1;
        if (SEED == 0) $display("seed 0");
    end
endmodule
