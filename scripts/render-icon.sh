#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/Bloodflow.iconset
clang -fobjc-arc -framework AppKit Assets/Icon.m -o .build/render-icon
.build/render-icon
iconutil -c icns .build/Bloodflow.iconset -o Assets/Bloodflow.icns
