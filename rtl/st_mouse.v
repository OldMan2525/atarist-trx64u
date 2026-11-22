// S7: the application's mouse (register pair + toggle, the Amiga 1200's path) as MiSTer's `ps2_mouse[24:0]` for ikbd/ps2.sv. Written for this project.
//
// Registers (cores/amiga1200/rtl/amiga_regs.v, 0x1C0-0x1C2, cpu_clk, quasi static): DX, DY = signed 8 bit counts (the library's paced
// pairs, +-127), BTN b0 left, b1 right, b2 middle; the write of DY toggles `mouse_tgl`: DX/DY have been stable for longer than the
// toggle's 3-flop path. Screen convention (HID): DX > 0 right, DY > 0 DOWN (cfg[0] = 1 if the registers count the other way).
// Out: ps2_mouse = {toggle, dy[7:0], dx[7:0], 2'b00, ysign, xsign, 1'b1, middle, right, left}, PS/2 convention (dy > 0 = up), as hps_io makes it.
//
// Why a pacer and not a plain copy: ps2.sv does `mouse_x <= new count` at every toggle (it REPLACES the count that is still being
// played, it does not add) and plays 1 count every 1024 IKBD clocks (2.005 MHz / 1024 = 1958 counts/s). A pair that comes before
// the previous one is played would lose counts. So the pairs are summed (accumulators ax/ay, saturating at +-2047) and handed to
// ps2.sv in words of at most +-127 counts, a new word only when the previous one is certainly played:
//     wait = (max(|x|, |y|) + 1) * 1024 + 64 IKBD clocks   (the first count comes up to 1024 clocks after the load, then one per 1024)
// counted in `ce2` ticks (st_ikbd_ce.ce: one per IKBD clock, the free unstalled 2.005 MHz). Nothing is lost, the pointer moves at most
// at 1958 counts/s (an ST mouse at 200 cpi: 9.8 inch/s, the figure of atarikbd.txt), what comes faster waits in the accumulators.
// The buttons are levels in ps2_mouse[1:0] (no toggle needed). The whole word changes in ONE base clock, at a `ce2` tick, i.e. one base
// clock after a rising edge of clk2: atarist_m65 samples it in clk_2 (`ps2_mouse_2`), no metastability, no torn word.
// cfg: [0] registers' DY counts up (no inversion for PS/2 convention), [1] invert X, [2] swap left and right button.
`timescale 1ns / 1ps
module st_mouse #(
    parameter integer AMAX = 2047          // accumulator limit (counts), <= 2047; the bench lowers it to see the saturation
) (
    input  wire        clk,                // the ungated base clock (st_ce / st_ikbd_ce)
    input  wire        rst,
    input  wire        ce2,                // st_ikbd_ce.ce
    input  wire [7:0]  mouse_dx,           // cpu_clk, quasi static
    input  wire [7:0]  mouse_dy,
    input  wire [2:0]  mouse_btn,
    input  wire        mouse_tgl,
    input  wire [2:0]  cfg,                // quasi static
    output reg  [24:0] ps2_mouse = 25'h0000008,
    output reg  [15:0] st_words = 16'd0,   // words handed to ps2.sv
    output reg  [15:0] st_sat = 16'd0      // pairs that hit the accumulator limit (counts dropped)
);
    (* ASYNC_REG = "TRUE" *) reg [2:0] t_s = 3'b000;
    (* ASYNC_REG = "TRUE" *) reg [2:0] b_a = 3'd0, b_b = 3'd0;
    reg [2:0] b_q = 3'd0;
    (* ASYNC_REG = "TRUE" *) reg [2:0] c_a = 3'd0, c_b = 3'd0;
    reg [2:0] c_q = 3'd0;
    wire ev = t_s[2] ^ t_s[1];

    reg signed [11:0] ax = 12'sd0, ay = 12'sd0;
    reg [17:0] wait_c = 18'd0;

    // the pair as a count in -127..127
    function signed [8:0] lim8(input [7:0] v);
        lim8 = (v == 8'h80) ? -9'sd127 : $signed({v[7], v});
    endfunction
    wire signed [8:0]  nx = ev ? lim8(mouse_dx) : 9'sd0;
    wire signed [8:0]  ny = ev ? lim8(mouse_dy) : 9'sd0;

    // the word: at most +-127 of each accumulator
    function signed [8:0] cl(input signed [11:0] v);
        cl = (v > 12'sd127) ? 9'sd127 : (v < -12'sd127) ? -9'sd127 : v[8:0];
    endfunction
    wire signed [8:0] cx = cl(ax);
    wire signed [8:0] cy = cl(ay);
    wire [7:0] ax_m = cx[8] ? (8'd0 - cx[7:0]) : cx[7:0];      // |cx| (cx in -127..127: the low 8 bits as two's complement)
    wire [7:0] ay_m = cy[8] ? (8'd0 - cy[7:0]) : cy[7:0];
    wire [7:0] n_big = (ax_m > ay_m) ? ax_m : ay_m;
    wire       emit = ce2 && (wait_c == 18'd0) && (ax != 12'sd0 || ay != 12'sd0);

    // PS/2 convention: dy > 0 = up. Registers: DY > 0 = down unless cfg[0]
    wire signed [8:0] ox = c_q[1] ? -cx : cx;
    wire signed [8:0] oy = c_q[0] ? cy : -cy;

    wire signed [12:0] sx = {ax[11], ax} + {{4{nx[8]}}, nx} - (emit ? {{4{cx[8]}}, cx} : 13'sd0);
    wire signed [12:0] sy = {ay[11], ay} + {{4{ny[8]}}, ny} - (emit ? {{4{cy[8]}}, cy} : 13'sd0);
    wire hit_x = (sx > AMAX) || (sx < -AMAX);
    wire hit_y = (sy > AMAX) || (sy < -AMAX);

    always @(posedge clk) begin
        t_s <= {t_s[1:0], mouse_tgl};
        b_a <= mouse_btn; b_b <= b_a; if (b_a == b_b) b_q <= b_b;
        c_a <= cfg;       c_b <= c_a; if (c_a == c_b) c_q <= c_b;
        if (rst) begin
            ax <= 12'sd0; ay <= 12'sd0; wait_c <= 18'd0; ps2_mouse <= 25'h0000008;
        end else begin
            ax <= hit_x ? (sx[12] ? -AMAX : AMAX) : sx[11:0];
            ay <= hit_y ? (sy[12] ? -AMAX : AMAX) : sy[11:0];
            if (ev && (hit_x || hit_y)) st_sat <= st_sat + 16'd1;
            if (ce2 && wait_c != 18'd0) wait_c <= wait_c - 18'd1;
            if (emit) begin
                wait_c <= {n_big, 10'd0} + 18'd1024 + 18'd64;
                st_words <= st_words + 16'd1;
                ps2_mouse[24]    <= ~ps2_mouse[24];
                ps2_mouse[23:16] <= oy[7:0];
                ps2_mouse[15:8]  <= ox[7:0];
            end
            // sign bits and buttons follow the word and the button levels; a word never changes while the previous one plays
            if (emit) begin
                ps2_mouse[5] <= oy[8];
                ps2_mouse[4] <= ox[8];
            end
            ps2_mouse[7:6] <= 2'b00;
            ps2_mouse[3]   <= 1'b1;
            ps2_mouse[2]   <= b_q[2];
            ps2_mouse[1:0] <= c_q[2] ? {b_q[0], b_q[1]} : {b_q[1], b_q[0]};
        end
    end
endmodule
