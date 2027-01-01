#!/bin/bash
# Install only the optional English cleanup pack. Inference never downloads files.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
root="$HOME/Library/Application Support/Bloodflow/Vedu"
model="$root/vedu-scribe-0.8b"
rev=7dced5841c58d7d6e0118c4c123f222b35057871
command -v uv >/dev/null || { echo 'Install uv first (brew install uv).' >&2; exit 1; }
mkdir -p "$model"
if [[ ! -x "$root/runtime/bin/python" ]]; then
  uv venv --python 3.12 "$root/runtime"
fi
uv pip install --python "$root/runtime/bin/python" 'mlx==0.33.0' 'mlx-lm==0.32.2' \
  'transformers==5.27.1' 'tokenizers==0.23.3'
while read -r hash name; do
  file="$model/$name"
  if [[ -f "$file" && "$(shasum -a 256 "$file" | cut -d' ' -f1)" == "$hash" ]]; then continue; fi
  if [[ -n "${VEDU_SOURCE:-}" ]]; then
    cp "$VEDU_SOURCE/$name" "$file.partial"
  else
    curl -fsSL --retry 3 "https://huggingface.co/heyvedu/vedu-scribe-0.8b/resolve/$rev/$name" -o "$file.partial"
  fi
  [[ "$(shasum -a 256 "$file.partial" | cut -d' ' -f1)" == "$hash" ]] || { echo "Invalid $name" >&2; exit 1; }
  mv "$file.partial" "$file"
done < scripts/vedu.sha256
echo "Installed Vedu Scribe in $root. Enable it in Bloodflow Settings."
