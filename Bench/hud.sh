#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./build.sh --checks
# Optionally pass a prebuilt v0.7 or Blood-first HUD benchmark executable.
for pass in 1 2; do
  if [[ "$pass" == 1 && -n "${1:-}" ]]; then "$1" 20; fi
  echo "Native pass $pass"
  .build/v3/Checks.app/Contents/MacOS/Bloodflow --bench
  if [[ "$pass" == 2 && -n "${1:-}" ]]; then "$1" 20; fi
done
