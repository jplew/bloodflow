#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
rev=388ffb2eb7d3ba39d9c6b39272f2d6a47b1dc454
fetch() {
  local sha="$1" path="$2" dst=".deps/asr/$2"
  if [[ -f "$dst" && "$(git hash-object "$dst")" == "$sha" ]]; then return; fi
  mkdir -p "$(dirname "$dst")"
  curl --retry 3 -fsSL "https://raw.githubusercontent.com/dkaraush/tinyasr/$rev/$path" -o "$dst.tmp" || return 1
  [[ "$(git hash-object "$dst.tmp")" == "$sha" ]] || return 1
  mv "$dst.tmp" "$dst"
}
speech=${1:-en-ru-uk}
hash=$(awk -v path="models/$speech.tzf.gz" '$2 == path { print $1 }' scripts/models.files)
if [[ -z "$hash" ]]; then
  echo "Unknown speech pack. See scripts/models.files" >&2
  exit 1
fi
fetch "$hash" "models/$speech.tzf.gz"
export rev
export -f fetch
xargs -P 6 -n 2 bash -ec 'fetch "$@"' _ < scripts/tinyasr.files

if [[ ! -x .deps/blood/blood ]]; then
  mkdir -p .deps/blood
  curl --retry 3 -fsSL https://github.com/anomalyco/blood/releases/download/v0.0.28/blood-0.0.28-macos-arm64.tar.gz -o .deps/blood.tgz
  echo '67037f4b13d6e8eacfd9f320dac2a02f9f6fe393263bed06d02ba281db2d9ee1  .deps/blood.tgz' | shasum -a 256 -c -
  tar xzf .deps/blood.tgz -C .deps/blood
fi
