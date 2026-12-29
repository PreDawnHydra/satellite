#!/usr/bin/env bash
# Copies the mod (Lua scripts + native main.dll) into a test run tree.
# usage: scripts/deploy.sh <instance>   ("main" = tools/gamerun, others = tools/gamerun/<name>)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; NAME="${1:-main}"
TREE="$ROOT/tools/gamerun/${NAME}"; [ "$NAME" = "main" ] && TREE="$ROOT/tools/gamerun"
M="$TREE/WindowsNoEditor/VotV/Binaries/Win64/Mods/VotVMP"
[ -L "$M" ] && rm "$M"
mkdir -p "$M/Scripts" "$M/dlls"
rm -rf "$M/Scripts"
cp -r "$ROOT/src/lua/VotVMP/Scripts" "$M/Scripts"
[ -f "$ROOT/build/native/main.dll" ] && cp "$ROOT/build/native/main.dll" "$M/dlls/main.dll"
echo "deployed to $M"
