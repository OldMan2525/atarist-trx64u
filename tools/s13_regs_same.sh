#!/usr/bin/env bash
# S13 (Opus): the upstream app's atarist_regs.h (upstream/app/lib, names through drvtab.h) against the shared app's coreapp/atarist_regs.h: every AS_* name with the same value.
#   tools/s13_regs_same.sh <TRX64U-MultiCore checkout (for tools/descrec.py)>
set -euo pipefail
R="$(cd "$(dirname "$0")/.." && pwd)"; T="$1"; W=$(mktemp -d)
python3 "$T/tools/descrec.py" drivers "$R/upstream/app/gateware.toml" "$W/drv" >/dev/null
names=$(grep -o '^#define AS_[A-Z0-9_]*' "$R/coreapp/atarist_regs.h" | awk '{print $2}')
gen() { { echo "#include <cstdio>"; echo "#include \"$1\""; echo "int main(){"; for n in $names; do echo "printf(\"$n %lu\\n\", (unsigned long)($n));"; done; echo "}"; } > "$W/$2.cc"; }
gen "$R/coreapp/atarist_regs.h" old; gen "$R/upstream/app/lib/atarist_regs.h" new
g++ -std=c++17 -o "$W/old" "$W/old.cc" && g++ -std=c++17 -I"$W/drv" -o "$W/new" "$W/new.cc"
"$W/old" > "$W/old.txt"; "$W/new" > "$W/new.txt"
if diff "$W/old.txt" "$W/new.txt"; then echo "s13_regs_same: $(wc -l < "$W/old.txt") names, the same values: PASS"; else echo "s13_regs_same: FAIL"; exit 1; fi
