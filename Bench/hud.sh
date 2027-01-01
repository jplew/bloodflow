#!/bin/bash
# Run after ./build.sh in a logged-in macOS desktop session.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
dir="$root/.build/hud-bench"
base="$dir/base"
mkdir -p "$base/.build"
git archive v0.7.0 Sources core | tar xf - -C "$base"
(
  cd "$base/core"
  "$root/.deps/blood/blood" build core --release --emit staticlib --emit-header ../.build/core.h -o ../.build/libcore.a
)
compile() {
  local source=$1 label=$2 hud=$3
  shift 3
  swiftc "$@" -target arm64-apple-macosx15.0 -import-objc-header "$source/Sources/Bridge.h" \
    -I "$source/.build" -I .deps/asr/include "$hud" Bench/HUD/main.swift "$source/.build/libcore.a" -o "$dir/$label"
}
compile "$base" baseline "$base/Sources/HUD.swift" -O
# Isolate the implementation change with the same fade and optimizer.
sed 's/fade.duration = 0.060/fade.duration = 0.095/' Sources/HUD.swift > "$dir/HUD.swift"
grep -q 'fade.duration = 0.095' "$dir/HUD.swift"
compile "$root" matched "$dir/HUD.swift" -O
compile "$root" tuned Sources/HUD.swift -Osize -whole-module-optimization
variants=(baseline matched tuned)
if [[ "${BENCH_REVERSE:-0}" == 1 ]]; then variants=(tuned matched baseline); fi
for variant in "${variants[@]}"; do
  echo "$variant"
  "$dir/$variant" "${1:-20}"
done
