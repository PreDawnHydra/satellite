#!/usr/bin/env bash
# gives_way.sh    a hidden copy has to be gone within seconds once the user's own game runs (here a stand-in with its name), and none may start then.
source "$(dirname "$0")/lib.sh"; unset SHOW; n() { pgrep -f "VotV-Win64-Shipping.exe -windowed" | wc -l; }; bad=0
down; up main autoload=flatgrass || exit 1; sleep 20; [ "$(n)" -gt 0 ] || { echo "FAIL the copy did not start"; exit 1; }
bash -c 'exec -a "Win64-Shipping.exe VotV" sleep 30' & F=$!; for s in $(seq 10); do sleep 1; [ "$(n)" = 0 ] && break; done
[ "$(n)" = 0 ] && echo "gone after $s s" || { echo "FAIL still running after 10 s"; bad=1; }
up main 2>/dev/null; sleep 3; [ "$(n)" = 0 ] && echo "none starts meanwhile" || { echo "FAIL a copy started next to the user's game"; bad=1; }
kill $F; down; exit $bad
