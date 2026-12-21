// S7: the C64U's keyboard (C64 matrix) as the ST's keyboard matrix. Written for this project.
//
// In:  keys[63:0]   the C64 matrix of the host, bit col*8+row, 1 = pressed (col = PA line, row = PB line; the table of
//                   cores/amiga1200/rtl/amiga_input.v: col 0 DEL RETURN CRSR-RT F7 F1 F3 F5 CRSR-DN, col 1 3 W A 4 Z S E LSHIFT,
//                   col 2 5 R D 6 C F T X, col 3 7 Y G 8 B H U V, col 4 9 I J 0 M K O N, col 5 + P L - . : @ ",",
//                   col 6 pound * ; HOME RSHIFT = up-arrow /, col 7 1 left-arrow CTRL 2 SPACE C= Q RUN/STOP)
//      restore      the RESTORE key (its own line on the C64U)
//      layout       0 = US style ST keymap, 1 = UK keymap (EmuTOS "uk", TOS 1.04/2.06 UK). Quasi static (a register).
// Out: matrix_ext[119:0]  ikbd.sv's `matrix_ext`: LOW active, bit = idx*8 + bit with idx/bit as in ps2.sv's `matrix[idx][bit]`
//                   (the ST's scan matrix, by the PS/2 table of ps2.sv, so e.g. 'a' is matrix[4][5] = bit 37).
//
// The mapping is BY PRINTED KEYCAP: the key that shows 'x' (or the shifted symbol the C64 keycap shows) must make that character in
// the TOS keymap, so a C64 shift is turned into what the ST needs for the same character (derived terms):
//   mode N: the ST shift follows the C64 shift (letters, digits, ! $ % < > ? ...)
//   mode U: the ST shift is held back (the C64 shifted symbol is an unshifted or keypad key on the ST: ' ( ) [ ] # F2 F4 F6 F8 ...)
//   mode F: the ST shift is forced on (@ ^ pound-sign ...: the ST makes them with shift, the C64 has them unshifted)
// Keypad keys (* + ( ) ) are used where the ST has them, they do not depend on the layout. Layout dependent: " # @ pound ^ \ .
// The C64 has no Help, Undo, Delete, Insert, F9, F10: RUN/STOP = Undo, shift + pound = Help (S15; was C= + RUN/STOP), C= + F1 = F9, C= + F3 = F10,
// shift + DEL = Insert, RESTORE = Delete (so CTRL + C= + RESTORE is the ST's Ctrl + Alt + Del warm reset, done by TOS),
// left-arrow = Esc, CTRL = Control, C= = Alternate (held back while a C= layer key is used), HOME = ClrHome (shift + HOME: ClrHome as well, without the
// ST shift). Placeholders (S12, 24 Nov): shift + 0 and shift + RESTORE make a plain 'x' (the C64 keycaps have no symbol there).
// S12: st_kdelay (below, same file) sits between this table and the IKBD: the ST shift lines (and Alternate) go out at once, every other key
// follows only after the shift lines have been quiet for T, so the IKBD's matrix scan always sees the shift state BEFORE the key.
// The table is one function (ent) so that S12 can correct a position after the board test; tb_keys.v checks every printed symbol
// for both layouts against an independent character model of the two ST keymaps.
`timescale 1ns / 1ps
module st_keys (
    input  wire [63:0]  keys,
    input  wire         restore,
    input  wire         layout,
    input  wire [63:0]  ks_use,        // S12: per key: 1 = the key is held, use the shift state latched when it went down (st_klatch); 0 = the live shift
    input  wire [63:0]  ks_lat,
    output wire [119:0] matrix_ext
);
    localparam [6:0] NONE = 7'd127;
    // ST key positions (idx*8 + bit, ps2.sv)
    localparam [6:0] K_A=37, K_B=62, K_C=54, K_D=46, K_E=44, K_F=53, K_G=60, K_H=61, K_I=68, K_J=69, K_K=70, K_L=77, K_M=71,
                     K_N=63, K_O=75, K_P=76, K_Q=36, K_R=51, K_S=45, K_T=52, K_U=67, K_V=55, K_W=43, K_X=47, K_Y=59, K_Z=39;
    localparam [6:0] K_1=34, K_2=41, K_3=42, K_4=49, K_5=50, K_6=57, K_7=58, K_8=65, K_9=66, K_0=73;
    localparam [6:0] K_F1=8, K_F2=16, K_F3=24, K_F4=32, K_F5=40, K_F6=48, K_F7=56, K_F8=64, K_F9=72, K_F10=80;
    localparam [6:0] K_RET=93, K_SP=79, K_ESC=33, K_BS=89, K_TAB=35;
    localparam [6:0] K_KPMUL=113, K_KPPLUS=117, K_KPLP=104, K_KPRP=105;
    localparam [6:0] K_MINUS=74, K_EQ=81, K_LBR=83, K_RBR=84, K_BSL=92, K_SEMI=85, K_APO=94, K_COMMA=78, K_DOT=86, K_SLASH=95;
    localparam [6:0] K_HELP=88, K_UNDO=96, K_INS=91, K_DEL=90, K_HOME=98, K_UP=97, K_DN=100, K_LT=99, K_RT=101;
    localparam [6:0] K_LSH=13, K_RSH=31, K_CTRL=4, K_ALT=22;

    localparam [1:0] N = 2'd0, U = 2'd1, F = 2'd2;

    // one entry: {mode, position}. i = C64 matrix index, s = a C64 shift is held, lay = layout.
    function [8:0] ent(input [5:0] i, input s, input lay);
        reg [6:0] p;
        reg [1:0] m;
        begin
            p = NONE; m = N;
            case (i)
            6'd0:  begin p = s ? K_X : K_BS; m = s ? U : N; end                      // DEL / S12: shift + DEL = placeholder x (was Insert)
            6'd1:  p = K_RET;
            6'd2:  begin p = s ? K_LT : K_RT; m = s ? U : N; end                     // CRSR RT / LT
            6'd3:  begin p = s ? K_F8 : K_F7; m = s ? U : N; end
            6'd4:  begin p = s ? K_F2 : K_F1; m = s ? U : N; end
            6'd5:  begin p = s ? K_F4 : K_F3; m = s ? U : N; end
            6'd6:  begin p = s ? K_F6 : K_F5; m = s ? U : N; end
            6'd7:  begin p = s ? K_UP : K_DN; m = s ? U : N; end                     // CRSR DN / UP
            6'd8:  begin                                                              // 3 / #
                       if (s && lay) begin p = K_BSL; m = U; end else p = K_3;
                   end
            6'd9:  p = K_W;   6'd10: p = K_A;  6'd11: p = K_4;  6'd12: p = K_Z;  6'd13: p = K_S;  6'd14: p = K_E;
            6'd15: p = NONE;                                                          // LSHIFT: below
            6'd16: p = K_5;   6'd17: p = K_R;  6'd18: p = K_D;
            6'd19: p = s ? K_7 : K_6;                                                 // 6 / &  (shift + 7 in both keymaps)
            6'd20: p = K_C;   6'd21: p = K_F;  6'd22: p = K_T;  6'd23: p = K_X;
            6'd24: begin if (s) begin p = K_APO; m = U; end else p = K_7; end         // 7 / '
            6'd25: p = K_Y;   6'd26: p = K_G;
            6'd27: begin if (s) begin p = K_KPLP; m = U; end else p = K_8; end        // 8 / (
            6'd28: p = K_B;   6'd29: p = K_H;  6'd30: p = K_U;  6'd31: p = K_V;
            6'd32: begin if (s) begin p = K_KPRP; m = U; end else p = K_9; end        // 9 / )
            6'd33: p = K_I;   6'd34: p = K_J;
            6'd35: begin if (s) begin p = K_X; m = U; end else p = K_0; end          // 0 / S12: shift + 0 = placeholder x (the C64 keycap has no symbol)
            6'd36: p = K_M;  6'd37: p = K_K;  6'd38: p = K_O;  6'd39: p = K_N;
            6'd40: begin p = K_KPPLUS; m = s ? U : N; end                             // +
            6'd41: p = K_P;   6'd42: p = K_L;
            6'd43: p = K_MINUS;                                                       // -
            6'd44: p = K_DOT;                                                         // . / >
            6'd45: begin                                                              // : / [
                       if (s) begin p = K_LBR; m = U; end else begin p = K_SEMI; m = F; end
                   end
            6'd46: begin                                                              // @ / S12: shift + @ = placeholder x
                       if (s) begin p = K_X; m = U; end else begin p = lay ? K_APO : K_2; m = F; end   // @ (UK shift + ', US shift + 2)
                   end
            6'd47: p = K_COMMA;                                                       // , / <
            6'd48: begin                                                              // pound / S15: shift + pound = Help (user, 5 Dec; was a placeholder x)
                       if (s) begin p = K_HELP; m = U; end
                       else if (lay) begin p = K_3; m = F; end else begin p = K_BSL; m = U; end   // pound (UK shift + 3; US: backslash)
                   end
            6'd49: begin p = s ? K_X : K_KPMUL; m = s ? U : N; end                    // * / S12: shift + * = placeholder x
            6'd50: begin if (s) begin p = K_RBR; m = U; end else p = K_SEMI; end      // ; / ]
            6'd51: begin p = s ? K_X : K_HOME; m = s ? U : N; end                              // HOME / S12: shift + HOME = ClrHome without the ST shift (Shift+ClrHome makes '7' in a text field)
            6'd52: p = NONE;                                                          // RSHIFT: below
            6'd53: begin p = s ? K_X : K_EQ; m = s ? U : N; end                      // = / S12: shift + = placeholder x (was +)
            6'd54: begin if (s) begin p = K_X; m = U; end else begin p = K_6; m = F; end end   // up-arrow = ^ (shift + 6) / S12: shifted = placeholder x (pi later)
            6'd55: p = K_SLASH;                                                       // / / ?
            6'd56: p = K_1;
            6'd57: p = K_ESC;                                                         // left-arrow
            6'd58: p = K_CTRL;
            6'd59: begin                                                              // 2 / "
                       if (s && !lay) p = K_APO; else p = K_2;                        // US: shift + ', UK: shift + 2
                   end
            6'd60: p = K_SP;
            6'd61: p = NONE;                                                          // C=: below
            6'd62: p = K_Q;
            6'd63: p = K_UNDO;                                                        // RUN/STOP
            default: p = NONE;
            endcase
            ent = {m, p};
        end
    endfunction

    wire sh      = keys[15] | keys[52];
    wire [63:0] sn = (ks_use & ks_lat) | (~ks_use & {64{sh}});   // the shift each key is read with
    wire cbm     = keys[61];
    wire lay_act = cbm & (keys[4] | keys[5]);                // C= + F1, F3 (S15: Help moved to shift + pound; C= + RUN/STOP = Alternate + Undo)
    reg  [119:0] stv;
    reg          sup, frc;
    reg  [8:0]   e;
    integer      n;
    always @(*) begin
        stv = 120'd0; sup = 1'b0; frc = 1'b0;
        for (n = 0; n < 64; n = n + 1) begin
            e = ent(n[5:0], sn[n], layout);
            if (lay_act && n == 4)  e = {N, K_F9};
            if (lay_act && n == 5)  e = {N, K_F10};
            if (keys[n] && e[6:0] != NONE) begin
                stv[e[6:0]] = 1'b1;
                if (e[8:7] == U) sup = 1'b1;
                if (e[8:7] == F) frc = 1'b1;
            end
        end
        if (restore) begin
            if (sh) begin stv[K_X] = 1'b1; sup = 1'b1; end                       // S12: shift + RESTORE = placeholder x (no Delete)
            else stv[K_DEL] = 1'b1;
        end
        stv[K_LSH] = (keys[15] & ~sup) | frc;
        stv[K_RSH] = keys[52] & ~sup;
        stv[K_ALT] = cbm & ~lay_act;
    end
    assign matrix_ext = ~stv;
endmodule


// S12 (25 Nov 2026): the shift state a key is read with is the one it had when the key went down (st_klatch). Without this, letting go of the
// C64 shift before the key (shift + ':' = '[', shift up, key still down) changed the key's meaning to ':' while it was held: a second character.
module st_klatch (
    input  wire         clk,
    input  wire [63:0]  keys,
    output wire [63:0]  held,
    output wire [63:0]  lat
);
    wire        sh = keys[15] | keys[52];
    reg  [63:0] kq = 64'd0, ls = 64'd0;
    assign held = keys & kq;                        // held for at least one clock: the latched shift is valid
    assign lat = ls;
    wire [63:0] s_eff = (held & ls) | (~held & {64{sh}});
    always @(posedge clk) begin
        kq <= keys;
        ls <= (keys & s_eff) | (~keys & ls);
    end
endmodule


// S12 (25 Nov 2026): the order of events at the IKBD. The HD6301 firmware scans the matrix at its own pace and reports the changes of one scan in
// its scan order, so changing a modifier and a key in the same clock sometimes gave TOS the key with the old shift (shift + 7 = @, shift + INS = 0,
// shift + pound = ~). Rules here (T = 40 ms, a guess: several scans of the firmware; raise it if shifted symbols are still intermittent):
//   * a key that goes up is released at once (a release makes no character, and the old key must be gone before the shift changes);
//   * a change of the modifier lines (LSHIFT, RSHIFT, Alternate) waits until T after a release that came with it, and the keys that go down
//     (new or changed) wait T after any modifier change;
//   * without a modifier change a key goes down at once;
//   * while `hold` (Freeze: the app menu is open) the inputs stay as they were: a key (C= = Alternate) let go while the machine stands still was never
//     seen as released by TOS (board 25 Nov: after the menu hotkey the keyboard was dead until C= was pressed again); the release now happens after the pause.
module st_kdelay #(
    parameter integer T = 1400000,                 // base clocks (34.483 MHz): 40.6 ms
    parameter [6:0]   LSH = 7'd13, RSH = 7'd31, ALT = 7'd22
) (
    input  wire         clk,
    input  wire         hold,                      // the machine is paused (menu open): the keys stay as they were, the release comes after the pause
    input  wire [119:0] m_in,                      // st_keys: low active
    output wire [119:0] m_out
);
    reg  [119:0] dn_q  = 120'd0;
    wire [119:0] dn    = hold ? dn_q : ~m_in;
    always @(posedge clk) dn_q <= dn;
    wire [119:0] mmask = (120'd1 << LSH) | (120'd1 << RSH) | (120'd1 << ALT);
    wire [119:0] kd    = dn & ~mmask;              // the keys that should be down
    wire [2:0]   md    = {dn[ALT], dn[RSH], dn[LSH]};
    reg  [119:0] vk = 120'd0;                      // the keys as they go out
    reg  [2:0]   vm = 3'd0;                        // the modifier lines as they go out
    reg  [20:0]  cnt = 21'd0;
    wire [119:0] rel = vk & ~kd;
    always @(posedge clk) begin
        if (cnt != 21'd0) cnt <= cnt - 21'd1;
        if (rel != 120'd0) begin
            vk <= vk & kd;
            if (md != vm) cnt <= T[20:0];
        end else if (cnt == 21'd0) begin
            if (md != vm) begin vm <= md; cnt <= T[20:0]; end
            else vk <= kd;
        end
    end
    reg [119:0] o;
    always @(*) begin
        o = vk;
        o[LSH] = vm[0]; o[RSH] = vm[1]; o[ALT] = vm[2];
    end
    assign m_out = ~o;
endmodule

// S15 (Opus, 5 Dec 2026): the left SHIFT filter (SHIFT LOCK). The host app's hotkey poll (host-app menukeys.cc menukeys_sample, and Gideon's
// keyboard_c64.cc scan) writes BLING_RX_FLAGS = 1 ... 0 around each matrix read; host/bling_keyboard.v masks a LOCKED shift lock for that time
// (keys = down | (lock & !lock_off) << 15), so c64_keys[15] blips to 'up' at every poll. A matrix-reading core never sees it; this core turns
// matrix changes into IKBD events: each blip was a SHIFT break / make pair (keys typed in a blip came out unshifted, a held key's repeat flipped
// case). Here left SHIFT (index 15, col 1 row 7; the C64's SHIFT LOCK is wired to it) is reported up only after it has read up for T clocks
// (20 ms, the X16 core's board-confirmed value, 29 Nov 2026); a real release comes 20 ms late. Every other key, right SHIFT included, passes.
module st_shlk #(
    parameter integer T = 689655                      // 20 ms at the 34.483 MHz base clock
) (
    input  wire        clk,
    input  wire [63:0] k_in,
    output wire [63:0] k_out
);
    reg [19:0] c = 20'd0;
    always @(posedge clk) begin
        if (k_in[15]) c <= T[19:0];
        else if (c != 20'd0) c <= c - 20'd1;
    end
    assign k_out = {k_in[63:16], k_in[15] | (c != 20'd0), k_in[14:0]};
endmodule
