#!/usr/bin/env bash
# Copies the mod (Lua scripts + native main.dll) into a test run tree.
# DEPLOY_FROM=<folder with Scripts and dlls> puts an older version there instead, to see whether something was different in it.
# usage: scripts/deploy.sh <instance>   ("main" = tools/gamerun, others = tools/gamerun/<name>)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; NAME="${1:-main}"
TREE="$ROOT/tools/gamerun/${NAME}"; [ "$NAME" = "main" ] && TREE="$ROOT/tools/gamerun"
M="$TREE/WindowsNoEditor/VotV/Binaries/Win64/Mods/VotVMP"
[ -L "$M" ] && rm "$M"
mkdir -p "$M/Scripts" "$M/dlls"
rm -rf "$M/Scripts"
cp -r "${DEPLOY_FROM:-$ROOT/src/lua/VotVMP}/Scripts" "$M/Scripts"
DLL="${DEPLOY_FROM:+$DEPLOY_FROM/dlls/main.dll}"; DLL="${DLL:-$ROOT/build/native/main.dll}"
[ -f "$DLL" ] && cp "$DLL" "$M/dlls/main.dll"
echo "deployed to $M"
