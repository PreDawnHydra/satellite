#!/usr/bin/env bash
# cpu.sh <copy> [seconds]    processor time of the game's main thread per frame. Unlike the frame time this is not hidden by the frame limit.
source "$(dirname "$0")/lib.sh"; s=${2:-10}
pat=$([ "$1" = main ] && echo 'Z:.*gamerun.WindowsNoEditor.VotV.Binaries' || echo "Z:.*gamerun.$1.WindowsNoEditor.VotV.Binaries")
P=$(pgrep -f "$pat" | head -1)
echo 'if not FRAMECOUNT then FRAMECOUNT=0 DEV_LOOP(function() FRAMECOUNT=FRAMECOUNT+1 return false end) end' | lua $1 1 >/dev/null
f() { echo 'P("F",FRAMECOUNT)' | lua $1 1 | awk '/^F/{print $2}' | tr -d '\r'; }
t() { awk '{print $14+$15}' /proc/$P/task/$P/stat; }
a=$(f $1); x=$(t); sleep $s; b=$(f $1); y=$(t)
awk -v d=$((y-x)) -v n=$((b-a)) 'BEGIN{printf "%.2f ms of processor time per frame (%d frames)\n", d*10/n, n}'
