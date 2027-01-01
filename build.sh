#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export MACOSX_DEPLOYMENT_TARGET=15.0
speech=${BLOODFLOW_MODEL:-en-km}
bash scripts/fetch.sh "$speech"
(cd .deps/asr && cargo build --offline --features c-api --release)
out=.build/v3
program="$out/program"
variant=Bloodflow
sources=(Native/*.m)
flags=(-INative -Os -fobjc-arc -fblocks)
if [[ "${1:-}" == --checks ]]; then
  variant=Checks
  sources+=(Tests/Checks.m)
  flags+=(-DBF_CHECKS)
fi
app="$out/$variant.app"
mkdir -p "$program/vendor"
resources="$app/Contents/Resources"
mkdir -p "$resources" "$app/Contents/MacOS"
(
  cd core
  blood=../.deps/blood/blood
  "$blood" check
  "$blood" test
  "$blood" build core --release --emit staticlib --emit-header ../.build/v3/core.h -o ../.build/v3/core.a
)
cp Info.plist "$app/Contents/"
cp Native/vedu.py Assets/Bloodflow.svg Assets/Bloodflow.icns "$resources/"
cp .deps/asr/LICENSE "$resources/tinyasr-LICENSE"
cp .deps/blood/{LICENSE,THIRD-PARTY-NOTICES.md,UNICODE-LICENSE.txt} "$resources/"
plutil -insert BloodflowSpeechModel -string "$speech" "$app/Contents/Info.plist"
# Reuse the v0.7 build directory without accidentally shipping two models.
rm -f "$resources/en-ru-uk.tzf"
gzip -dc ".deps/asr/models/$speech.tzf.gz" > "$resources/english.tzf"
for model in silero_vad.onnx tinypar.tpar; do
  gzip -dc ".deps/asr/models/$model.gz" > "$resources/$model"
done
# Compile the Cocoa adapter against the generated ABI. The program build
# below emits the Blood executable and owns main. It compiles the same core
# sources directly, so there is only one Blood runtime in the process.
objects=()
for source in "${sources[@]}"; do
  objects+=("$out/$(basename "$source" .m).o")
  clang "${flags[@]}" -I"$out" -I.deps/asr/include -c "$source" -o "$out/$(basename "$source" .m).o"
done
rm -f "$program/vendor/libdesktop.a"
ar rcs "$program/vendor/libdesktop.a" "${objects[@]}"
cp .deps/asr/target/release/libtinyasr.a "$program/vendor/"
rm -f "$program"/*.blood
cp core/*.blood Native/*.blood "$program/"
(
  cd "$program"
  blood=../../../.deps/blood/blood
  "$blood" check
  "$blood" build --release --opt s -o "../$variant.app/Contents/MacOS/Bloodflow"
)
strip -x "$app/Contents/MacOS/Bloodflow"
if [[ -z "${SIGN_IDENTITY:-}" && -f .deps/sign-identity ]]; then
  SIGN_IDENTITY=$(cat .deps/sign-identity)
fi
codesign --force --sign "${SIGN_IDENTITY:--}" --timestamp=none "$app"
codesign --verify --strict "$app"
echo "Built $app"
