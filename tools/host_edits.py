#!/usr/bin/env python3
"""S20: the Atari ST's edits of its host copy (cores/atarist/mono/host), used by mk_host.py; every edit must match exactly once.
    host_edits.py <host dir>          edit pix_layer.v and av_rgb.v in place (stand-alone use: the benches)

pix_layer.v
  1. A write of PX_FRONT drops a flip that is still armed (PX_BACK), and reports it as done. Before, the armed flip was carried out at the next
     frame start and put the OLD picture's buffer under the NEW picture's geometry. The ST's own picture repairs that with its next flip; the
     Viking's has one buffer and never flips, so it stayed corrupted (four ST frames of 640 x 400 read as 1280 wide) until the next reset.
  2. RGB565 pictures up to 1280 pixels wide (was 960: the Viking's right 320 columns were cut and the rest stretched 4:3). A line of 160 words fits
     the 256-word slot of the unsmoothed layout; vertical smoothing (128-word slots) stays for lines up to 1024 pixels. Format 2 keeps 960.
av_rgb.v
  3. The same width for the A/V port, and a source up to 1080 lines fitted (2 .. 5 source lines a row, was 2 or 3; the Vectrex core's edit)."""
import os, sys


def one(t, a, b, what):
    n = t.count(a)
    if n != 1:
        sys.exit("host_edits: %s: expected exactly one match, found %d: %r" % (what, n, a[:90]))
    return t.replace(a, b)


PIX = [
    ("        if (p_front[2] != p_front[1]) c_front <= r_front;\n",
     "        // ST S20: a new shown buffer replaces a flip that is still armed (and that flip counts as done, nobody waits for it)\n"
     "        if (p_front[2] != p_front[1]) begin\n"
     "            c_front <= r_front;\n"
     "            if (flip_req) begin flip_req <= 1'b0; flip_tgl <= ~flip_tgl; flip_seen <= p_back[2]; end\n"
     "        end\n"),
    ("    reg [9:0]  f_w;\n", "    reg [10:0] f_w;                     // ST S20: up to 1280 (format 1)\n"),
    ("    wire [9:0]  f_wc = (c_w > 16'd960) ? 10'd960 : c_w[9:0];\n",
     "    wire [10:0] f_wmax = fmt2_new ? 11'd960 : 11'd1280;      // ST S20: 160 words of format 1, 240 of format 2: both fit a 256-word slot\n"
     "    wire [10:0] f_wc = (c_w > {5'd0, f_wmax}) ? f_wmax : c_w[10:0];\n"),
    ("c_ctrl[6] && {6'd0, f_wc} <= c_ow;\n", "c_ctrl[6] && {5'd0, f_wc} <= c_ow;\n"),
    ("(!fmt2_new || f_wc <= 10'd512);\n", "(f_wc <= (fmt2_new ? 11'd512 : 11'd1024));\n"),
    ("            f_hd0  <= $signed({5'd0, f_wc});\n", "            f_hd0  <= $signed({4'd0, f_wc});\n"),
    ("            f_hd1  <= $signed({5'd0, f_wc}) -", "            f_hd1  <= $signed({4'd0, f_wc}) -"),
    ("            f_hd2  <= $signed({5'd0, f_wc}) -", "            f_hd2  <= $signed({4'd0, f_wc}) -"),
    ("{1'b0, f_w[9:3]} + (f_w[2:0] != 3'd0);\n", "f_w[10:3] + (f_w[2:0] != 3'd0);\n"),
    ("            dv_num <= {1'b0, f_w, 10'd0}; dv_d <= f_ow;\n", "            dv_num <= {f_w, 10'd0}; dv_d <= f_ow;\n"),
    ("        reg [9:0]  ridx;\n", "        reg [10:0] ridx;\n"),
    (": (f_fmt2 ? ridx[9:2] : {1'b0, ridx[9:3]});\n", ": (f_fmt2 ? ridx[9:2] : ridx[10:3]);\n"),
    ("ridx <= 10'd0; hacc <= 15'sd0; hcnt <= f_ow - 12'd1; stp0", "ridx <= 11'd0; hacc <= 15'sd0; hcnt <= f_ow - 12'd1; stp0"),
    ("ridx <= f_hsm ? 10'd1 : 10'd0;", "ridx <= f_hsm ? 11'd1 : 11'd0;"),
    ("                ridx <= ridx + {8'd0, hq};\n", "                ridx <= ridx + {9'd0, hq};\n"),
]
AV = [
    ("    reg [9:0]  c_w = 10'd0;\n", "    reg [10:0] c_w = 11'd0;                              // ST S20: up to 1280 (format 1)\n"),
    ("c_w <= (r_w > 16'd960) ? 10'd960 : r_w[9:0];",
     "c_w <= (r_ctrl[3:1] == 3'd2) ? ((r_w > 16'd960) ? 11'd960 : r_w[10:0]) : ((r_w > 16'd1280) ? 11'd1280 : r_w[10:0]);"),
    ("    reg [9:0]  f_w = 10'd0;\n", "    reg [10:0] f_w = 11'd0;\n"),
    ("{1'b0, c_w[9:3]} + {7'd0, c_w[2:0] != 3'd0};\n", "c_w[10:3] + {7'd0, c_w[2:0] != 3'd0};\n"),
    ("&& c_w != 10'd0 &&", "&& c_w != 11'd0 &&"),
    ("    wire        k3   = f_two && (vt >= {3'b000, f_rows});\n",
     "    // ST S20: 2 .. 5 source lines a row (one more for every f_rows the accumulator still holds): 1024 lines in 224 / 272 rows. The factors are\n"
     "    // registered: vacc changes once a line, they are used at the next line's request\n"
     "    wire [11:0] r1   = {3'b000, f_rows}, r2 = {2'b00, f_rows, 1'b0};\n"
     "    reg         x1 = 1'b0, x2 = 1'b0, x3 = 1'b0;\n"
     "    always @(posedge clk) begin x1 <= f_two && vt >= r1; x2 <= f_two && vt >= r2; x3 <= f_two && vt >= r2 + r1; end\n"
     "    wire [11:0] vsub = x3 ? r2 + r1 : x2 ? r2 : x1 ? r1 : 12'd0;\n"),
    (" + (k3 ? st16 : 23'd0);\n", " + (x3 ? {st16[25:4], 1'b0} + st16 : x2 ? {st16[25:4], 1'b0} : x1 ? st16 : 23'd0);\n"),
    ("if (f_two) vacc <= k3 ? vt - {3'b000, f_rows} : vt;", "if (f_two) vacc <= vt - vsub;"),
    ("    reg [9:0]  pidx = 10'd0;\n", "    reg [10:0] pidx = 11'd0;\n"),
    ("    wire [11:0] hsum = hacc + {2'b00, f_w};\n", "    wire [11:0] hsum = hacc + {1'b0, f_w};\n"),
    ("pidx <= 10'd0; hacc", "pidx <= 11'd0; hacc"),
    ("pidx <= pidx + 10'd1;", "pidx <= pidx + 11'd1;"),
    ("f_fmt2 ? pidx[9:2] : {1'b0, pidx[9:3]};", "f_fmt2 ? pidx[9:2] : pidx[10:3];"),
]


def edit(host):
    for name, edits in (("pix_layer.v", PIX), ("av_rgb.v", AV)):
        p = os.path.join(host, name)
        t = open(p).read()
        for a, b in edits:
            t = one(t, a, b, name)
        open(p, "w").write(t)
    print("host_edits: pix_layer.v %d, av_rgb.v %d edits" % (len(PIX), len(AV)))


if __name__ == "__main__":
    edit(sys.argv[1])
