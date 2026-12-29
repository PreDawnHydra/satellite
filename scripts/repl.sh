#!/usr/bin/env bash
# dev helper: run a Lua snippet (stdin) inside a running test instance and print its output
# usage: scripts/repl.sh <instance> [wait-seconds] < snippet.lua
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; NAME="$1"; WAIT="${2:-2}"
TREE="$ROOT/tools/gamerun/${NAME}"; [ "$NAME" = "main" ] && TREE="$ROOT/tools/gamerun"
M="$TREE/WindowsNoEditor/VotV/Binaries/Win64/Mods/VotVMP"
: > "$M/repl.out"; { echo "-- $(date +%s%N)"; cat; } > "$M/repl.tmp"; mv "$M/repl.tmp" "$M/repl.lua"
sleep "$WAIT"; cat "$M/repl.out"
