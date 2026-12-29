#!/usr/bin/env bash
# Install (or update) the mod into the r2modman/shimloader profile the real game uses on this machine.
# usage: scripts/install-local.sh [mod-dir]     remove again with: rm -r <mod-dir>/VotVMP
# The mod's own enabled.txt turns it on, so r2modman's mods.txt is left untouched. Player files
# (config.txt, servers.txt) are kept on update. Close the game first.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODS="${1:-$HOME/.config/r2modmanPlus-local/VotV/active-profile/shimloader/mod}"
[ -d "$MODS" ] || { echo "mod folder not found: $MODS" >&2; exit 1; }
[ -f "$ROOT/build/native/main.dll" ] || { echo "build first: scripts/build-native.sh" >&2; exit 1; }
DEST="$MODS/VotVMP"
mkdir -p "$DEST/dlls"
rm -rf "$DEST/Scripts"
cp -r "$ROOT/src/lua/VotVMP/Scripts" "$DEST/Scripts"
# Replace the dll by rename, never in place: a running game keeps the old file mapped.
if ! cmp -s "$ROOT/build/native/main.dll" "$DEST/dlls/main.dll"; then
  cp "$ROOT/build/native/main.dll" "$DEST/dlls/main.dll.new" && mv -f "$DEST/dlls/main.dll.new" "$DEST/dlls/main.dll"
fi
: > "$DEST/enabled.txt"
rm -f "$DEST/dev.txt" "$DEST/repl.lua" "$DEST/repl.out"     # never ship dev mode to the real game
echo "installed to $DEST"
