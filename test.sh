#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
say -v Samantha -o .build/test.aiff "The quick brown fox jumps over the lazy dog. Please send the meeting notes tomorrow morning."
afconvert -f WAVE -d LEI16@48000 .build/test.aiff .build/test.wav
swiftc -target arm64-apple-macosx15.0 -import-objc-header Sources/Bridge.h \
  -I .build -I .deps/asr/include Sources/{Recognition,HUD,Shortcuts,Destination,History}.swift Tests/main.swift \
  .build/libcore.a .deps/asr/target/release/libtinyasr.a -o .build/check
.build/check
swiftc Tests/HotKey/main.swift Sources/PasteShortcut.swift -o .build/hotkey-test
.build/hotkey-test
.build/Bloodflow.app/Contents/MacOS/Bloodflow --transcribe .build/test.wav | tee .build/transcript.log
grep -Eiq '^[0-9].*fox' .build/transcript.log
grep -Eiq '^Final: .*fox.*meeting' .build/transcript.log
echo "Passed offline streaming and final recognition"
python3 - <<'PY'
import wave
with wave.open(".build/quiet.wav", "wb") as out:
    out.setparams((1, 2, 48000, 0, "NONE", "NONE"))
    out.writeframes(bytes(48000 * 2 * 2))
PY
.build/Bloodflow.app/Contents/MacOS/Bloodflow --transcribe .build/quiet.wav > .build/quiet.log
grep -qx 'Final: ' .build/quiet.log
echo "Passed silence check"
