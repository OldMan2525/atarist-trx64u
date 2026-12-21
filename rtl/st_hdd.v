// S17: the ACSI hard disk server of the Atari ST core: two hard disks (ACSI targets 0 and 1, MegaST acsi_ctrl.sv) served sector by sector by the
// application's sector-server media kind (coreapp/src/sectors.cc, host 0.3.5: the Amiga's HD0..HD2). Nothing of an image is held in memory: for
// every sector the core posts a request in a mailbox (unit, read/write, LBA) and the application moves 512 bytes between the image file and a staging
// sector in the core's DDR2 window. Written for this project.
//
// ---- acsi_ctrl's side (read from MegaST acsi_ctrl.sv, ref/s17): the MiSTer "SD" block interface, as fdc1772's (st_fdd.v has the details)
//   * request `sd_rd[t]` / `sd_wr[t]` held until it sees `sd_ack[t]` high; the transfer ends when `sd_ack[t]` falls. `sd_lba` = 512-byte sector.
//   * Read: the server writes word `sd_buff_addr` with `sd_buff_wr` while an ack is high (acsi_ctrl: `if (sd_buff_wr & |sd_ack)`).
//     Write: acsi_ctrl puts word `sd_buff_addr` on `sd_buff_din` one clock after the address (registered RAM read).
//     Word w = {byte 2w+1, byte 2w}: the byte order of the file = bits [16w+15:16w] of a 128-bit DDR2 burst, nothing to swap.
//   * `img_mounted[t]` (level): acsi_ctrl takes blocks = img_size[31:9] (and img_readonly) while it is high: size 0 = no disk.
//     `img_size`, `img_readonly` and the sector buffer signals (`sd_buff_addr/dout/wr`) are SHARED with fdc1772 in atarist_m65: st_core muxes
//     them: img_size = this module's while `size_sel` is high, sd_buff_* = this module's while one of its acks is high.
//
// ---- The application's side (st_regs: 180+8u MOUNT b0 / +4..7 SIZE bytes LE, 1A0 MBOX_STATUS, 1A4-1A7 MBOX_LBA, 1A8 MBOX_DONE)
//   * MOUNT write: `mount_tgl[u]` toggles; this module announces unit u (img_size = SIZE if present else 0, img_mounted pulse).
//   * A request: `req_*` set, then `req_tgl` toggles; st_regs raises MBOX_STATUS b0 with a new tag; the application serves it and writes the tag to
//     MBOX_DONE; st_regs toggles `done_tgl`; this module goes on when done_tgl (synchronised) equals req_tgl.
//
// ---- Clocks: the step discipline of st_fdd.v. `clk` the ungated base clock, `m_edge` = st_ce.ce, `ce_q` = m_edge registered: the machine-side
//   state machine moves one STEP per ce_q and holds every output it gives acsi_ctrl for at least two steps (three for a write's address).
//   The DDR2 side runs on ui_clk (client of st_eport's b_* port through st_bmux), one 512-byte buffer (dual-clock BRAM, 256 x 16) between them.
`timescale 1ns / 1ps
module st_hdd #(
    parameter [26:0] STAGE_W = 27'h0CC0000           // word address of the staging sector: window byte 0x980000 (after the Viking RAM)
) (
    input  wire         clk,
    input  wire         rst,
    input  wire         m_edge,
    input  wire         flush,                        // the machine is in reset: drop the transfer in progress
    // acsi_ctrl / atarist_m65
    output reg  [1:0]   img_mounted = 2'd0,
    output reg  [31:0]  img_size = 32'd0,
    output reg          size_sel = 1'b0,              // st_core: img_size of atarist_m65 = this module's
    input  wire [1:0]   sd_rd,
    input  wire [1:0]   sd_wr,
    input  wire [31:0]  sd_lba,
    output reg  [1:0]   sd_ack = 2'd0,
    output reg  [7:0]   sd_buff_addr = 8'd0,
    output reg  [15:0]  sd_buff_dout = 16'd0,
    output reg          sd_buff_wr = 1'b0,
    input  wire [15:0]  sd_buff_din,
    // application (quasi static or toggles, other clock domain)
    input  wire [1:0]   mount_tgl,
    input  wire [1:0]   present,
    input  wire [31:0]  size0,
    input  wire [31:0]  size1,
    output reg          req_tgl = 1'b0,
    output reg          req_wr = 1'b0,
    output reg          req_unit = 1'b0,
    output reg  [31:0]  req_lba = 32'd0,
    input  wire         done_tgl,
    // DDR2 (ui_clk)
    input  wire         ui_clk,
    input  wire         ui_rst,
    output reg          b_valid = 1'b0,
    output reg          b_we = 1'b0,
    output reg  [26:0]  b_addr = 27'd0,
    output reg  [127:0] b_data = 128'd0,
    input  wire         b_ready,
    input  wire [127:0] b_rdata,
    output wire         busy
);
    // ---------------------------------------------------------------- the sector buffer (true dual port, dual clock)
    reg [15:0] buf_mem [0:255];
    reg  [7:0] m_a = 8'd0; reg m_we = 1'b0; reg [15:0] m_wd = 16'd0; reg [15:0] m_rd = 16'd0;
    reg  [7:0] u_a = 8'd0; reg u_we = 1'b0; reg [15:0] u_wd = 16'd0; reg [15:0] u_rd = 16'd0;
    always @(posedge clk) begin
        if (m_we) buf_mem[m_a] <= m_wd;
        m_rd <= buf_mem[m_a];
    end
    always @(posedge ui_clk) begin
        if (u_we) buf_mem[u_a] <= u_wd;
        u_rd <= buf_mem[u_a];
    end

    // ---------------------------------------------------------------- synchronisers into clk
    (* ASYNC_REG = "TRUE" *) reg [1:0] mt0_s = 2'b00, mt1_s = 2'b00, dn_s = 2'b00, ud_s = 2'b00;
    reg [1:0] mt_seen = 2'b00;
    reg ui_done_tgl = 1'b0;                           // ui_clk
    always @(posedge clk) begin
        mt0_s <= {mt0_s[0], mount_tgl[0]};
        mt1_s <= {mt1_s[0], mount_tgl[1]};
        dn_s  <= {dn_s[0], done_tgl};
        ud_s  <= {ud_s[0], ui_done_tgl};
    end
    wire [1:0] mt_now = {mt1_s[1], mt0_s[1]};

    // ---------------------------------------------------------------- machine side
    reg ce_q = 1'b0;
    always @(posedge clk) ce_q <= m_edge;
    localparam S_IDLE = 4'd0, S_ANN = 4'd1, S_POST = 4'd2, S_WAITD = 4'd3, S_XFER = 4'd4, S_WAITX = 4'd5, S_ACK = 4'd6,
               S_RWORD = 4'd7, S_WWORD = 4'd8, S_END = 4'd9, S_WPOST = 4'd10;
    reg [3:0] st = S_IDLE;
    reg [3:0] hold = 4'd0;                            // steps still to hold
    reg [8:0] w = 9'd0;                               // word 0..255 (256 = done)
    reg [1:0] ph = 2'd0;
    reg       u = 1'b0, wr = 1'b0, ann_u = 1'b0;
    reg [4:0] ann_n = 5'd0;
    reg       xfer_tgl = 1'b0, xfer_store = 1'b0;     // to ui_clk
    wire      done_ok = (dn_s[1] == req_tgl);
    wire      ui_ok   = (ud_s[1] == xfer_tgl);
    assign busy = (st != S_IDLE);

    always @(posedge clk) begin
        m_we <= 1'b0;
        if (rst) begin
            st <= S_IDLE; sd_ack <= 2'd0; sd_buff_wr <= 1'b0; img_mounted <= 2'd0; size_sel <= 1'b0; hold <= 4'd0;
            mt_seen <= mt_now;
        end else if (ce_q) begin
            if (hold != 4'd0) hold <= hold - 4'd1;
            else case (st)
            S_IDLE: begin
                sd_ack <= 2'd0; sd_buff_wr <= 1'b0;
                if (mt_now != mt_seen) begin                       // announce a unit (MOUNT written)
                    ann_u <= (mt_now[0] == mt_seen[0]);            // unit 1 when unit 0 is not the one that changed
                    mt_seen[(mt_now[0] == mt_seen[0]) ? 1 : 0] <= mt_now[(mt_now[0] == mt_seen[0]) ? 1 : 0];
                    img_size <= (mt_now[0] != mt_seen[0]) ? (present[0] ? size0 : 32'd0) : (present[1] ? size1 : 32'd0);
                    size_sel <= 1'b1; ann_n <= 5'd0; hold <= 4'd3;
                    st <= S_ANN;
                end else if (!flush && (sd_rd != 2'b00 || sd_wr != 2'b00)) begin
                    u  <= (sd_rd[0] | sd_wr[0]) ? 1'b0 : 1'b1;
                    wr <= (sd_rd[0] | sd_wr[0]) ? sd_wr[0] : sd_wr[1];
                    req_lba <= sd_lba; req_unit <= (sd_rd[0] | sd_wr[0]) ? 1'b0 : 1'b1;
                    req_wr  <= (sd_rd[0] | sd_wr[0]) ? sd_wr[0] : sd_wr[1];
                    hold <= 4'd1;
                    st <= ((sd_rd[0] | sd_wr[0]) ? sd_wr[0] : sd_wr[1]) ? S_ACK : S_POST;   // a write takes the words first
                end
            end
            S_ANN: begin                                            // size held, img_mounted high for 16 steps, size held after
                ann_n <= ann_n + 5'd1;
                img_mounted[ann_u] <= (ann_n < 5'd16);
                if (ann_n == 5'd24) begin size_sel <= 1'b0; st <= S_IDLE; end
            end
            S_POST: begin req_tgl <= ~req_tgl; st <= S_WAITD; end   // req_* were set at least one step before
            S_WAITD: begin
                // no abort on flush: every posted request is answered by the application, so req_tgl / done_tgl stay paired
                if (done_ok) begin
                    if (wr) st <= S_END;                            // a write: the file has the sector
                    else begin xfer_store <= 1'b0; xfer_tgl <= ~xfer_tgl; st <= S_WAITX; end
                end
            end
            S_WAITX: if (ui_ok) st <= wr ? S_WPOST : S_ACK;
            S_WPOST: begin req_tgl <= ~req_tgl; st <= S_WAITD; end
            S_ACK: begin
                sd_ack[u] <= 1'b1; w <= 9'd0; ph <= 2'd0; m_a <= 8'd0; hold <= 4'd1;
                st <= wr ? S_WWORD : S_RWORD;
            end
            S_RWORD: begin                                          // read: buffer -> acsi_ctrl, every word held two steps
                if (w[8]) begin sd_buff_wr <= 1'b0; st <= S_END; end
                else if (ph == 2'd0) begin m_a <= w[7:0]; sd_buff_wr <= 1'b0; ph <= 2'd1; end
                else if (ph == 2'd1) ph <= 2'd2;                     // m_rd is the word two clocks after m_a (steps can be back to back)
                else begin
                    sd_buff_addr <= w[7:0]; sd_buff_dout <= m_rd; sd_buff_wr <= 1'b1; hold <= 4'd1;
                    w <= w + 9'd1; ph <= 2'd0;
                end
            end
            S_WWORD: begin                                          // write: acsi_ctrl -> buffer, the address held three steps
                if (w[8]) begin
                    xfer_store <= 1'b1; xfer_tgl <= ~xfer_tgl; st <= S_WAITX;
                end else if (ph == 2'd0) begin sd_buff_addr <= w[7:0]; ph <= 2'd1; hold <= 4'd2; end
                else begin m_a <= w[7:0]; m_wd <= sd_buff_din; m_we <= 1'b1; w <= w + 9'd1; ph <= 2'd0; end
            end
            S_END: begin sd_ack <= 2'd0; sd_buff_wr <= 1'b0; hold <= 4'd2; st <= S_IDLE; end
            default: st <= S_IDLE;
            endcase
        end
    end

    // ---------------------------------------------------------------- DDR2 side: 32 bursts of 128 bit between the stage and the buffer
    (* ASYNC_REG = "TRUE" *) reg [1:0] xt_s = 2'b00;
    reg xt_seen = 1'b0;
    reg [2:0] ust = 3'd0;
    reg [5:0] k = 6'd0;                               // burst 0..31
    reg [3:0] i = 4'd0;                               // word in the burst
    reg       store = 1'b0;
    reg [127:0] rbuf = 128'd0;
    wire [2:0] wprev = i[2:0] - 3'd1;                  // the word whose read data is in u_rd (3 bit: word 7 when i = 8)
    always @(posedge ui_clk) begin
        xt_s <= {xt_s[0], xfer_tgl};
        u_we <= 1'b0;
        if (ui_rst) begin
            ust <= 3'd0; b_valid <= 1'b0; xt_seen <= xt_s[1];
        end else case (ust)
        3'd0: if (xt_s[1] != xt_seen) begin
                  xt_seen <= xt_s[1]; store <= xfer_store; k <= 6'd0; i <= 4'd0; u_a <= 8'd0;
                  ust <= xfer_store ? 3'd3 : 3'd1;
              end
        // fetch: read burst k, then 8 words into the buffer
        3'd1: begin
                  b_valid <= 1'b1; b_we <= 1'b0; b_addr <= STAGE_W + {16'd0, k[4:0], 3'd0};
                  if (b_valid && b_ready) begin b_valid <= 1'b0; rbuf <= b_rdata; i <= 4'd0; ust <= 3'd2; end
              end
        3'd2: begin
                  u_a <= {k[4:0], i[2:0]}; u_wd <= rbuf[16*i[2:0] +: 16]; u_we <= 1'b1;
                  if (i == 4'd7) begin
                      if (k == 6'd31) ust <= 3'd6; else begin k <= k + 6'd1; ust <= 3'd1; end
                  end
                  i <= i + 4'd1;
              end
        // store: 8 words out of the buffer (registered read: address, then data one clock later), then write burst k
        3'd3: begin u_a <= {k[4:0], 3'd0}; i <= 4'd0; ust <= 3'd4; end
        3'd4: begin
                  if (i != 4'd0) b_data[16*wprev +: 16] <= u_rd;
                  if (i == 4'd8) begin ust <= 3'd5; end
                  else begin u_a <= {k[4:0], i[2:0] + 3'd1}; i <= i + 4'd1; end
              end
        3'd5: begin
                  b_valid <= 1'b1; b_we <= 1'b1; b_addr <= STAGE_W + {16'd0, k[4:0], 3'd0};
                  if (b_valid && b_ready) begin
                      b_valid <= 1'b0;
                      if (k == 6'd31) ust <= 3'd6; else begin k <= k + 6'd1; ust <= 3'd3; end
                  end
              end
        3'd6: begin ui_done_tgl <= ~ui_done_tgl; ust <= 3'd0; end
        default: ust <= 3'd0;
        endcase
    end
endmodule
