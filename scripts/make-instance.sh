#!/usr/bin/env bash
# Creates an extra test run tree (tools/gamerun/<name>) that shares the game files via symlinks but has its own
# UE4SS folder, mod folder, config and logs. usage: scripts/make-instance.sh <name>
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; NAME="${1:?name}"
SRC="$ROOT/tools/gamerun/WindowsNoEditor"; DST="$ROOT/tools/gamerun/$NAME/WindowsNoEditor"
mkdir -p "$DST/VotV/Binaries/Win64/Mods"
ln -sfn "$(readlink -f "$SRC/Engine")" "$DST/Engine"
ln -sfn "$(readlink -f "$SRC/VotV/Content")" "$DST/VotV/Content"
S="$SRC/VotV/Binaries/Win64"; D="$DST/VotV/Binaries/Win64"
ln -sfn "$(readlink -f "$S/VotV-Win64-Shipping.exe")" "$D/VotV-Win64-Shipping.exe"
cp "$S/dwmapi.dll" "$S/UE4SS.dll" "$S/UE4SS-settings.ini" "$D/"
cp "$S/Mods/mods.txt" "$D/Mods/"
cp -r "$S/Mods/shared" "$D/Mods/" 2>/dev/null || true
echo "created $DST"
