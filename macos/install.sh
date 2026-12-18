#!/bin/bash
set -eu
cd "$(dirname "$0")"
./build.sh
app="$HOME/Applications/EasyRemote.app"
mkdir -p "$HOME/Applications"
if [[ -e "$app" ]] && [[ "$(defaults read "$app/Contents/Info" CFBundleIdentifier)" != bd.anwar.easyremote ]]; then
    echo "Another app occupies $app." >&2
    exit 1
fi
rsync -a --delete .build/EasyRemote.app/ "$app/"
codesign --verify --deep --strict "$app"

cli_target="$app/Contents/MacOS/EasyRemote"
if [[ -d /opt/homebrew/bin && -w /opt/homebrew/bin ]]; then
    ln -sf "$cli_target" /opt/homebrew/bin/easyremote
    printf 'Installed %s (CLI: /opt/homebrew/bin/easyremote)\n' "$app"
else
    mkdir -p "$HOME/.local/bin"
    ln -sf "$cli_target" "$HOME/.local/bin/easyremote"
    printf 'Installed %s (CLI: %s/.local/bin/easyremote)\n' "$app" "$HOME"
fi
