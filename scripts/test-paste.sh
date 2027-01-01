#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
test -f .build/v3/core.h || ./build.sh
clang -fobjc-arc -framework AppKit Tests/Paste/Editor.m -o .build/v3/PasteEditor
clang -fobjc-arc -framework AppKit -framework ApplicationServices -framework CoreGraphics -INative -I.build/v3 Tests/Paste/Check.m Native/Target.m .build/v3/core.a -o .build/v3/PasteCheck
.build/v3/PasteCheck
