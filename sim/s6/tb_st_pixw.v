// S6 bench for st_pixw: a synthetic ST raster (colour 16 MHz ce / mono 32 MHz ce, MiSTer-style blanking: hblank and vblank change
// together at the start of a line) on a randomly gated machine clock (BUFGCE model: ~7 % of the clocks skipped plus bursts of
// 1..40 held clocks), the host's e_ port as a model with a random e_rdy, a DDR2 memory array. After every frame the whole
// 640 x 400 buffer the frame went to is compared with a reference computed from the raster formula and the window (not from
// the DUT). Also asserted: 32,000 words written per frame, e_ protocol (data/address stable while not taken, mask 0, wren = en
// & write, aligned), `latest`, `seq`, `quiet`, no X.
//
// Plusargs (defaults): +mode=0|1 (0 colour, 1 mono) +short=0|1 (lines that end 3 / 3 dots before the window is full)
// +rdy=<percent e_rdy> (50) +frames=<n> (5) +seed=<n> +gate=<percent of clocks that run> (93) +x0= +y0= (colour 104/41, mono 0/0)
// +switch=1 (the monitor changes at run time: frames 0,1 colour, 2,3 mono, 4,5 colour, ...; x0/y0 follow the mode: colour 104/41, mono 0/0;
// +mode, +x0, +y0 are ignored; needs +frames=6)
// +vs=0|1 (1: vblank changes with hblank at the line start as MiSTer's AtariST.sv does, 0: at the start of the line, 400 dots
// before) +starve=1 (e_rdy dead for 6000 ui clocks of every 40000 in frames 1 and 2: lines are lost and counted, no hang, frames
// from 4 on are complete again; needs +frames=8) +ctrl=1 (negative control: the reference uses x0 + 1, must FAIL).
// -Ptb_st_pixw.OVL=1 builds the DUT with the overlay and checks the strip (the bench changes `ovl` in the middle of the strip
// rows to prove that it is taken at the start of the frame).
`timescale 1ns / 1ps
module tb_st_pixw;
    parameter OVL = 0;

    integer MODE, SHORT, RDYP, NFR, SEED, GATE, X0, Y0, VSHS, STARVE, CTRL, SWITCH;
    integer HT, VT, HS, VS, VW, VH, SW;      // the raster of the monitor the generator is in now
    integer CUR;                             // 0 colour, 1 mono: the monitor the generator is in now
    initial begin
        MODE = 0; SHORT = 0; RDYP = 50; NFR = 5; SEED = 1; GATE = 93; X0 = -1; Y0 = -1; VSHS = 1; STARVE = 0; CTRL = 0; SWITCH = 0;
        if ($value$plusargs("mode=%d", MODE)) ;
        if ($value$plusargs("short=%d", SHORT)) ;
        if ($value$plusargs("rdy=%d", RDYP)) ;
        if ($value$plusargs("frames=%d", NFR)) ;
        if ($value$plusargs("seed=%d", SEED)) ;
        if ($value$plusargs("gate=%d", GATE)) ;
        if ($value$plusargs("x0=%d", X0)) ;
        if ($value$plusargs("y0=%d", Y0)) ;
        if ($value$plusargs("vs=%d", VSHS)) ;
        if ($value$plusargs("starve=%d", STARVE)) ;
        if ($value$plusargs("ctrl=%d", CTRL)) ;
        if ($value$plusargs("switch=%d", SWITCH)) ;
        if (SWITCH != 0) MODE = 0;
        if (SWITCH == 0) begin
            if (MODE == 0) begin if (X0 < 0) X0 = 104; if (Y0 < 0) Y0 = 41; end
            else begin if (X0 < 0) X0 = 0; if (Y0 < 0) Y0 = 0; end
        end
        CUR = MODE;
        set_raster(MODE);
    end
    // PAL colour with border: 848 x 283 visible, 1024 x 313 total at 16 MHz (64 us a line);
    // mono: 640 x 400 visible, 896 x 501 total at 32 MHz (28 us a line, 71.3 Hz)
    task set_raster(input integer m);
        begin
            if (m == 0) begin HT = 1024; VT = 313; HS = 100; VS = 28; VW = 848; VH = 283; SW = 741; end
            else        begin HT = 896;  VT = 501; HS = 120; VS = 40; VW = 640; VH = 400; SW = 597; end
        end
    endtask
    function integer mode_of(input integer k);     // the monitor frame k is drawn on
        begin mode_of = (SWITCH != 0) ? ((((k / 2) % 2) == 0) ? 0 : 1) : MODE; end
    endfunction
    function integer x0_of(input integer m); begin x0_of = (SWITCH != 0) ? ((m == 1) ? 0 : 104) : X0; end endfunction
    function integer y0_of(input integer m); begin y0_of = (SWITCH != 0) ? ((m == 1) ? 0 : 41) : Y0; end endfunction
    function integer vw_of(input integer m); begin vw_of = (m == 1) ? 640 : 848; end endfunction
    function integer sw_of(input integer m); begin sw_of = (m == 1) ? 597 : 741; end endfunction

    // ---------------------------------------------------------------- random numbers (one state per process)
    reg [31:0] rs_g = 32'h2545F491, rs_u = 32'h9E3779B9;
    function [31:0] rnd_g(input integer d); begin rs_g = rs_g ^ (rs_g << 13); rs_g = rs_g ^ (rs_g >> 17); rs_g = rs_g ^ (rs_g << 5); rnd_g = rs_g; end endfunction
    function [31:0] rnd_u(input integer d); begin rs_u = rs_u ^ (rs_u << 13); rs_u = rs_u ^ (rs_u >> 17); rs_u = rs_u ^ (rs_u << 5); rnd_u = rs_u; end endfunction
    function [31:0] mix(input [31:0] a);
        reg [31:0] x;
        begin x = a * 32'h9E3779B1 + 32'h7F4A7C15; x = x ^ (x >> 15); x = x * 32'h85EBCA6B; x = x ^ (x >> 13); mix = x; end
    endfunction

    // ---------------------------------------------------------------- clocks
    reg base = 1'b0;  always #14.706 base = ~base;          // 34 MHz
    reg ui_clk = 1'b0; always #6.667 ui_clk = ~ui_clk;      // 75 MHz
    reg cg_en = 1'b1, cg_lat = 1'b1;
    always @(base or cg_en) if (!base) cg_lat = cg_en;      // BUFGCE: CE is latched while the clock is low
    wire clk = base & cg_lat;
    integer stall = 0;
    always @(posedge base) begin
        if (stall > 0) begin stall = stall - 1; cg_en <= 1'b0; end
        else if ((rnd_g(0) % 100) < 2) begin stall = rnd_g(0) % 40; cg_en <= 1'b0; end
        else cg_en <= ((rnd_g(0) % 100) < GATE);
    end
    reg ph = 1'b0;
    always @(posedge clk) ph <= ~ph;
    wire ce = (CUR == 1) | ~ph;
    reg rst = 1'b1, ui_rst = 1'b1;
    integer nclk = 0;
    always @(posedge clk) begin nclk = nclk + 1; if (nclk == 20) rst <= 1'b0; end
    integer nui = 0;
    always @(posedge ui_clk) begin nui = nui + 1; if (nui == 30) ui_rst <= 1'b0; end

    // ---------------------------------------------------------------- the picture formula
    function [15:0] pix565(input integer xv, input integer yv, input integer fr, input integer mono);
        reg [31:0] h; reg [3:0] r, g, b;
        begin
            h = mix(xv + (yv << 11) + (fr << 22));
            if (mono != 0) begin r = {4{h[7]}}; g = r; b = r; end
            else begin r = h[3:0]; g = h[11:8]; b = h[19:16]; end
            pix565 = {r, r[3], g, g[3:2], b, b[3]};
        end
    endfunction
    function [63:0] vvw(input integer k);      // the four 16-bit words, word 0 leftmost
        reg [15:0] a, b, c, d;
        begin a = mix(32'h51 + k * 4 + 1); b = mix(32'h51 + k * 4 + 2); c = mix(32'h51 + k * 4 + 3); d = mix(32'h51 + k * 4 + 4); vvw = {a, b, c, d}; end
    endfunction

    // ---------------------------------------------------------------- generator (the machine's video output, on clk / ce)
    integer hc = 0, vc = 0, fr = 0;
    reg [3:0] r_o = 0, g_o = 0, b_o = 0;
    reg hbl_o = 1'b1, vbl_o = 1'b1;
    reg [63:0] ovl_o = 64'd0;
    initial ovl_o = vvw(0);
    integer xv, yv, lw;
    reg vb_state = 1'b1;
    reg [31:0] h;
    always @(posedge clk) if (!rst && ce) begin
        xv = hc - HS; yv = vc - VS;
        lw = (SHORT != 0 && yv >= 0 && (yv % 7) == 3) ? SW : VW;
        if (VSHS != 0) begin
            if (hc == HS) vb_state = !(vc >= VS && vc < VS + VH);
        end else vb_state = !(vc >= VS && vc < VS + VH);
        hbl_o <= !(hc >= HS && hc < HS + lw);
        vbl_o <= vb_state;
        if (hc >= HS && hc < HS + lw && !vb_state) begin
            h = mix(xv + (yv << 11) + (fr << 22));      // same formula as pix565 (the 565 widening is the DUT's job)
            if (CUR == 1) begin r_o <= {4{h[7]}}; g_o <= {4{h[7]}}; b_o <= {4{h[7]}}; end
            else begin r_o <= h[3:0]; g_o <= h[11:8]; b_o <= h[19:16]; end
        end else begin r_o <= 4'd0; g_o <= 4'd0; b_o <= 4'd0; end
        // the overlay words change in the middle of the strip rows of the frame
        if (OVL != 0 && vc == VS + y0_of(CUR) + 3 && hc == 0) ovl_o <= vvw(fr + 1);
        hc = hc + 1;
        if (hc == HT) begin hc = 0; vc = vc + 1; if (vc == VT) begin vc = 0; fr = fr + 1; CUR = mode_of(fr); set_raster(CUR); end end
    end

    // ---------------------------------------------------------------- DUT
    wire quiet; wire frame_tgl; wire [7:0] latest, seq; wire [15:0] overruns, short_lines;
    wire [26:0] e_addr; wire [2:0] e_cmd; wire e_en; wire e_rdy; wire [127:0] e_wdf_data; wire [15:0] e_wdf_mask; wire e_wdf_wren;
    wire [9:0] x0_in = x0_of(CUR);
    wire [8:0] y0_in = y0_of(CUR);
    localparam [31:0] FBB = 32'h00100000, FBS = 32'h00080000;
    st_pixw #(.OVERLAY(OVL), .FB_BASE(32'h01500000), .FB_STRIDE(32'h00080000)) dut (
        .clk(clk), .rst(rst), .ce(ce), .r(r_o), .g(g_o), .b(b_o), .hblank(hbl_o), .vblank(vbl_o), .mono(CUR == 1),
        .x0(x0_in), .y0(y0_in), .ovl(ovl_o),
        .quiet(quiet), .frame_tgl(frame_tgl), .latest(latest), .seq(seq), .overruns(overruns), .short_lines(short_lines),
        .fb_base(FBB), .fb_stride(FBS),
        .ui_clk(ui_clk), .ui_rst(ui_rst),
        .e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en), .e_rdy(e_rdy), .e_wdf_data(e_wdf_data), .e_wdf_mask(e_wdf_mask), .e_wdf_wren(e_wdf_wren));

    // ---------------------------------------------------------------- e_ port model + DDR2 array
    reg [127:0] mem [0:131071];                     // four buffers of 0x80000 bytes from FBB
    integer i0;
    initial for (i0 = 0; i0 < 131072; i0 = i0 + 1) mem[i0] = {8{16'hDEAD}};
    reg rdy_r = 1'b0;
    integer ucnt = 0;
    wire dead = (STARVE != 0) && (fr == 1 || fr == 2) && ((ucnt % 40000) < 6000);
    assign e_rdy = rdy_r & e_en;
    integer words = 0, words_frame = 0, errs = 0, proto = 0;
    reg        pend = 1'b0;
    reg [26:0] p_addr; reg [127:0] p_data; reg [2:0] p_cmd;
    integer widx;
    always @(posedge ui_clk) begin
        ucnt = ucnt + 1;
        // protocol: a command that was not taken stays unchanged
        if (pend && e_en && (e_addr !== p_addr || e_wdf_data !== p_data || e_cmd !== p_cmd)) begin proto = proto + 1; if (proto < 5) $display("FAIL e_ command changed while not taken"); end
        if (pend && !e_en) begin proto = proto + 1; if (proto < 5) $display("FAIL e_en dropped without e_rdy"); end
        if (!ui_rst) begin
            if (e_wdf_mask !== 16'h0000) begin proto = proto + 1; if (proto < 5) $display("FAIL mask"); end
            if (e_wdf_wren !== (e_en & (e_cmd == 3'b000))) begin proto = proto + 1; if (proto < 5) $display("FAIL wren"); end
            if (^{e_en, e_addr, e_cmd} === 1'bx) begin proto = proto + 1; if (proto < 5) $display("FAIL X on e_ port"); end
        end
        if (e_en && e_rdy) begin
            if (e_cmd !== 3'b000) begin proto = proto + 1; if (proto < 5) $display("FAIL cmd not write"); end
            if (e_addr[2:0] !== 3'b000) begin proto = proto + 1; if (proto < 5) $display("FAIL unaligned address %h", e_addr); end
            widx = (e_addr >> 3) - (FBB >> 4);
            if (widx < 0 || widx > 131071) begin proto = proto + 1; if (proto < 5) $display("FAIL write outside the buffers: unit %h", e_addr); end
            else mem[widx] = e_wdf_data;
            words = words + 1; words_frame = words_frame + 1;
            pend = 1'b0;
        end else if (e_en) begin pend = 1'b1; p_addr = e_addr; p_data = e_wdf_data; p_cmd = e_cmd; end
        else pend = 1'b0;
        rdy_r <= !dead && ((rnd_u(0) % 100) < RDYP);
    end

    // ---------------------------------------------------------------- reference and compare
    reg [4:0] gbits; reg [3:0] gn; reg [2:0] grow;
    st_font5x7 u_ref_font (.d(gn), .row(grow), .bits(gbits));
    reg [4:0] gtab [0:127];                         // glyph rows by {digit, row}, read from the font module before the run starts
    integer gd, gr;
    initial begin
        for (gd = 0; gd < 16; gd = gd + 1) for (gr = 0; gr < 8; gr = gr + 1) begin gn = gd; grow = gr; #1; gtab[gd * 8 + gr] = gbits; end
    end
    function [15:0] expect565(input integer i, input integer j, input integer k, input integer ctrl);
        integer m, x0e, y0e, srow, xs, lwid, cidx, w, d, fc;
        reg [63:0] vo; reg [15:0] wd; reg bit_; reg [3:0] nb;
        begin
            m = mode_of(k); x0e = x0_of(m) + ctrl; y0e = y0_of(m);
            srow = (m == 1) ? j : (j >> 1);
            xs = x0e + i;
            lwid = (SHORT != 0 && ((y0e + srow) % 7) == 3) ? sw_of(m) : vw_of(m);
            expect565 = (xs < lwid) ? pix565(xs, y0e + srow, k, m) : 16'h0000;
            if (OVL != 0 && srow < 8 && (i >> 4) < 20) begin
                cidx = i >> 4; w = cidx / 5; d = cidx % 5;
                bit_ = 1'b0;
                if (d != 4) begin
                    vo = vvw(k); wd = vo >> (16 * (3 - w)); nb = wd >> (4 * (3 - d));
                    fc = (i & 15) >> 1;
                    if (fc < 5) bit_ = gtab[nb * 8 + srow][4 - fc];
                end
                expect565 = bit_ ? 16'hFFFF : 16'h0000;
            end
        end
    endfunction

    integer nfr_seen = 0, cmp_frames = 0, mism = 0, skipped = 0, ov_mark = 0, wbad = 0, last_k = -1;
    integer ci, cj, kb, ux, uy, lane, wix, ehex;
    reg [15:0] got, want;
    task compare_buffer(input integer k);
        integer nm;
        begin
            nm = 0;
            for (cj = 0; cj < 400; cj = cj + 1)
                for (ci = 0; ci < 640; ci = ci + 1) begin
                    ux = ((k % 4) * 32'h40000) + cj * 640 + ci;        // 16-bit units from the buffer base
                    wix = ux >> 3; lane = ux & 7;
                    got = mem[wix][16 * lane +: 16];
                    want = expect565(ci, cj, k, CTRL);
                    if (got !== want) begin
                        nm = nm + 1;
                        if (nm <= 3) $display("  mismatch frame %0d buffer %0d row %0d col %0d: got %h want %h", k, k % 4, cj, ci, got, want);
                    end
                end
            mism = mism + nm;
            cmp_frames = cmp_frames + 1;
        end
    endtask
    task print_strip(input integer k);
        integer rr, cc; reg [8*160:1] line_, line_e;
        begin
            $display("  overlay strip of frame %0d (buffer %0d), ovl = %h (top: the buffer, bottom: the reference):", k, k % 4, vvw(k));
            for (rr = 0; rr < 8; rr = rr + 1) begin
                line_ = ""; line_e = "";
                for (cc = 0; cc < 20 * 8; cc = cc + 1) begin
                    ux = ((k % 4) * 32'h40000) + ((mode_of(k) == 1) ? rr : rr * 2) * 640 + cc * 2;
                    line_ = {line_, (mem[ux >> 3][16 * (ux & 7) +: 16] == 16'hFFFF) ? "#" : "."};
                    line_e = {line_e, (expect565(cc * 2, (mode_of(k) == 1) ? rr : rr * 2, k, 0) == 16'hFFFF) ? "#" : "."};
                end
                $display("  %0s", line_);
            end
            for (rr = 0; rr < 8; rr = rr + 1) begin
                line_e = "";
                for (cc = 0; cc < 20 * 8; cc = cc + 1)
                    line_e = {line_e, (expect565(cc * 2, (mode_of(k) == 1) ? rr : rr * 2, k, 0) == 16'hFFFF) ? "#" : "."};
                $display("  %0s", line_e);
            end
        end
    endtask

    reg frame_tgl_d = 1'b0;
    always @(frame_tgl) if (!rst && !ui_rst) begin
        kb = fr;                                    // the frame being drawn by the generator = the one reported (see header)
        if (STARVE == 0 || kb >= 4) begin
            if (STARVE == 0 && kb !== nfr_seen) begin errs = errs + 1; $display("FAIL frame reported for k=%0d, expected %0d", kb, nfr_seen); end
            if (STARVE == 0 && words_frame !== 32000) begin wbad = wbad + 1; $display("FAIL frame %0d: %0d words written, expected 32000", kb, words_frame); end
            if (latest !== (8'h80 | (kb % 4))) begin errs = errs + 1; $display("FAIL latest %h for frame %0d", latest, kb); end
            compare_buffer(kb);
            last_k = kb;
        end else skipped = skipped + 1;
        nfr_seen = nfr_seen + 1;
        words_frame = 0;
    end

    // ---------------------------------------------------------------- run and report
    integer ov3 = 0; reg ov3_set = 1'b0;           // the lines lost so far, taken once in frame 3 (after the starved frames 1 and 2)
    always @(posedge clk) if (fr == 3 && vc >= 1 && !ov3_set) begin ov3 = overruns; ov3_set = 1'b1; end
    initial begin #1; rs_g = rs_g ^ (SEED * 32'h9E3779B1); rs_u = rs_u ^ (SEED * 32'h85EBCA6B); if (rs_g == 0) rs_g = 1; if (rs_u == 0) rs_u = 1; end
    initial begin
        if (STARVE != 0) wait (fr >= NFR); else wait (nfr_seen >= NFR);
        repeat (5000) @(posedge ui_clk);
        #1;
        if (OVL != 0 && last_k >= 0) print_strip(last_k);
        if (!quiet) begin errs = errs + 1; $display("FAIL quiet is low at the end"); end
        if (STARVE == 0 && seq !== NFR[7:0]) begin errs = errs + 1; $display("FAIL seq %0d, expected %0d", seq, NFR); end
        if (STARVE == 0 && overruns !== 0) begin errs = errs + 1; $display("FAIL overruns %0d", overruns); end
        if (STARVE != 0) begin
            if (overruns == 0) begin errs = errs + 1; $display("FAIL starve did not bite: overruns 0"); end
            if (overruns !== ov3) begin errs = errs + 1; $display("FAIL lines lost after the starved frames: overruns %0d vs %0d", overruns, ov3); end
        end
        if (SHORT != 0 && short_lines == 0) begin errs = errs + 1; $display("FAIL short lines not seen"); end
        if (SHORT == 0 && short_lines !== 0) begin errs = errs + 1; $display("FAIL short_lines %0d without short lines", short_lines); end
        $display("S6 %s%s%s rdy=%0d gate=%0d x0=%0d y0=%0d vs=%0d%s%s: frames %0d (compared %0d, skipped %0d), mismatches %0d, words %0d (32000 per frame: %0s), proto %0d, overruns %0d, short_lines %0d, errors %0d | %0s",
                 (SWITCH != 0) ? "switch" : (MODE == 1) ? "mono" : "colour", (SHORT != 0) ? " short" : "", (OVL != 0) ? " overlay" : "", RDYP, GATE, x0_of(MODE), y0_of(MODE), VSHS,
                 (STARVE != 0) ? " starve" : "", (CTRL != 0) ? " ctrl" : "", nfr_seen, cmp_frames, skipped, mism, words,
                 (wbad == 0) ? "ok" : "BAD", proto, overruns, short_lines, errs,
                 (errs == 0 && mism == 0 && proto == 0 && wbad == 0 && cmp_frames > 0) ? "PASS" : "FAIL");
        $finish;
    end
    initial begin #2000000000; $display("S6 TIMEOUT: nfr_seen %0d of %0d at %0t, fr %0d", nfr_seen, NFR, $time, fr); $display("S6 | FAIL"); $finish; end
endmodule
