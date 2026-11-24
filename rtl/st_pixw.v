// S6: the ST picture into a frame buffer in the DDR2 for the host's pixel layer (pix_layer.v): RGB565, 640 x 400 source
// pixels (1280 bytes a row, 512,000 bytes a buffer), four buffers in a ring (the layer shows one, the app flips on the
// frame-done report, the writer fills the next one of the ring). Written for this project; the shape (line buffer in the
// pixel domain, line handed to ui_clk by a toggle, one e_ command at a time, quasi static registers taken when two samples
// agree) is that of c128_pixw.v / amiga_fb.v of the TRX tree.
//
// Geometry (PLAN risk 7, decided with the descriptor: the layer takes whole lines and scales both axes alike, set_view() is
// the only run-time change and is not needed here): the layer is ALWAYS 640 x 400 RGB565.
//   mono   : 640 x 400 at 71 Hz, ce = every machine clock (32 MHz), every source line written once;
//   colour : 640 x 200 at 50/60 Hz, ce = 16 MHz (a low resolution pixel is two ce with the same colour, a medium resolution
//            pixel is one), every source line written twice (rows 2y and 2y+1).
// st_pixw does not see the resolution: it takes one pixel per `ce` and 640 pixels per window line, so the ce rate (8 MHz
// low-res ce has to be doubled outside, see PLAN S6) and `mono` are the only differences. `mono` (taken at the start of a
// frame) says 400 lines written once instead of 200 written twice.
//
// Clocking: `clk` is the GATED machine clock (BUFGCE, stalls stop it, and with it the whole pixel side, as the machine);
// `ce` is a pixel enable on it. Everything on the clk side moves only on `ce`. A finished line crosses to ui_clk by a
// toggle, the ui side reads it from the line buffer (two lines, 2 x 128 words of 128 bits, dual clock block RAM) and writes
// it through the host's e_ port. There is NO back pressure on the machine: a line that is handed over before the previous
// one is written is lost and counted (`overruns`), the picture of that frame has a stale row, the next frame is right.
//
// Window: `x0` dots after hblank ends, `y0` lines after vblank ends, 640 dots x (200 or 400) lines; quasi static from the
// register block, taken at the start of each frame. A line that ends (hblank rises) before the window is full is padded with
// black (the partial word is flushed, the rest of the row is written as zeros: `short_lines` counts them); sync-scroll
// and border tricks do not leave stale pixels or hang the frame. RGB 4:4:4 (STe) -> RGB565 by repeating the top bits
// (15 -> 31 / 63 / 31, so 0 and full scale stay 0 and full scale).
//
// OVERLAY = 1 (bring-up): in the top left of the window, source rows 0..7, 20 cells of 16 columns (a 5 x 7 hex digit,
// every pixel two columns wide): four words of four digits and a blank cell after each, white on black, taken from `ovl` at
// the start of the frame ({w0, w1, w2, w3}, w0 on the left). S11 feeds it with PC, bus address, stall count, frame counter.
// OVERLAY = 0 builds none of it (S13 removes it).
//
// Registers for S9/S10: fb_base (DDR2 byte address of buffer 0) and fb_stride (bytes between buffers, >= 512,000; the default
// 0x80000 = 512 KiB is the smallest power-of-two stride; with st_mem's layout the first free byte is 0x1480000, so the default
// base is 0x1500000) come from cpu_clk and are used when two samples in a row agree.
`timescale 1ns / 1ps
module st_pixw #(
    parameter integer OVERLAY = 0,
    parameter integer BRINGUP_GREY = 0,               // S11-BRINGUP (S13 removes this parameter, its use below and st_core's BRINGUP_GREY)
    parameter [31:0] FB_BASE   = 32'h01500000,
    parameter [31:0] FB_STRIDE = 32'h00080000
) (
    input  wire         clk,                          // the gated machine clock
    input  wire         rst,                          // synchronous to clk (the clock has to run while it is high)
    input  wire         ce,                           // pixel enable on clk: 16 MHz colour, 32 MHz mono
    input  wire [3:0]   r,
    input  wire [3:0]   g,
    input  wire [3:0]   b,
    input  wire         hblank,
    input  wire         vblank,
    input  wire         mono,                         // 640 x 400 monitor (taken at the start of a frame)
    input  wire [9:0]   x0,                           // window offset in dots (taken at the start of a frame)
    input  wire [8:0]   y0,                           // window offset in lines
    input  wire [63:0]  ovl,                          // OVERLAY words (taken at the start of a frame)
    output wire         quiet,                        // clk: no line is on its way to the DDR2
    output reg          frame_tgl = 1'b0,             // toggles with every frame whose last line is written
    output reg  [7:0]   latest = 8'd0,                // b7 valid, b1:0 the buffer of the newest complete frame
    output reg  [7:0]   seq = 8'd0,                   // frames reported
    output reg  [15:0]  overruns = 16'd0,             // lines lost: handed over before the previous one was written
    output reg  [15:0]  short_lines = 16'd0,          // lines that ended inside the window (padded with black)
    // quasi static, from the app (cpu_clk)
    input  wire [31:0]  fb_base,
    input  wire [31:0]  fb_stride,
    // ui_clk: the host's e_ port
    input  wire         ui_clk,
    input  wire         ui_rst,
    output reg  [26:0]  e_addr = 27'd0,               // 16-bit units
    output reg  [2:0]   e_cmd = 3'd0,
    output reg          e_en = 1'b0,
    input  wire         e_rdy,
    output reg  [127:0] e_wdf_data = 128'd0,
    output wire [15:0]  e_wdf_mask,
    output wire         e_wdf_wren
);
    localparam integer COLS    = 640;
    localparam integer WORDS   = COLS / 8;            // 80 words of 8 pixels
    localparam integer LINES_C = 200;
    localparam integer LINES_M = 400;
    // ------------------------------------------------------------------ clk side
    reg         hb_d = 1'b1, vb_d = 1'b1;
    reg         in_frame = 1'b0;
    reg [10:0]  x = 11'd0;                            // dots since hblank ended (saturates)
    reg [9:0]   ly = 10'h3FF;                         // lines since vblank ended
    reg         cap = 1'b0;                           // this line is in the window and not yet handed over
    reg [8:0]   cap_row = 9'd0;                       // line index inside the window
    reg [127:0] acc = 128'd0;
    reg [2:0]   pk = 3'd0;
    reg [6:0]   grp = 7'd0;
    reg         half = 1'b0;
    reg [1:0]   fcnt = 2'd0;                          // buffer of the frame that starts next
    reg [1:0]   fwb = 2'd0;                           // buffer of this frame
    reg         mono_f = 1'b0;
    reg [9:0]   x0_f = 10'd0;
    reg [8:0]   y0_f = 9'd0;
    reg [63:0]  ovl_q = 64'd0;
    reg         frame_open = 1'b0;                    // a line of this frame is on its way and the frame is not yet closed
    reg         waiting_last = 1'b0;
    reg [127:0] lb [0:255];                           // two lines of up to 128 words
    reg         ln_tgl = 1'b0;
    reg [8:0]   ln_row = 9'd0;
    reg [1:0]   ln_wb = 2'd0;
    reg         ln_half = 1'b0;
    reg         ln_mono = 1'b0;
    reg [6:0]   ln_nw = 7'd0;                         // words with pixels (0..80); the rest of the row is written as zeros
    wire        ack_tgl;
    (* ASYNC_REG = "TRUE" *) reg [1:0] ack_s = 2'b00;
    assign quiet = (ack_s[1] == ln_tgl);

    // the next state of one dot, combinational
    reg         ls, fs, fe, le, in_n, cap_n, last_word, flush, mono_c, pix_cap;
    reg [9:0]   lim_c, x0_c;
    reg [8:0]   y0_c;
    reg [10:0]  x_n, x_cur;
    reg [9:0]   ly_n;
    reg [8:0]   row_n;
    reg [2:0]   pk_n;
    reg [6:0]   grp_n;
    always @* begin
        ls = hb_d & ~hblank;
        fs = vb_d & ~vblank;
        fe = ~vb_d & vblank;
        le = ~hb_d & hblank;
        mono_c = fs ? mono : mono_f;                 // this frame's values: the new ones on the dot that starts it
        x0_c   = fs ? x0 : x0_f;
        y0_c   = fs ? y0 : y0_f;
        lim_c  = mono_c ? LINES_M : LINES_C;
        in_n = (in_frame | fs) & ~fe;
        x_n = x; ly_n = ly; cap_n = cap; pk_n = pk; grp_n = grp; row_n = cap_row;
        last_word = 1'b0;
        pix_cap = 1'b0;
        if (fs) begin ly_n = 10'h3FF; cap_n = 1'b0; end
        if (fe) cap_n = 1'b0;
        if (ls) begin
            x_n = 11'd0; pk_n = 3'd0; grp_n = 7'd0;
            if (in_n && !vblank) begin
                ly_n = ly_n + 10'd1;
                cap_n = (ly_n >= {1'b0, y0_c}) && (ly_n < {1'b0, y0_c} + lim_c);
                row_n = ly_n[8:0] - y0_c;
            end else cap_n = 1'b0;
        end
        x_cur = x_n;                                 // the column of this dot (x_n is incremented below)
        if (!hblank) begin
            if (cap_n && x_n >= {1'b0, x0_c} && x_n < {1'b0, x0_c} + COLS) begin
                pix_cap = 1'b1;
                pk_n = pk_n + 3'd1;
                if (pk_n == 3'd0) begin                 // the eighth pixel of the word
                    grp_n = grp_n + 7'd1;
                    if (grp_n == WORDS) last_word = 1'b1;
                end
            end
            if (x_n != 11'h7FF) x_n = x_n + 11'd1;
        end
        flush = le & cap;                            // the line ends inside the window: pad it
    end

    // the pixel: 4:4:4 -> 565, optionally with the overlay
    wire [15:0] px_raw = {r, r[3], g, g[3:2], b, b[3]};
    // S11-BRINGUP-BEGIN (S13 removes): palette 0 (RGB 0,0,0) as a dark grey (RGB565 0x39E7), so a running frame writer shows as a grey
    // frame even while the machine paints nothing. The overlay strip below is not touched (white on black).
    wire [15:0] px_c = (BRINGUP_GREY != 0 && px_raw == 16'h0000) ? 16'h39E7 : px_raw;
    // S11-BRINGUP-END
    wire [15:0] px;
    generate
        if (OVERLAY != 0) begin : g_ovl
            wire [63:0] ovl_o = fs ? ovl : ovl_q;
            wire [9:0]  wx = x_cur[9:0] - x0_c;        // column in the window (the pixel is in it when pix_cap)
            wire [5:0]  cidx = wx[9:4];
            reg  [5:0]  off;
            reg         dig;                          // the cell holds a digit
            always @* begin
                dig = 1'b1; off = 6'd0;
                case (cidx)
                6'd0:  off = 6'd60;  6'd1:  off = 6'd56;  6'd2:  off = 6'd52;  6'd3:  off = 6'd48;
                6'd5:  off = 6'd44;  6'd6:  off = 6'd40;  6'd7:  off = 6'd36;  6'd8:  off = 6'd32;
                6'd10: off = 6'd28;  6'd11: off = 6'd24;  6'd12: off = 6'd20;  6'd13: off = 6'd16;
                6'd15: off = 6'd12;  6'd16: off = 6'd8;   6'd17: off = 6'd4;   6'd18: off = 6'd0;
                default: dig = 1'b0;                  // 4, 9, 14, 19: blank cell; 20 and up: not the strip
                endcase
            end
            wire [3:0] nib = ovl_o[off +: 4];
            wire [4:0] gb;
            st_font5x7 u_font (.d(nib), .row(row_n[2:0]), .bits(gb));
            wire [2:0] fc  = wx[3:1];
            wire       gbit = dig && (fc < 3'd5) && gb[3'd4 - fc];
            wire       in_strip = (row_n < 9'd8) && (cidx < 6'd20);
            assign px = in_strip ? (gbit ? 16'hFFFF : 16'h0000) : px_c;
        end else begin : g_noovl
            assign px = px_c;
        end
    endgenerate

    always @(posedge clk) begin
        ack_s <= {ack_s[0], ack_tgl};
        if (ce) begin
            hb_d <= hblank; vb_d <= vblank;
            if (fs) begin
                mono_f <= mono; x0_f <= x0; y0_f <= y0; ovl_q <= ovl;
                waiting_last <= 1'b0; frame_open <= 1'b0;
                fwb <= fcnt; fcnt <= fcnt + 2'd1;
            end
            if (fe && frame_open) begin waiting_last <= 1'b1; frame_open <= 1'b0; end
            if (pix_cap) begin
                acc <= {px, acc[127:16]};
                if (pk_n == 3'd0) lb[{half, grp[6:0]}] <= {px, acc[127:16]};
            end
            x <= x_n; ly <= ly_n; cap <= cap_n; pk <= pk_n; grp <= grp_n; cap_row <= row_n; in_frame <= in_n;
            if (last_word || flush) begin             // the line is complete (or ends early): hand it to the ui side
                if (ack_s[1] != ln_tgl) overruns <= overruns + 16'd1;
                ln_tgl <= ~ln_tgl;
                ln_row <= row_n; ln_wb <= fwb; ln_half <= half; ln_mono <= mono_c;
                ln_nw <= last_word ? 7'd80 : grp + {6'd0, (pk != 3'd0)};
                if (flush) begin
                    if (pk != 3'd0) lb[{half, grp[6:0]}] <= acc >> {(3'd0 - pk), 4'd0};   // the pixels of the partial word, low end first
                    short_lines <= short_lines + 16'd1;
                end
                frame_open <= 1'b1;
                half <= ~half;
                cap <= 1'b0;
                if (row_n == lim_c[8:0] - 9'd1) begin waiting_last <= 1'b1; frame_open <= 1'b0; end
            end
        end
        // frame done: the last line is written (acknowledged by the ui side)
        if (waiting_last && ack_s[1] == ln_tgl) begin
            waiting_last <= 1'b0;
            frame_tgl <= ~frame_tgl;
            latest <= {1'b1, 5'd0, fwb};
            seq <= seq + 8'd1;
        end
        if (rst) begin in_frame <= 1'b0; waiting_last <= 1'b0; frame_open <= 1'b0; cap <= 1'b0; hb_d <= 1'b1; vb_d <= 1'b1; end
    end

    // ------------------------------------------------------------------ ui_clk side
    (* ASYNC_REG = "TRUE" *) reg [2:0] ln_s = 3'b000;
    reg         ack_r = 1'b0;
    assign ack_tgl = ack_r;
    reg [127:0] lb_q = 128'd0;
    reg [7:0]   rd_a = 8'd0;
    reg [3:0]   us = 4'd0;
    reg [6:0]   ug = 7'd0;
    reg [8:0]   u_row = 9'd0;
    reg         u_dup = 1'b0;                          // colour: the second write of the line (row 2y+1)
    reg         u_mono = 1'b0;
    reg [1:0]   u_wb = 2'd0;
    reg         u_half = 1'b0;
    reg [6:0]   u_nw = 7'd0;
    // the registers cross from cpu_clk: a value counts when two samples in a row agree
    reg [31:0]  b_a = 32'd0, b_b = 32'd0, b_q = FB_BASE;
    reg [31:0]  s_a = 32'd0, s_b = 32'd0, s_q = FB_STRIDE;
    reg [26:0]  buf_w = 27'd0;
    localparam U_IDLE = 4'd0, U_BASE = 4'd1, U_RD = 4'd2, U_W1 = 4'd3, U_W2 = 4'd4, U_PUT = 4'd5, U_NEXT = 4'd6;
    // 16-bit units: a buffer row is 640, a word 8
    wire [9:0]  out_row = u_mono ? {1'b0, u_row} : {u_row, u_dup};
    wire        row_ok = (out_row < 10'd400);
    wire [26:0] row_w = ({17'd0, out_row} << 9) + ({17'd0, out_row} << 7);
    wire [26:0] base_w = b_q[27:1];
    wire [26:0] stride_w = s_q[27:1];
    assign e_wdf_mask = 16'h0000;
    assign e_wdf_wren = e_en & (e_cmd == 3'b000);

    always @(posedge ui_clk) begin
        ln_s <= {ln_s[1:0], ln_tgl};
        lb_q <= lb[rd_a];
        b_a <= fb_base;   b_b <= b_a;   if (b_a == b_b) b_q <= b_b;
        s_a <= fb_stride; s_b <= s_a;   if (s_a == s_b) s_q <= s_b;
        if (ui_rst) begin
            us <= U_IDLE; e_en <= 1'b0;
        end else case (us)
        U_IDLE: if (ln_s[2] != ln_s[1]) begin
            u_row <= ln_row; u_wb <= ln_wb; u_half <= ln_half; u_mono <= ln_mono; u_nw <= ln_nw; ug <= 7'd0; u_dup <= 1'b0;
            us <= U_BASE;
        end
        U_BASE: begin                                  // buffer base in 16-bit units
            buf_w <= base_w + (u_wb == 2'd0 ? 27'd0 : u_wb == 2'd1 ? stride_w : u_wb == 2'd2 ? {stride_w[25:0], 1'b0} : {stride_w[25:0], 1'b0} + stride_w);
            us <= U_RD;
        end
        U_RD: begin rd_a <= {u_half, ug}; us <= U_W1; end
        U_W1: us <= U_W2;
        U_W2: begin                                    // lb_q holds the word
            if (row_ok) begin
                e_wdf_data <= (ug < u_nw) ? lb_q : 128'd0;
                e_addr <= buf_w + row_w + {17'd0, ug, 3'd0};
                e_cmd <= 3'b000;
                e_en <= 1'b1;
                us <= U_PUT;
            end else us <= U_NEXT;
        end
        U_PUT: if (e_rdy) begin e_en <= 1'b0; us <= U_NEXT; end
        U_NEXT: begin
            if (ug == WORDS - 1) begin
                if (!u_mono && !u_dup) begin           // colour: the same line once more, one row down
                    u_dup <= 1'b1; ug <= 7'd0; us <= U_RD;
                end else begin
                    ack_r <= ln_s[2]; us <= U_IDLE;
                end
            end else begin ug <= ug + 7'd1; us <= U_RD; end
        end
        default: us <= U_IDLE;
        endcase
    end
endmodule
