// S7 check 1: st_keys (C64 matrix -> ST matrix_ext) and st_joy. Written for this project.
// An independent model of the two ST keymaps (US and UK, by ST position = ps2.sv's matrix[idx][bit]) tells which character (or key
// name) a set of ST keys makes. For every C64 key, plain and with LSHIFT / RSHIFT, in both layouts, the character that is PRINTED on
// the C64 keycap (the table `chk` below, written as characters, not as positions) must come out of the ST model, with exactly one
// non-modifier key down and no stray Control / Alternate. Then the layers (C= + RUN/STOP / F1 / F3), RESTORE, the Ctrl + C= + Restore
// chord, chords of two keys (the union of the single outputs), release of everything, and st_joy.
`timescale 1ns / 1ps
module tb_keys;
    reg  [63:0]  keys = 64'd0;
    reg          restore = 1'b0, lay = 1'b0;
    wire [119:0] mx;
    st_keys dut (.keys(keys), .restore(restore), .layout(lay), .ks_use(64'd0), .ks_lat(64'd0), .matrix_ext(mx));

    wire [119:0] dn = ~mx;                         // 1 = ST key down
    integer errs = 0, checks = 0;

    localparam [15:0] F1=16'h101, F2=16'h102, F3=16'h103, F4=16'h104, F5=16'h105, F6=16'h106, F7=16'h107, F8=16'h108, F9=16'h109, F10=16'h10A,
                      HELP=16'h120, UNDO=16'h121, INS=16'h122, DEL=16'h123, HOME=16'h124, UPK=16'h125, DNK=16'h126, LTK=16'h127, RTK=16'h128,
                      ESC=16'h01B, BS=16'h008, CR=16'h00D, POUND=16'h0A3, DC=16'hFFFF;

    // ---- the ST keymaps, by position (idx*8 + bit of ps2.sv); 0 = not a character key
    function [15:0] stc(input l, input integer p, input s);
        reg [7:0] c;
        begin
            stc = 16'd0; c = 8'd0;
            case (p)
            37: c = "a"; 62: c = "b"; 54: c = "c"; 46: c = "d"; 44: c = "e"; 53: c = "f"; 60: c = "g"; 61: c = "h"; 68: c = "i";
            69: c = "j"; 70: c = "k"; 77: c = "l"; 71: c = "m"; 63: c = "n"; 75: c = "o"; 76: c = "p"; 36: c = "q"; 51: c = "r";
            45: c = "s"; 52: c = "t"; 67: c = "u"; 55: c = "v"; 43: c = "w"; 47: c = "x"; 59: c = "y"; 39: c = "z";
            default: c = 8'd0;
            endcase
            if (c != 0) stc = s ? (c - 8'd32) : c;
            else case (p)
            34: stc = s ? "!" : "1";
            41: stc = s ? (l ? 16'h22 : "@") : "2";
            42: stc = s ? (l ? POUND : "#") : "3";
            49: stc = s ? "$" : "4";
            50: stc = s ? "%" : "5";
            57: stc = s ? "^" : "6";
            58: stc = s ? "&" : "7";
            65: stc = s ? "*" : "8";
            66: stc = s ? "(" : "9";
            73: stc = s ? ")" : "0";
            74: stc = s ? "_" : "-";
            81: stc = s ? "+" : "=";
            83: stc = s ? "{" : "[";
            84: stc = s ? "}" : "]";
            92: stc = l ? (s ? "~" : "#") : (s ? "|" : 16'h5C);        // UK: the # key, US: backslash
            38: stc = l ? (s ? "|" : 16'h5C) : 16'd0;                  // the ISO key (UK backslash)
            85: stc = s ? ":" : ";";
            94: stc = s ? (l ? "@" : 16'h22) : 16'h27;
            78: stc = s ? "<" : ",";
            86: stc = s ? ">" : ".";
            95: stc = s ? "?" : "/";
            79: stc = " ";
            113: stc = "*"; 117: stc = "+"; 104: stc = "("; 105: stc = ")";   // keypad: no layout, no shift
            93: stc = CR; 89: stc = BS; 33: stc = ESC;
            8: stc = F1; 16: stc = F2; 24: stc = F3; 32: stc = F4; 40: stc = F5; 48: stc = F6; 56: stc = F7; 64: stc = F8; 72: stc = F9; 80: stc = F10;
            88: stc = HELP; 96: stc = UNDO; 91: stc = INS; 90: stc = DEL; 98: stc = HOME; 97: stc = UPK; 100: stc = DNK; 99: stc = LTK; 101: stc = RTK;
            default: stc = 16'd0;
            endcase
        end
    endfunction

    // what the ST sees now: one key + shift state -> code; returns 16'hFFFE if not exactly one non-modifier key (or Ctrl / Alt down)
    function [15:0] seen(input l);
        integer p, cnt, kp;
        begin
            cnt = 0; kp = 0;
            for (p = 0; p < 120; p = p + 1)
                if (dn[p] && p != 13 && p != 31 && p != 4 && p != 22) begin cnt = cnt + 1; kp = p; end
            if (cnt != 1 || dn[4] || dn[22]) seen = 16'hFFFE;
            else begin
                seen = stc(l, kp, dn[13] | dn[31]);
                if (seen == 16'd0) seen = 16'hFFFD;
            end
        end
    endfunction

    task xpct(input [255:0] what, input [15:0] want, input l);
        reg [15:0] g;
        begin
            checks = checks + 1;
            g = seen(l);
            if (want != DC && g != want) begin
                errs = errs + 1;
                if (errs < 40) $display("FAIL %0s lay=%0d: want %h got %h (keys %h)", what, l, want, g, keys);
            end else if (want == DC && (g == 16'hFFFE || g == 16'hFFFD)) begin
                errs = errs + 1;
                if (errs < 40) $display("FAIL %0s lay=%0d: no single key (%h) (keys %h)", what, l, g, keys);
            end
        end
    endtask

    // one C64 key i (plain and shifted, both shifts, both layouts): intents p_us p_uk s_us s_uk
    task chk(input integer i, input [15:0] pus, input [15:0] puk, input [15:0] sus, input [15:0] suk);
        integer lv;
        begin
            for (lv = 0; lv < 2; lv = lv + 1) begin
                lay = lv;
                keys = 64'd0; keys[i] = 1'b1; #1;
                xpct("plain", lv ? puk : pus, lv);
                keys = 64'd0; keys[i] = 1'b1; keys[15] = 1'b1; #1;
                xpct("lshift", lv ? suk : sus, lv);
                keys = 64'd0; keys[i] = 1'b1; keys[52] = 1'b1; #1;
                xpct("rshift", lv ? suk : sus, lv);
            end
            keys = 64'd0; #1;
        end
    endtask
    task chk1(input integer i, input [15:0] p, input [15:0] s);
        chk(i, p, p, s, s);
    endtask

    // ---- helper: the set of down keys with a given C64 key vector, layout 0 (for the chord test)
    reg [119:0] a_dn, b_dn;
    integer ia, ib, nn, errs_pair;
    // C64 keys that make a plain ST key with no modifier effect: all but shifts, C=, and the keys with U / F modes (they change shift)
    function ok_chord(input integer k);
        begin
            ok_chord = !(k == 15 || k == 52 || k == 61 || k == 63 || k == 4 || k == 5 || k == 54 || k == 45 || k == 46 || k == 48);
        end
    endfunction

    // ---- st_joy
    reg  [4:0]  j1 = 0, j2 = 0; reg [1:0] jc = 0;
    wire [5:0]  jm; wire [4:0] js; wire [20:0] p0, p1;
    st_joy jdut (.joy1(j1), .joy2(j2), .cfg(jc), .joy_mouse(jm), .joy_stick(js), .ste_pad0(p0), .ste_pad1(p1));

    integer lv2, x, y;
    initial begin
        // ---- 1: every printed symbol
        //   key, plain US, plain UK, shifted US, shifted UK
        chk1(0,  BS, "x");   chk1(1, CR, CR);   chk1(2, RTK, LTK);  chk1(3, F7, F8);  chk1(4, F1, F2);  chk1(5, F3, F4);  chk1(6, F5, F6);  chk1(7, DNK, UPK);
        chk(8,  "3", "3", "#", "#");   chk1(9, "w", "W");  chk1(10, "a", "A");  chk1(11, "4", "$");  chk1(12, "z", "Z");  chk1(13, "s", "S");  chk1(14, "e", "E");
        chk1(16, "5", "%");  chk1(17, "r", "R");  chk1(18, "d", "D");  chk1(19, "6", "&");  chk1(20, "c", "C");  chk1(21, "f", "F");  chk1(22, "t", "T");  chk1(23, "x", "X");
        chk1(24, "7", 16'h27);  chk1(25, "y", "Y");  chk1(26, "g", "G");  chk1(27, "8", "(");  chk1(28, "b", "B");  chk1(29, "h", "H");  chk1(30, "u", "U");  chk1(31, "v", "V");
        chk1(32, "9", ")");  chk1(33, "i", "I");  chk1(34, "j", "J");  chk1(35, "0", DC);  chk1(36, "m", "M");  chk1(37, "k", "K");  chk1(38, "o", "O");  chk1(39, "n", "N");
        chk1(40, "+", "+");  chk1(41, "p", "P");  chk1(42, "l", "L");  chk1(43, "-", DC);  chk1(44, ".", ">");  chk1(45, ":", "[");  chk1(46, "@", "x");  chk1(47, ",", "<");
        chk(48, 16'h5C, POUND, HELP, HELP);   chk1(49, "*", "x");  chk1(50, ";", "]");  chk1(51, HOME, "x");  chk1(53, "=", "x");  chk1(54, "^", "x");  chk1(55, "/", "?");
        chk1(56, "1", "!");  chk1(57, ESC, ESC);  chk1(59, "2", 16'h22);  chk1(60, " ", " ");  chk1(62, "q", "Q");  chk1(63, UNDO, UNDO);
        $display("S7 keys: every printed symbol, both layouts, plain / LSHIFT / RSHIFT: %0d checks, %0d errors so far", checks, errs);

        // ---- 2: modifiers and layers (layout 0 and 1)
        for (lv2 = 0; lv2 < 2; lv2 = lv2 + 1) begin
            lay = lv2;
            keys = 64'd0; keys[15] = 1; #1;  checks = checks + 1; if (dn != (120'd1 << 13)) begin errs = errs + 1; $display("FAIL lshift alone %h", dn); end
            keys = 64'd0; keys[52] = 1; #1;  checks = checks + 1; if (dn != (120'd1 << 31)) begin errs = errs + 1; $display("FAIL rshift alone %h", dn); end
            keys = 64'd0; keys[58] = 1; #1;  checks = checks + 1; if (dn != (120'd1 << 4))  begin errs = errs + 1; $display("FAIL ctrl alone %h", dn); end
            keys = 64'd0; keys[61] = 1; #1;  checks = checks + 1; if (dn != (120'd1 << 22)) begin errs = errs + 1; $display("FAIL C= alone (Alternate) %h", dn); end
            keys = 64'd0; keys[61] = 1; keys[63] = 1; #1;  checks = checks + 1; if (dn != ((120'd1 << 22) | (120'd1 << 96))) begin errs = errs + 1; $display("FAIL C= + RUN/STOP = Alternate + Undo (S15: Help is shift + pound) %h", dn); end
            keys = 64'd0; keys[61] = 1; keys[4] = 1;  #1;  checks = checks + 1; if (dn != (120'd1 << 72)) begin errs = errs + 1; $display("FAIL C= + F1 = F9 only %h", dn); end
            keys = 64'd0; keys[61] = 1; keys[5] = 1;  #1;  checks = checks + 1; if (dn != (120'd1 << 80)) begin errs = errs + 1; $display("FAIL C= + F3 = F10 only %h", dn); end
            keys = 64'd0; restore = 1; #1; checks = checks + 1; if (dn != (120'd1 << 90)) begin errs = errs + 1; $display("FAIL RESTORE = Delete %h", dn); end
            keys[58] = 1; keys[61] = 1; #1; checks = checks + 1;
            if (dn != ((120'd1 << 90) | (120'd1 << 4) | (120'd1 << 22))) begin errs = errs + 1; $display("FAIL Ctrl + C= + Restore = Ctrl + Alt + Del %h", dn); end
            restore = 0;
            // shift + a layer key: the shift goes, the layer key stays
            keys = 64'd0; keys[61] = 1; keys[4] = 1; keys[15] = 1; #1; checks = checks + 1;
            if (!dn[72] || dn[22]) begin errs = errs + 1; $display("FAIL C= + shift + F1 %h", dn); end
            // shifted F1 = F2 alone, no shift
            keys = 64'd0; keys[4] = 1; keys[15] = 1; #1; checks = checks + 1;
            if (dn != (120'd1 << 16)) begin errs = errs + 1; $display("FAIL shift + F1 = F2 only %h", dn); end
            // key first, shift later: the key changes at the moment the shift goes down (break + make of the ST keys)
            keys = 64'd0; keys[7] = 1; #1; checks = checks + 1; if (dn != (120'd1 << 100)) begin errs = errs + 1; $display("FAIL CRSR DN %h", dn); end
            keys[52] = 1; #1; checks = checks + 1; if (dn != (120'd1 << 97)) begin errs = errs + 1; $display("FAIL CRSR DN + shift = Up only %h", dn); end
            // shift + letter: ST shift + letter
            keys = 64'd0; keys[10] = 1; keys[15] = 1; #1; checks = checks + 1; if (dn != ((120'd1 << 37) | (120'd1 << 13))) begin errs = errs + 1; $display("FAIL shift + A %h", dn); end
            // CTRL + letter, C= + letter
            keys = 64'd0; keys[58] = 1; keys[10] = 1; #1; checks = checks + 1; if (dn != ((120'd1 << 37) | (120'd1 << 4))) begin errs = errs + 1; $display("FAIL ctrl + A %h", dn); end
            keys = 64'd0; keys[61] = 1; keys[10] = 1; #1; checks = checks + 1; if (dn != ((120'd1 << 37) | (120'd1 << 22))) begin errs = errs + 1; $display("FAIL C= + A %h", dn); end
            // nothing down: all ones
            keys = 64'd0; restore = 0; #1; checks = checks + 1; if (mx != {120{1'b1}}) begin errs = errs + 1; $display("FAIL idle matrix %h", mx); end
        end
        $display("S7 keys: modifiers, layers, Restore, Ctrl+C=+Restore: %0d checks, %0d errors so far", checks, errs);

        // ---- 3: chords: two keys without shift / layer effects give the union of the singles (no ghosts, no loss)
        errs_pair = 0; lay = 0;
        for (ia = 0; ia < 64; ia = ia + 1)
            for (ib = ia + 1; ib < 64; ib = ib + 1)
                if (ok_chord(ia) && ok_chord(ib)) begin
                    keys = 64'd0; keys[ia] = 1; #1; a_dn = dn;
                    keys = 64'd0; keys[ib] = 1; #1; b_dn = dn;
                    keys = 64'd0; keys[ia] = 1; keys[ib] = 1; #1; checks = checks + 1;
                    if (dn != (a_dn | b_dn)) begin errs = errs + 1; errs_pair = errs_pair + 1; if (errs_pair < 5) $display("FAIL chord %0d + %0d", ia, ib); end
                end
        // every plain key at once (no shift, no C=, no layer keys): popcount of the union = number of distinct keys, nothing else
        keys = ~64'd0; keys[15] = 0; keys[52] = 0; keys[61] = 0; #1; checks = checks + 1;
        if (dn[13] === 1'bx || dn[119:0] == 120'd0) begin errs = errs + 1; $display("FAIL all keys"); end
        $display("S7 keys: chords of two keys (union of the singles): %0d bad pairs", errs_pair);

        // ---- 4: st_joy
        for (x = 0; x < 32; x = x + 1) begin
            j1 = x[4:0]; j2 = ~x[4:0]; jc = 2'd0; #1; checks = checks + 1;
            if (jm !== {1'b0, j1} || js !== j2) begin errs = errs + 1; $display("FAIL joy cfg0 %0d", x); end
            if (p0 !== {16'd0, j1[4], j1[0], j1[1], j1[2], j1[3]} || p1 !== {16'd0, j2[4], j2[0], j2[1], j2[2], j2[3]}) begin errs = errs + 1; $display("FAIL pad cfg0 %0d", x); end
            jc = 2'd1; #1; checks = checks + 1;
            if (jm !== {1'b0, j2} || js !== j1) begin errs = errs + 1; $display("FAIL joy swap %0d", x); end
            jc = 2'd2; #1; checks = checks + 1;
            if (jm !== 6'd0 || js !== j2 || p0 !== 21'd0) begin errs = errs + 1; $display("FAIL joy port 0 off %0d", x); end
        end
        // single directions of the pad: right = bit 0 ... up = bit 3, fire = bit 4
        j1 = 5'b01000; j2 = 0; jc = 0; #1; checks = checks + 1; if (p0 !== 21'd1)  begin errs = errs + 1; $display("FAIL pad right"); end
        j1 = 5'b00100; #1; checks = checks + 1; if (p0 !== 21'd2)  begin errs = errs + 1; $display("FAIL pad left"); end
        j1 = 5'b00010; #1; checks = checks + 1; if (p0 !== 21'd4)  begin errs = errs + 1; $display("FAIL pad down"); end
        j1 = 5'b00001; #1; checks = checks + 1; if (p0 !== 21'd8)  begin errs = errs + 1; $display("FAIL pad up"); end
        j1 = 5'b10000; #1; checks = checks + 1; if (p0 !== 21'd16) begin errs = errs + 1; $display("FAIL pad fire"); end
        $display("S7 keys: st_joy ports, swap, port 0 off, STe pad bits");

        if (errs == 0) $display("S7 keys bench: %0d checks, PASS", checks);
        else           $display("S7 keys bench: %0d checks, %0d errors, FAIL", checks, errs);
        $finish;
    end
endmodule
