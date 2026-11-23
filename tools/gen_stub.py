#!/usr/bin/env python3
"""Port-only stub of a module, made from its real source: python3 -I gen_stub.py <file.sv> <module> > stub.v
Used by tools/check_s9.sh: st_core.v is elaborated / linted against the REAL port list of atarist_m65 (names, directions, widths),
without the 60 files behind it. Outputs are tied to 0, `output reg` becomes a plain output."""
import re, sys
src = open(sys.argv[1]).read()
mod = sys.argv[2]
m = re.search(r'\bmodule\s+' + mod + r'\b(.*?)\n\);', src, re.S)
if not m:
    sys.exit("module not found")
body = m.group(1)
# parameters
params = re.findall(r'parameter\s+(\w+)\s*=\s*([^,\n]+)', body.split('\n)\n(')[0] if '\n)\n(' in body else body)
hdr = body
ports = []
for ln in hdr.split('\n'):
    ln = re.sub(r'//.*', '', ln)
    pm = re.match(r'\s*(input|output|inout)\s+(?:reg\s+)?(?:wire\s+)?(\[[^\]]+\])?\s*(\w+)\s*,?\s*$', ln)
    if pm:
        ports.append((pm.group(1), pm.group(2) or '', pm.group(3)))
out = ['module %s #(' % mod]
out.append(',\n'.join('    parameter %s = %s' % (n, v.strip().rstrip(',')) for n, v in params))
out.append(') (')
out.append(',\n'.join('    %s %s %s' % (d, w, n) for d, w, n in ports))
out.append(');')
for d, w, n in ports:
    if d == 'output':
        out.append('    assign %s = 0;' % n)
out.append('endmodule')
print('\n'.join(out))
