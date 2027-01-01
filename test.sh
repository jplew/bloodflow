#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
./build.sh --checks
say -v Samantha -o .build/v3/test.aiff "The quick brown fox jumps over the lazy dog. Please send the meeting notes tomorrow morning."
afconvert -f WAVE -d LEI16@48000 .build/v3/test.aiff .build/v3/test.wav
afconvert -f WAVE -d LEI16@16000 .build/v3/test.aiff .build/v3/mono.wav
python3 - <<'AUDIO'
import wave
with wave.open(".build/v3/mono.wav") as f:
    assert f.getnchannels()==1
    with open(".build/v3/recover.pcm","wb") as out:
        out.write(f.readframes(f.getnframes()))
AUDIO
.build/v3/Checks.app/Contents/MacOS/Bloodflow --check
./build.sh
otool -L .build/v3/Bloodflow.app/Contents/MacOS/Bloodflow | tee .build/v3/linked.txt | grep -Ei 'libswift|SwiftUI' && exit 1
.build/v3/Bloodflow.app/Contents/MacOS/Bloodflow --transcribe .build/v3/test.wav | tee .build/v3/transcript.log
grep -Eiq '^[0-9].*fox' .build/v3/transcript.log
grep -Eiq '^Final: .*fox.*meeting' .build/v3/transcript.log
echo "Passed offline streaming and final recognition"
python3 - <<'PY'
import wave
with wave.open(".build/v3/quiet.wav", "wb") as out:
    out.setparams((1, 2, 48000, 0, "NONE", "NONE"))
    out.writeframes(bytes(48000 * 2 * 2))
PY
.build/v3/Bloodflow.app/Contents/MacOS/Bloodflow --transcribe .build/v3/quiet.wav > .build/v3/quiet.log
grep -qx 'Final: ' .build/v3/quiet.log
echo "Passed silence check"
