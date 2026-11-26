#!/usr/bin/env python3
"""S14 (Opus): host fix for a second picture that is a frame buffer (the Atari ST's Viking card, CoreDesc::alt_video with pxfmt 0).
Video::select_picture() switched the size, format and position to the alternative but kept front_, the buffer the layer is shown from: right for
the C128's VIC capture (pxfmt 3 names no buffer), wrong for a frame buffer. Now: the primary's front_ is kept while the alternative is selected,
the alternative's own fb_base is shown, and the primary's front_ comes back. Idempotent; stops with FATAL if an anchor is missing.
    python3 -I tools/s14_host.py ~/TRX64U-MultiCore"""
import sys, os
trx = sys.argv[1]
def edit(path, pairs):
    p = os.path.join(trx, path)
    s = open(p).read()
    if "S14 (atarist)" in s:
        print("s14_host: %s already done" % path)
        return
    for a, b in pairs:
        if s.count(a) != 1:
            print("FATAL: s14_host: anchor not found once in %s: %r" % (path, a[:60]))
            sys.exit(1)
        s = s.replace(a, b)
    open(p, "w").write(s)
    print("s14_host: %s edited" % path)
edit("coreapp/src/video.h", [(
    "    int pic_ = 0, prim_bx_ = 0, prim_by_ = 0;\n",
    "    int pic_ = 0, prim_bx_ = 0, prim_by_ = 0;\n"
    "    uint32_t prim_front_ = 0;                      // S14 (atarist): the primary's front buffer while a frame-buffer alternative is shown\n")])
edit("coreapp/src/video.cc", [(
    "        prim_by_ = bias_y_;\n    }\n",
    "        prim_by_ = bias_y_;\n        prim_front_ = front_;                      // S14 (atarist): the buffer the primary shows\n    }\n"),
    ("        d_ = *alt_;\n",
     "        d_ = *alt_;\n        if (!d_.pxfmt) {\n            front_ = d_.fb_base;                   // S14 (atarist): an alternative that is a frame buffer is shown from its own\n        }\n"),
    ("        d_ = prim_;\n",
     "        d_ = prim_;\n        front_ = prim_front_;                      // S14 (atarist)\n")])
