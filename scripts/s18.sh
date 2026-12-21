#!/usr/bin/env bash
# S18/S19: the Atari ST core on MultiCore $TAG (default v0.3.6) (large core, own SDK app). Lives in the work repo; works on ~/TRX64U-MultiCore.
#   bash ~/atarist-plan/scripts/s18.sh branch   branch atarist-0.3.5 from tag v0.3.5 (fetched from git@github.com:Jondalar/TRX64U-MultiCore.git),
#                                               cores/atarist from atarist-core (rtl, vendored MegaST, patch, mono), app/ from upstream/app
#   bash ~/atarist-plan/scripts/s18.sh prep     s9 prep on atarist-0.3.5 (own rtl, mono, host copy from 0.3.5's cores/amiga1200/mono/host, checks)
#   bash ~/atarist-plan/scripts/s18.sh app      the ST's app units (CA_GROUP=atarist), log s18_out/app_test.log
#   bash ~/atarist-plan/scripts/s18.sh commit   one commit "S18: ..." (build_core.sh builds only committed state)
#   bash ~/atarist-plan/scripts/s18.sh build    s11 build on atarist-0.3.5 (run in tmux), then the artifact lines
#   bash ~/atarist-plan/scripts/s18.sh pack     0.3.x large .cor: the ST's own app from the SDK package the build made (tools/sdk_core_app.sh) + the
#                                               mono bitstream -> tools/pack_large_cor.sh -> ~/trx64-artifacts/atarist-<tree>.cor (build_core.sh does not link a large core's own app)
set -euo pipefail
PLAN=${PLAN:-$HOME/atarist-plan}
TRX=$HOME/TRX64U-MultiCore            # build_core.sh builds this tree only
TAG=${TAG:-v0.3.6}                    # S19: host 0.3.6 (was v0.3.5)
BR=atarist-${TAG#v}
SRC=${SRC:-atarist-0.3.5}              # the branch cores/atarist (vendored MegaST, patch) comes from
UP=git@github.com:Jondalar/TRX64U-MultiCore.git
D=cores/atarist
OUT="$PLAN/s18_out"; mkdir -p "$OUT"
fatal() { echo "FATAL: $*"; exit 1; }
export BR TRX PLAN

stage_branch() {
  cd "$TRX"
  [ -z "$(git status --porcelain)" ] || { git status --short | head -5; fatal "tree not clean: commit or stash first"; }
  git remote get-url upstream >/dev/null 2>&1 || git remote add upstream "$UP"
  git fetch -q upstream "refs/tags/$TAG:refs/tags/$TAG" 2>/dev/null || git fetch -q upstream tag "$TAG" || fatal "fetch $TAG from $UP"
  if git rev-parse -q --verify "refs/heads/$BR" >/dev/null; then
    git checkout -q "$BR"; echo "branch: $BR exists, on it: $(git log --oneline -1)"
  else
    git checkout -q -b "$BR" "$TAG"; echo "branch: $BR made from $TAG ($(git rev-parse --short "$TAG^{commit}"))"
  fi
  git rev-parse -q --verify "refs/heads/$SRC" >/dev/null || fatal "branch $SRC missing"
  git checkout "$SRC" -- "$D"
  rm -rf "$D/app"; cp -r "$PLAN/upstream/app" "$D/app"
  echo "branch: $D from $SRC ($(git rev-parse --short "$SRC")), app/ from the work repo"
  ls "$D"; git status --short | grep -v "^A  $D/" | head -5 || true
}

case "${1:-}" in
  branch) stage_branch ;;
  prep)   bash "$PLAN/scripts/s9.sh" prep 2>&1 | tail -15
          rm -rf "$TRX/$D/app"; cp -r "$PLAN/upstream/app" "$TRX/$D/app"; echo "prep: $D/app from the work repo's upstream/app" ;;
  app)    cd "$TRX"; CA_GROUP=atarist bash tests/coreapp/run.sh > "$OUT/app_test.log" 2>&1 \
            || { grep -E "FAIL|error:|CONTROL|stale|No such" "$OUT/app_test.log" | head -20; fatal "CA_GROUP=atarist failed (log $OUT/app_test.log)"; }
          tail -3 "$OUT/app_test.log"; echo "app: CA_GROUP=atarist green: OK" ;;
  commit) cd "$TRX"; [ "$(git branch --show-current)" = "$BR" ] || fatal "not on $BR"
          grep -qx 'host/build_mono_atarist/' .git/info/exclude 2>/dev/null || echo 'host/build_mono_atarist/' >> .git/info/exclude
          git add -A "$D"
          [ -z "$(git status --porcelain | grep -v "^[AM]  $D/")" ] || { git status --short | grep -v "$D/" | head -5; fatal "changes outside $D"; }
          git diff --cached --quiet || git commit -q -m "S18: Atari ST on MultiCore $TAG (large core, own SDK app; S16 MIDI IN, S17 ACSI hard disks, S19 RTC)"
          git log --oneline -1 ;;
  build)  bash "$PLAN/scripts/s11.sh" build ;;
  pack)   cd "$TRX"; [ "$(git branch --show-current)" = "$BR" ] || fatal "not on $BR"
          H=$(git rev-parse --short=8 HEAD)
          # the bitstream of THIS tree's build: the newest atarist_mono.bit written after HEAD's commit (build_core.sh builds in its own copy under
          # /srv/trx64-build; host/build_mono_atarist/atarist_mono.bit in the tree is a stale one of 2026-11-23: packing it gave board test 1 the old overlay)
          CT=$(git log -1 --format=%cI)
          BIT=$(find "$TRX/host" /srv/trx64-build -name 'atarist_mono.bit' -newermt "$CT" 2>/dev/null | xargs -r ls -t | head -1)
          [ -n "$BIT" ] || fatal "no atarist_mono.bit newer than HEAD ($CT): build first (find /srv/trx64-build -name atarist_mono.bit)"
          ls -l --time-style=+%F_%H:%M "$BIT" | awk '{print "pack: bit "$7" "$6" "$5" bytes"}' 
          SDK=$(find "$TRX" /srv/trx64-build "$HOME" -maxdepth 5 -name 'trx64-sdk-*.tar.gz' 2>/dev/null | xargs -r ls -t | head -1)
          [ -n "$SDK" ] || fatal "no trx64-sdk-*.tar.gz found (find ~ /srv -name 'trx64-sdk-*.tar.gz')"
          echo "pack: tree $H, sdk $SDK"
          rm -rf "$OUT/app" "$OUT/cor"; mkdir -p "$OUT/app" "$OUT/cor"
          # the RISC-V compiler is in the build image only: find the docker image that has it (as build_core.sh's app link)
          RUN=()
          if ! command -v riscv32-unknown-elf-gcc >/dev/null; then
            IMG=""
            for i in $(docker images --format '{{.Repository}}:{{.Tag}}' | grep -v '<none>'); do
              docker run --rm --entrypoint sh "$i" -c 'command -v riscv32-unknown-elf-gcc' >/dev/null 2>&1 && { IMG=$i; break; }
            done
            [ -n "$IMG" ] || fatal "no docker image with riscv32-unknown-elf-gcc (docker images)"
            SD=$(dirname "$SDK")
            RUN=(docker run --init --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -v "$TRX:$TRX" -v "$OUT:$OUT" -v "$SD:$SD:ro" -w "$TRX" --entrypoint bash "$IMG")
            echo "pack: app linked in $IMG"
          else RUN=(bash); fi
          "${RUN[@]}" tools/sdk_core_app.sh "$SDK" atarist "$OUT/app" > "$OUT/app.log" 2>&1 || { tail -15 "$OUT/app.log"; fatal "sdk_core_app.sh (log $OUT/app.log)"; }
          ls -l "$OUT/app/atarist.app" | awk '{print "pack: app "$5" bytes"}'
          kv() { sed -n -E "s/^$1 *= *\"?([^\"#]*[^\" #])\"? *(#.*)?$/\1/p" cores/atarist/mono/core.toml | head -1; }
          NAME=$(kv name); VER=$(kv version); HEAP=$(kv heap); HEAP=${HEAP:-0}
          [ -n "$NAME" ] && [ -n "$VER" ] || fatal "name/version not found in cores/atarist/mono/core.toml"
          echo "pack: name '$NAME' version $VER heap $HEAP"
          HA=(); [ "$HEAP" != 0 ] && HA=(--heap "$HEAP")
          bash tools/pack_large_cor.sh --id atarist --name "$NAME" --version "$VER" --bit "$BIT" --app-bin "$OUT/app/atarist.app" \
              --sizes cores/atarist/app/sdk.toml --bit-commit "$(git rev-parse HEAD)" --app-commit "$(git rev-parse HEAD)" "${HA[@]}" --out "$OUT/cor" \
              > "$OUT/pack.log" 2>&1 || { tail -15 "$OUT/pack.log"; fatal "pack_large_cor.sh (log $OUT/pack.log)"; }
          python3 tools/cor_pack.py check "$OUT/cor/atarist.cor" | head -3
          cp "$OUT/cor/atarist.cor" "$HOME/trx64-artifacts/atarist-$H.cor"
          ls -l "$HOME/trx64-artifacts/atarist-$H.cor" | awk '{print "pack: "$9" "$5" bytes"}'; sha256sum "$HOME/trx64-artifacts/atarist-$H.cor" ;;
  *) fatal "stage: branch | prep | app | commit | build | pack" ;;
esac
