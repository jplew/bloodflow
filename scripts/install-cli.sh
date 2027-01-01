#!/bin/bash
# The app owns the command implementation. Rebuilds at this path update the CLI too.
set -euo pipefail
cd "$(dirname "$0")/.."
app="${1:-$PWD/.build/v3/Bloodflow.app}"
bin="$(cd "$app/Contents/MacOS" && pwd -P)/Bloodflow"
[[ -x "$bin" ]] || { echo 'Build Bloodflow with ./build.sh first.' >&2; exit 1; }
mkdir -p "$HOME/.local/bin"
dest="$HOME/.local/bin/bloodflow"
wrapper=$(printf '#!/bin/bash\nexec %q --cli "$@"\n' "$bin")
if [[ -e "$dest" || -L "$dest" ]]; then
    if [[ ! -f "$dest" || ! -x "$dest" || "$(cat "$dest")" != "$wrapper" ]]; then
        echo "Refusing to overwrite $dest" >&2
        exit 1
    fi
else
    set -C
    printf '%s\n' "$wrapper" > "$dest"
    chmod 755 "$dest"
fi
echo "Installed $dest"
"$dest" --help
