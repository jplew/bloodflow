#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc Tests/Paste/Editor.swift -o .build/PasteEditor
swiftc Tests/Paste/main.swift Sources/Destination.swift -o .build/PasteCheck
.build/PasteCheck
