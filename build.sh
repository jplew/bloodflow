#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export MACOSX_DEPLOYMENT_TARGET=15.0
speech=${BLOODFLOW_MODEL:-en-ru-uk}
bash scripts/fetch.sh "$speech"
(cd .deps/asr && cargo build --offline --features c-api --release)
app=.build/Bloodflow.app
resources="$app/Contents/Resources"
mkdir -p "$resources" "$app/Contents/MacOS"
(
  cd core
  blood=../.deps/blood/blood
  "$blood" check
  "$blood" test
  "$blood" build core --release --emit staticlib --emit-header ../.build/core.h -o ../.build/libcore.a
)
cp Info.plist "$app/Contents/"
cp .deps/asr/LICENSE "$resources/tinyasr-LICENSE"
cp .deps/blood/{LICENSE,THIRD-PARTY-NOTICES.md,UNICODE-LICENSE.txt} "$resources/"
plutil -insert BloodflowSpeechModel -string "$speech" "$app/Contents/Info.plist"
# Reuse the v0.7 build directory without accidentally shipping two models.
rm -f "$resources/en-ru-uk.tzf"
gzip -dc ".deps/asr/models/$speech.tzf.gz" > "$resources/english.tzf"
for model in silero_vad.onnx tinypar.tpar; do
  gzip -dc ".deps/asr/models/$model.gz" > "$resources/$model"
done
swiftc -Osize -whole-module-optimization -target arm64-apple-macosx15.0 -import-objc-header Sources/Bridge.h \
  -I .build -I .deps/asr/include Sources/*.swift .build/libcore.a \
  .deps/asr/target/release/libtinyasr.a -o "$app/Contents/MacOS/Bloodflow"
strip -x "$app/Contents/MacOS/Bloodflow"
if [[ -z "${SIGN_IDENTITY:-}" && -f .deps/sign-identity ]]; then
  SIGN_IDENTITY=$(cat .deps/sign-identity)
fi
codesign --force --sign "${SIGN_IDENTITY:--}" --timestamp=none "$app"
codesign --verify --strict "$app"
echo "Built $app"
