#!/usr/bin/env bash
# S20: a .cor of the present app and the bitstream of an existing .cor (a new application on a gateware that is already tested; no Vivado).
#   tools/pack_app_on_bit.sh <TRX tree with cores/atarist> <old .cor> <app dir of sdk_core_app.sh> <version> <out .cor>
set -euo pipefail
T=$(cd "$1" && pwd); OLD=$(readlink -f "$2"); APP=$(readlink -f "$3"); VER=$4; OUT=$(readlink -m "$5"); W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
APPC=$(git -C "$(dirname "$0")/.." rev-parse HEAD)
cd "$T"
python3 - "$OLD" "$W/old.bit" > "$W/bitc" <<'P'
import sys; sys.path.insert(0, "tools"); sys.dont_write_bytecode = True
import cor_pack as c, hashlib
m, r = c.parse(open(sys.argv[1], "rb").read())
b = [x for x in (r.values() if isinstance(r, dict) else [t[-1] for t in r]) if isinstance(x, (bytes, bytearray)) and hashlib.sha256(x).hexdigest() == m["bit_sha256"]]
assert len(b) == 1; open(sys.argv[2], "wb").write(b[0]); print(m["bit_commit"])
P
NAME=$(sed -n -E 's/^name *= *"([^"]*)".*/\1/p' cores/atarist/mono/core.toml)
bash tools/pack_large_cor.sh --id atarist --name "$NAME" --version "$VER" --bit "$W/old.bit" --app-bin "$APP/atarist.app" --sizes cores/atarist/app/sdk.toml --heap 0 \
  --bit-commit "$(cat "$W/bitc")" --app-commit "$APPC" --out "$W/out" > "$W/log" 2>&1 || { cat "$W/log"; exit 1; }
cp "$W/out/atarist.cor" "$OUT"; python3 tools/cor_pack.py check "$OUT"
