#!/bin/bash
# Install or update Claude Switchboard into ~/Applications. No sudo needed.
set -euo pipefail

# Everything is inside main() so a half-downloaded script does nothing.
main() {
    local name="Claude Switchboard"
    local url="https://github.com/sidharthbhatia/claude-switchboard/releases/latest/download/ClaudeSwitchboard.zip"
    local dest="$HOME/Applications/$name.app"

    [ "$(uname)" = "Darwin" ] || { echo "This only works on macOS." >&2; exit 1; }
    [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 13 ] || { echo "macOS 13 or newer is needed." >&2; exit 1; }

    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT
    echo "Downloading $name..."
    curl -fsSL "$url" -o "$tmp/app.zip"
    ditto -x -k "$tmp/app.zip" "$tmp"
    [ -d "$tmp/$name.app" ] || { echo "The download does not contain the app." >&2; exit 1; }

    pkill -x claude-switchboard 2>/dev/null || true
    rm -rf "$dest"
    mkdir -p "$HOME/Applications"
    mv "$tmp/$name.app" "$dest"
    open "$dest"

    echo "Installed. Look for the grid of nine dots in the menu bar."
}

main "$@"
