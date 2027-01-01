#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
for app in .build/v3/Bloodflow.app "$@"; do
  echo "$app"
  python3 scripts/size.py "$app"
done
