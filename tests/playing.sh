#!/usr/bin/env bash
# The look for the user's own game: never fooled by other looks or by shells that mention it, always finds a real one. Uses a made-up name.
cd "$(dirname "$0")/.."; . scripts/playing.sh; N="Zz64-Shipping$$.exe VotV"; bad=0
look() { local n=0; for _ in $(seq 150); do playing "$N" && n=$((n+1)); sleep 0.02; done; [ $n = 0 ] || { echo "FAILED: $n of 150 looks saw a game that is not there"; return 1; }; }
bash -c "sleep 12; : $N" & S=$!; L=(); for _ in 1 2 3 4; do look & L+=($!); done; for l in "${L[@]}"; do wait $l || bad=1; done
bash -c "exec -a '$N' sleep 20" & F=$!; sleep 0.5; playing "$N" || { echo "FAILED: a running game was not seen"; bad=1; }
kill $S $F; [ $bad = 0 ] && echo "looking for the user's game: ok"; exit $bad
