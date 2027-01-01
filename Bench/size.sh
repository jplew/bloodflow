#!/bin/bash
# Build the archived baseline twice, changing only its compiler and strip flags.
set -euo pipefail
cd "$(dirname "$0")/.."
base=$(mktemp -d "$PWD/.build/size-control.XXXXXX")
trap 'rm -rf "$base"' EXIT
git archive v0.7.0 | tar xf - -C "$base"
ln -s "$PWD/.deps" "$base/.deps"
for profile in original optimized; do
  echo "v0.7 $profile"
  if [[ "$profile" == optimized ]]; then
    sed -i '' -e 's/swiftc -O -target/swiftc -Osize -whole-module-optimization -target/' \
      -e '/^if \[\[ -z/i\
strip -x "$app/Contents/MacOS/Bloodflow"
' "$base/build.sh"
  fi
  "$base/build.sh"
  python3 scripts/size.py "$base/.build/Bloodflow.app"
done
echo "Blood-first optimized"
python3 scripts/size.py
