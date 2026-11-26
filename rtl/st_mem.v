// S3: the Atari ST's memory (ST RAM, TOS, cartridge) in the DDR2 through the host's real-time port c_*, behind a line cache in
// block RAM and the whole-machine stall of st_ce. Adapted from cores/amiga1200/rtl/amiga_mem.v (written for this project): same
// cache, fill/prefetch machinery, command FIFO and DDR2 side; one request source instead of two; the timing of the ST bus.
//
// ---- What it replaces: the memory port of atarist_m65 #(.BRAM_MEM(2)) (bram_m65.v interface and timing, PLAN.md "S2 design")
// bram_m65 runs on clk_96, 12 cycles per 8 MHz bus cycle, t synchronised to mhz8_en1. At t = 0 it takes a RAM request (req, we,
// ds, din, 24-bit word addr) or, if there is none, a ROM fetch (rom_oe and rom_addr != the last address it took); read data goes
// into dout / rom_dout at t = 6. MEASURED in the S2 sim (probe, S3): t = 0 is one clk_96 clock = 1/3 of a machine cycle AFTER a
// machine edge (clk_32 rising edge); every mem_* signal changes only at machine edges (nothing at the falling edge), so the request it
// takes is what the machine's flops present after that edge A; dout / rom_dout change 1/3 cycle after machine edge A+2, i.e. the flops
// of the machine see the old data at edge A+2 and the new data at A+3, and the falling-edge flops (the shifter's shdout) see the new
// data at A+2.5. That is the "k, k+2, k+3" of the S2 text (k = A).
// Here the machine runs on a gated clock and this module on the UNGATED base clock `clk` (same MMCM output, one clock for Vivado).
// `m_edge` is the clock enable of the machine (st_ce.ce, the BUFGCE's CE): m_edge = 1 at a base edge means that edge is a machine
// edge. The machine's signals are only looked at in the base clock after a machine edge A (so they are what the flops present after A)
// and `clk_8_en` only at machine edges, so the module counts machine edges and never needs clk_96.
//      base edge a      machine edge A      the machine presents the request
//      base edge a+1    take                request registered, BRAMs read with the raw address (this clock: raw address -> BRAM)
//      clock (a+1, a+2) lookup              hit? comes from the BRAM output; it decides about the machine edge A+2
//      machine edge A+2 release             dout / rom_dout <= data, as a flop on the machine clock would see it
//
// ---- The hard rule (checked by an assertion in sim/s3/tb_st_mem.v, and by st_viol here)
//   dout / rom_dout change only at the base edge that IS machine edge A+2, never earlier, never later, and the machine edge A+2 is
//   never granted before the data are there: on a miss `hold` is raised in the clock in which st_ce decides about edge A+2
//   (hold is combinational from the BRAM output; ce = tick & ~hold drives the BUFGCE's CE, whose latch makes that glitch free), so the
//   clock enable is low before edge A+2. Not only before A+3: the shifter latches the data on a falling edge (A+2.5).
//   A hit (the BRAM output after base edge a+1, release at a+2 at the earliest) never holds.
//
// ---- Memory map (24-bit word addresses = byte address / 2, as bram_m65), DDR2 word address = BASE + offset
//   ST RAM    4 MB  $000000-$3FFFFF  word 0x000000-0x1FFFFF  -> BASE
//   TOS     256 KB  $E00000-$E3FFFF  word 0x700000-0x71FFFF  -> TOS_BASE
//   cartridge 128 KB $FA0000-$FBFFFF word 0x7D0000-0x7DFFFF  -> CART_BASE
//   Viking  256 KB  $C00000-$C3FFFF  word 0x600000-0x61FFFF  -> VIK_BASE (S14; region 3, RAM: written; gstmcu decodes it only with the card on)
//   anything else: reads give $FFFF, writes are dropped (as st_mem_model.v). Writes to TOS/cartridge are dropped too (ROM_WR = 0);
//   st_rowr counts them (st_mem_model.v would store them).
// Byte order in the DDR2: the word is stored big endian (byte 2w = high byte), so a file copied verbatim by the application is what
// the core sees. Word w of a 128-bit burst is bits [16w+15:16w] with the high byte in [16w+7:16w].
// Cache: 2048 lines of 8 words (16 bytes) = 32 KB, direct mapped, write-through, line index hashed with the bits above it,
// prefetch of the next line when a stream passes the middle of a line, critical word first on a miss.
`timescale 1ns / 1ps

// a small asynchronous FIFO (gray-coded pointers, registers as storage); a copy of the Amiga core's trx_afifo under another name,
// because one flat design has one module namespace (the host has its own trx_afifo)
module st_afifo #(
    parameter W  = 8,
    parameter AW = 3
) (
    input  wire         wclk,
    input  wire         wrst,
    input  wire         wr,
    input  wire [W-1:0] wdata,
    output wire         full,
    input  wire         rclk,
    input  wire         rrst,
    input  wire         rd,
    output wire [W-1:0] rdata,
    output wire         empty
);
    reg [W-1:0] mem [0:(1<<AW)-1];
    reg [AW:0] wptr = 0, rptr = 0;
    reg [AW:0] wg = 0, rg = 0;
    (* ASYNC_REG = "TRUE" *) reg [AW:0] rg_w0 = 0, rg_w1 = 0;
    (* ASYNC_REG = "TRUE" *) reg [AW:0] wg_r0 = 0, wg_r1 = 0;
    wire [AW:0] wnext = wptr + 1'b1;
    wire [AW:0] rnext = rptr + 1'b1;
    wire [AW:0] wnext_g = wnext ^ (wnext >> 1);
    wire [AW:0] rnext_g = rnext ^ (rnext >> 1);
    assign full  = (wg == {~rg_w1[AW:AW-1], rg_w1[AW-2:0]});
    assign empty = (rg == wg_r1);
    assign rdata = mem[rptr[AW-1:0]];
    always @(posedge wclk) begin
        rg_w0 <= rg; rg_w1 <= rg_w0;
        if (wrst) begin wptr <= 0; wg <= 0; end
        else if (wr && !full) begin
            mem[wptr[AW-1:0]] <= wdata;
            wptr <= wnext; wg <= wnext_g;
        end
    end
    always @(posedge rclk) begin
        wg_r0 <= wg; wg_r1 <= wg_r0;
        if (rrst) begin rptr <= 0; rg <= 0; end
        else if (rd && !empty) begin
            rptr <= rnext; rg <= rnext_g;
        end
    end
endmodule

module st_mem #(
    parameter [26:0] BASE      = 27'h0800000,     // DDR2 word address of ST RAM word 0 (byte 0x1000000: the core's window starts there)
    parameter [26:0] TOS_BASE  = 27'h0A00000,     // + 4 MB: TOS (256 KB, loaded to $E00000)
    parameter [26:0] CART_BASE = 27'h0A20000,     // + 256 KB: cartridge (128 KB, $FA0000)
    parameter [26:0] VIK_BASE  = 27'h0C80000,     // S14: Viking card RAM (256 KB, $C00000), window byte 0x900000 (after DF1)
    parameter        ROM_WR    = 0                // 1: writes to TOS / cartridge are stored (as st_mem_model.v)
) (
    input  wire        clk,                       // the ungated base clock
    input  wire        rst,
    input  wire        flush,                     // hold the cache empty (the machine is in reset / being loaded)
    input  wire        m_edge,                    // st_ce.ce: this base edge is a machine edge
    output wire        hold,                      // to st_ce: do not grant the next machine edge
    // the machine's memory port (atarist_m65 mem_*), values as seen by a flop on the machine clock
    input  wire        clk_8_en,                  // mem_clk_8_en (mhz8_en1)
    input  wire        req,
    input  wire        we,
    input  wire [1:0]  ds,                        // {high byte, low byte}, active high
    input  wire [23:0] addr,
    input  wire [15:0] din,
    output reg  [15:0] dout = 16'd0,
    input  wire        rom_oe,
    input  wire [23:0] rom_addr,
    output reg  [15:0] rom_dout = 16'd0,
    output wire        take_o,                    // a request / ROM fetch is taken at this base edge (for benches)
    output wire        quiet,                     // nothing under way (Freeze)
    output wire        ui_idle,                   // ui_clk: the DDR2 side is idle (S9: ikbd_rom_ld's st_idle)
    // DDR2 real-time port (ui_clk)
    input  wire        ui_clk,
    input  wire        ui_rst,
    output reg  [26:0] c_addr = 27'd0,
    output reg  [2:0]  c_cmd = 3'd0,
    output reg         c_en = 1'b0,
    input  wire        c_rdy,
    output reg  [127:0] c_wdf_data = 128'd0,
    output reg  [15:0] c_wdf_mask = 16'hFFFF,
    output reg         c_wdf_wren = 1'b0,
    input  wire        c_wdf_rdy,
    input  wire [127:0] c_rd_data,
    input  wire        c_rd_valid,
    // statistics (clk)
    output reg  [31:0] st_cycles = 32'd0,         // accesses taken (RAM requests + ROM fetches)
    output reg  [31:0] st_reads = 32'd0,
    output reg  [31:0] st_miss = 32'd0,
    output reg  [31:0] st_writes = 32'd0,
    output reg  [31:0] st_pf = 32'd0,
    output reg  [31:0] st_rowr = 32'd0,           // writes to TOS / cartridge (dropped unless ROM_WR)
    output reg  [31:0] st_stalled = 32'd0,        // accesses that raised hold at least once
    output reg  [31:0] st_hold_clk = 32'd0,       // base clocks with hold raised
    output reg  [31:0] st_viol = 32'd0,           // machine edge A+2 granted without the data (must stay 0)
    output reg  [31:0] st_age_max = 32'd0         // the longest time (base clocks) from take to answer
);
    localparam IW = 11;                           // 2048 lines of 16 bytes = 32 KB
    localparam TW = 1 + 20 - IW;                  // valid + the line bits above the index (line = 20 bits: region 2 + word offset 18)

    // ------------------------------------------------------------------ the bus cycle: phase and take
    // clk_8_en (mhz8_en1) is high for one machine cycle every 4. bram_m65 sees it rise and takes its request 1/3 cycle after the
    // NEXT machine edge: that edge is the A of the text above. So: A = the machine edge at which clk_8_en is first seen high (pre-edge);
    // u counts machine edges and wraps, A is also the edge with u = 3 before it.
    reg [1:0] u = 2'd0;
    reg       en_d = 1'b0;
    reg       a_d = 1'b0;                         // the base clock after a machine edge A
    wire      seen = clk_8_en & ~en_d;
    wire      isA  = m_edge & (seen | (u == 2'd3));
    always @(posedge clk) begin
        a_d <= isA;
        if (m_edge) begin
            en_d <= clk_8_en;
            u    <= seen ? 2'd0 : u + 2'd1;
        end
    end

    function [23:0] dec(input [23:0] a);          // {none, region(2), offset(21)}: region 0 RAM, 1 TOS, 2 cartridge, 3 Viking RAM
        begin
            if (a[23:21] == 3'b000)          dec = {1'b0, 2'b00, a[20:0]};
            else if (a[23:17] == 7'b0111000) dec = {1'b0, 2'b01, 4'b0000, a[16:0]};
            else if (a[23:16] == 8'h7D)      dec = {1'b0, 2'b10, 5'b00000, a[15:0]};
            else if (a[23:17] == 7'b0110000) dec = {1'b0, 2'b11, 4'b0000, a[16:0]};
            else                             dec = {1'b1, 23'd0};
        end
    endfunction
    // the line index is hashed with the bits above it, so bitplanes at power-of-two distances do not collide
    function [IW-1:0] hidx(input [19:0] line);
        reg [19:0] h, f;
        begin
            h = line >> IW;
            f = (h << 3) ^ (h >> (IW - 3));
            hidx = line[IW-1:0] ^ f[IW-1:0];
        end
    endfunction

    reg [23:0] addr_latch = 24'd0;                // the address of the last access taken (bram_m65: addr_latch)
    wire       rom_take = rom_oe & (addr_latch != rom_addr);
    wire       take_ram = a_d & req;
    wire       take_rom = a_d & ~req & rom_take;
    wire       take     = (take_ram | take_rom) & ~flush & ~rst;
    assign take_o = take;
    wire [23:0] ta      = req ? addr : rom_addr;
    wire [23:0] ta_dec  = dec(ta);
    wire        sel_new = a_d;                    // the BRAMs are read with the raw address at the take edge

    // ------------------------------------------------------------------ the request
    localparam S_IDLE = 2'd0, S_LOOK = 2'd1, S_RELOOK = 2'd2;
    reg [1:0]  st = S_IDLE;
    reg        act = 1'b0;                        // a request is taken and machine edge A+2 has not happened yet
    reg        ec = 1'b0;                         // machine edge A+1 has happened
    reg        rdy_r = 1'b0;                      // the answer is in stg (or the write is in the command FIFO)
    reg        r_we = 1'b0, r_rom = 1'b0, r_none = 1'b0;
    reg [22:0] r_lin = 23'd0;                     // {region(2), offset(21)}
    reg  [1:0] r_be = 2'b00;
    reg [15:0] r_din = 16'd0;
    reg [15:0] stg = 16'd0;                       // the answer, released into dout / rom_dout at machine edge A+2
    reg        pf_chk = 1'b0;                     // look at the next line (prefetch) in the clock after a hit
    reg        held_seen = 1'b0;

    wire       r_ro = (r_lin[22:21] == 2'b01) | (r_lin[22:21] == 2'b10);   // TOS, cartridge (S14: Viking RAM is RAM)
    wire [19:0] r_line = r_lin[22:3];
    wire [2:0]  r_w    = r_lin[2:0];

    // cache lookup: the BRAMs are read with the raw address at the take edge, with r_lin afterwards (the same line)
    wire [22:0]   idx_lin = sel_new ? ta_dec[22:0] : r_lin;
    wire [IW-1:0] idx     = hidx(idx_lin[22:3]);
    wire [19:0]   nxt_line = r_line + 20'd1;
    wire [IW-1:0] nxt_idx  = hidx(nxt_line);
    reg [TW-1:0] tag_a [0:(1<<IW)-1];
    reg [TW-1:0] tag_b [0:(1<<IW)-1];
    reg [TW-1:0] tag_q = 0, tag_nq = 0;
    wire [15:0] bank_q [0:7];
    reg  [7:0]  a_we_hi = 8'd0, a_we_lo = 8'd0;
    reg  [15:0] a_din = 16'd0;
    reg         b_we = 1'b0;
    reg [IW-1:0] b_idx = 0;
    reg [127:0] b_line = 128'd0;

    wire        hit = tag_q[TW-1] & (tag_q[TW-2:0] == r_line[19:IW]);
    wire [15:0] hit_word = bank_q[r_w];
    wire        nxt_cached = tag_nq[TW-1] & (tag_nq[TW-2:0] == nxt_line[19:IW]);
    // the line after the last one of a region is none
    wire        nxt_valid_addr = (r_lin[22:21] == 2'b00) ? (r_lin[20:3] != 18'h3FFFF) :
                                 (r_lin[22:21] == 2'b10) ? (r_lin[15:3] != 13'h1FFF) : (r_lin[16:3] != 14'h3FFF);   // TOS / Viking 17-bit, cartridge 16-bit

    // fill bookkeeping
    reg        fill_inflight = 1'b0;
    reg [19:0] fill_line = 20'd0;
    reg        fill_dirty = 1'b0;
    wire       dirty_now = fill_dirty | ((st == S_LOOK) & r_we & (fill_line == r_line));
    reg        ins1 = 1'b0, ins2 = 1'b0;
    reg [19:0] ins_line = 20'd0;
    reg        fill_pf = 1'b0;
    reg [15:0] crit = 16'd0;
    reg        crit_valid = 1'b0;
    reg [15:0] crit_q = 16'd0;
    wire       fill_done_tgl;
    (* ASYNC_REG = "TRUE" *) reg [2:0] fd_s = 3'b000;
    wire       fill_done = fd_s[2] ^ fd_s[1];
    reg        tw_en = 1'b0;
    reg [IW-1:0] tw_idx = 0;
    reg [TW-1:0] tw_val = 0;
    reg [IW:0]   fl_cnt = 0;

    // command FIFO clk -> ui_clk
    reg         cf_wr = 1'b0;
    reg  [42:0] cf_wdata = 43'd0;
    wire        cf_full;
    wire [42:0] cf_rdata;
    wire        cf_empty;
    reg         cf_rd = 1'b0;
    st_afifo #(.W(43), .AW(3)) cmdf (
        .wclk(clk), .wrst(rst), .wr(cf_wr), .wdata(cf_wdata), .full(cf_full),
        .rclk(ui_clk), .rrst(ui_rst), .rd(cf_rd), .rdata(cf_rdata), .empty(cf_empty));

    wire        u_idle;
    (* ASYNC_REG = "TRUE" *) reg [1:0] ui_idle_s = 2'b00;
    always @(posedge clk) ui_idle_s <= {ui_idle_s[0], u_idle};
    assign quiet = (st == S_IDLE) & ~act & ~pf_chk & ~fill_inflight & ~cf_wr & ui_idle_s[1];

    // ---- hold: the decision about machine edge A+2 (ec: A+1 has happened) is taken while the request is not answered.
    // ready_now: the answer is in stg, or it comes out of the BRAM / the fill in this very clock (cur_data), so a machine edge granted
    // now (A+2 if ec) can hand it over at once.
    wire ok_look   = r_none | (r_we ? ((r_ro & (ROM_WR == 0)) | ~cf_full) : hit);
    wire will_set  = ((st == S_LOOK) & ok_look) | ((st == S_RELOOK) & crit_valid);
    wire ready_now = rdy_r | will_set;
    wire [15:0] cur_data = r_none ? 16'hFFFF : (st == S_RELOOK) ? crit_q : hit_word;
    wire [15:0] rel_data = rdy_r ? stg : cur_data;
    wire        rel_now  = act & m_edge & ec;      // this base edge is machine edge A+2
    assign hold = act & ec & ~ready_now & ~flush & ~rst;

    // ---- BRAMs
    integer k;
    initial begin
        for (k = 0; k < (1<<IW); k = k + 1) begin tag_a[k] = 0; tag_b[k] = 0; end
    end
    always @(posedge clk) begin
        if (tw_en) begin tag_a[tw_idx] <= tw_val; tag_b[tw_idx] <= tw_val; end
        tag_q  <= tag_a[idx];
        tag_nq <= tag_b[nxt_idx];
    end
    genvar gi;
    generate for (gi = 0; gi < 8; gi = gi + 1) begin : bk
        reg [7:0] hi [0:(1<<IW)-1];
        reg [7:0] lo [0:(1<<IW)-1];
        reg [7:0] hq = 8'd0, lq = 8'd0;
        always @(posedge clk) begin
            // one address for read and write on this port: the write comes in the clock after LOOK, when idx is still r_lin's
            if (a_we_hi[gi]) hi[idx] <= a_din[15:8];
            if (a_we_lo[gi]) lo[idx] <= a_din[7:0];
            hq <= hi[idx];
            lq <= lo[idx];
        end
        assign bank_q[gi] = {hq, lq};
        // port B: the fill (ui_clk)
        always @(posedge ui_clk) if (b_we) begin
            hi[b_idx] <= b_line[16*gi + 8 +: 8];
            lo[b_idx] <= b_line[16*gi +: 8];
        end
    end endgenerate

    // ---- watchdog / statistics
    reg [31:0] age = 32'd0;
    always @(posedge clk) begin
        if (act & ~rdy_r) begin
            age <= age + 32'd1;
            if (age + 32'd1 > st_age_max) st_age_max <= age + 32'd1;
        end else age <= 32'd0;
        if (hold) st_hold_clk <= st_hold_clk + 32'd1;
    end

    // ---- the request machine
    always @(posedge clk) begin
        fd_s <= {fd_s[1:0], fill_done_tgl};
        ins1 <= 1'b0; ins2 <= ins1;
        tw_en <= 1'b0;
        a_we_hi <= 8'd0; a_we_lo <= 8'd0;
        cf_wr <= 1'b0;
        if (take) st_cycles <= st_cycles + 32'd1;

        // fill install (tag), also for a prefetch
        if (fill_done && fill_inflight) begin
            fill_inflight <= 1'b0;
            tw_en <= 1'b1; tw_idx <= hidx(fill_line);
            ins1 <= 1'b1; ins_line <= fill_line;
            tw_val <= dirty_now ? {TW{1'b0}} : {1'b1, fill_line[19:IW]};
            crit_q <= crit; crit_valid <= ~fill_pf & ~dirty_now;
        end

        if (flush || rst) begin
            // clear the tags one entry per clock
            st <= S_IDLE; act <= 1'b0; rdy_r <= 1'b0; pf_chk <= 1'b0; held_seen <= 1'b0;
            fill_inflight <= 1'b0;
            if (fl_cnt != (1<<IW)) begin
                fl_cnt <= fl_cnt + 1'b1;
                tw_en <= 1'b1; tw_idx <= fl_cnt[IW-1:0]; tw_val <= 0;
            end
        end else begin
            fl_cnt <= 0;
            if (hold) held_seen <= 1'b1;

            // machine edge A+1 of the request in hand (the release at A+2 is after the case below, it must win)
            if (act && m_edge && !ec) ec <= 1'b1;

            if (take) begin
                act <= 1'b1; ec <= m_edge; rdy_r <= 1'b0; st <= S_LOOK; held_seen <= 1'b0;   // the take edge itself can be machine edge A+1
                r_we <= req & we; r_rom <= ~req; r_none <= ta_dec[23]; r_lin <= ta_dec[22:0];
                r_be <= ds; r_din <= din;
                addr_latch <= ta;
                pf_chk <= 1'b0;
            end

            // prefetch the next line when a stream passes the middle of the line a hit just answered
            if (pf_chk && st == S_IDLE) begin
                pf_chk <= 1'b0;
                if (r_w[2] && !fill_inflight && !nxt_cached && nxt_valid_addr && !cf_full) begin
                    cf_wr <= 1'b1;
                    cf_wdata <= {2'b01, nxt_line, 3'd0, 16'd0, 2'b00};
                    fill_inflight <= 1'b1; fill_line <= nxt_line; fill_dirty <= 1'b0; fill_pf <= 1'b1;
                    tw_en <= 1'b1; tw_idx <= nxt_idx; tw_val <= 0;
                    st_pf <= st_pf + 32'd1;
                end
            end

            case (st)
            S_LOOK: begin
                if (r_none) begin
                    stg <= 16'hFFFF; rdy_r <= 1'b1; st <= S_IDLE;
                end else if (r_we) begin
                    if (r_ro && ROM_WR == 0) begin
                        rdy_r <= 1'b1; st <= S_IDLE; st_rowr <= st_rowr + 32'd1;
                    end else if (!cf_full) begin
                        // write-through: the command goes to the DDR2, the cached copy is updated on a hit
                        cf_wr <= 1'b1;
                        cf_wdata <= {2'b00, r_line, r_w, r_din, r_be};
                        st_writes <= st_writes + 32'd1;
                        if (hit) begin
                            a_din <= r_din;
                            a_we_hi[r_w] <= r_be[1]; a_we_lo[r_w] <= r_be[0];
                        end
                        if (fill_inflight && fill_line == r_line) fill_dirty <= 1'b1;
                        // the install of a line takes three clocks to show in the lookup: a write that looks the line up in the
                        // clocks after the fill finds no tag, so it does not update the cached copy, and its DDR2 command comes
                        // after the fill's read, so the copy that gets installed is the old one. That write invalidates the line.
                        if ((ins1 || ins2) && ins_line == r_line) begin
                            tw_en <= 1'b1; tw_idx <= hidx(r_line); tw_val <= 0;
                        end
                        rdy_r <= 1'b1; st <= S_IDLE;
                    end
                end else begin
                    if (hit) begin
                        stg <= hit_word; rdy_r <= 1'b1; st <= S_IDLE; pf_chk <= 1'b1;
                        st_reads <= st_reads + 32'd1;
                    end else if (!fill_inflight && !cf_full) begin
                        // miss: fetch the line, wait for it
                        cf_wr <= 1'b1;
                        cf_wdata <= {2'b01, r_line, r_w, 16'd0, 2'b00};
                        fill_inflight <= 1'b1; fill_line <= r_line; fill_dirty <= 1'b0; fill_pf <= 1'b0; crit_valid <= 1'b0;
                        tw_en <= 1'b1; tw_idx <= hidx(r_line); tw_val <= 0;
                        st_miss <= st_miss + 32'd1;
                        st <= S_RELOOK;
                    end
                    // else a fill (a prefetch) is in flight: look again next clock
                end
            end
            S_RELOOK: begin
                // the fill came in: answer with its wanted word at once; or, if a write hit the line meanwhile or a prefetch
                // was what came, look again
                if (crit_valid) begin
                    crit_valid <= 1'b0;
                    stg <= crit_q; rdy_r <= 1'b1; st <= S_IDLE;
                    st_reads <= st_reads + 32'd1;
                end else if (!fill_inflight && !tw_en) st <= S_LOOK;
            end
            default: ;                             // S_IDLE: a take (above) starts the request
            endcase

            // machine edge A+2: hand the data over (after the case: rdy_r / act must end up 0)
            if (rel_now) begin
                if (!ready_now) st_viol <= st_viol + 32'd1;
                if (!r_we) begin
                    if (r_rom) rom_dout <= rel_data; else dout <= rel_data;
                end
                act <= 1'b0; rdy_r <= 1'b0;
                if (held_seen) st_stalled <= st_stalled + 32'd1;
                held_seen <= 1'b0;
            end
        end
    end

    // ------------------------------------------------------------------ ui_clk side
    reg  [2:0]  us = 3'd0;
    localparam U_IDLE = 3'd0, U_ISSUE = 3'd1, U_WAITR = 3'd2;
    reg  [42:0] u_cmd = 43'd0;
    reg         fill_tgl = 1'b0;
    assign fill_done_tgl = fill_tgl;
    assign u_idle = (us == U_IDLE) & cf_empty & ~c_en & ~c_wdf_wren & ~cf_rd;
    assign ui_idle = u_idle;

    // DDR2 line -> ST words: word w = {byte 2w, byte 2w+1}
    function [127:0] swap_line(input [127:0] x);
        integer j;
        begin for (j = 0; j < 8; j = j + 1) swap_line[16*j +: 16] = {x[16*j +: 8], x[16*j + 8 +: 8]}; end
    endfunction

    wire [1:0]  u_kind = u_cmd[42:41];
    wire [19:0] u_line = u_cmd[40:21];
    wire [2:0]  u_w    = u_cmd[20:18];
    wire [15:0] u_data = u_cmd[17:2];
    wire [1:0]  u_be   = u_cmd[1:0];

    always @(posedge ui_clk) begin
        cf_rd <= 1'b0;
        b_we <= 1'b0;
        if (ui_rst) begin
            us <= U_IDLE; c_en <= 1'b0; c_wdf_wren <= 1'b0;
        end else case (us)
        U_IDLE: if (!cf_empty && !cf_rd) begin
            u_cmd <= cf_rdata; cf_rd <= 1'b1; us <= U_ISSUE;
        end
        U_ISSUE: begin
            c_en <= 1'b1;
            c_addr <= (u_line[19:18] == 2'b00) ? (BASE      + {6'd0, u_line[17:0], 3'd0}) :
                      (u_line[19:18] == 2'b01) ? (TOS_BASE  + {10'd0, u_line[13:0], 3'd0}) :
                      (u_line[19:18] == 2'b10) ? (CART_BASE + {11'd0, u_line[12:0], 3'd0}) :
                                                 (VIK_BASE  + {10'd0, u_line[13:0], 3'd0});
            if (u_kind == 2'b00) begin
                c_cmd <= 3'b000;
                c_wdf_wren <= 1'b1;
                c_wdf_data <= {8{u_data[7:0], u_data[15:8]}};
                c_wdf_mask <= 16'hFFFF & ~(({14'd0, u_be[0], u_be[1]}) << {u_w, 1'b0});
            end else begin
                c_cmd <= 3'b001;
                c_wdf_wren <= 1'b0;
            end
            if (c_en && c_rdy) begin
                c_en <= 1'b0; c_wdf_wren <= 1'b0;
                if (u_kind == 2'b00) us <= U_IDLE;
                else begin b_idx <= hidx(u_line); us <= U_WAITR; end
            end
        end
        U_WAITR: if (c_rd_valid) begin
            b_line <= swap_line(c_rd_data);
            crit <= swap_line(c_rd_data) >> (16 * u_w);
            b_we <= 1'b1;
            fill_tgl <= ~fill_tgl;
            us <= U_IDLE;
        end
        default: us <= U_IDLE;
        endcase
    end
endmodule
