#!/usr/bin/env bash
# ties.sh <ms> <id>...: host and joiner take the same item, alternately one of them <ms> earlier. The earlier must win.
source "$(dirname "$0")/lib.sh"
q(){ { cat tests/live/player.lua; echo "$2"; } | lua $1 ${3:-2} | grep -v "^OK" | tr -d '\r'; }
gap=$1; shift; early=p2
for id in "$@"; do
  q main "beside($id,-90,40)" 0; q p2 "beside($id,90,40)" 1; sleep 1
  T=$(echo 'P("T",string.format("%d",require("util").now_ms()+4000))' | lua main 1 | tr -d '\r' | awk '/^T/{print $2}')
  for c in main p2; do t=$T; [ $c = $early ] || t=$((T+gap)); { cat tests/live/player.lua; echo "TAKE_AT=$t ID=$id HOW='collect'"; cat tests/live/race.lua; } | lua $c 0 >/dev/null; done
  sleep 6; echo "first: $early | host $(q main 'P(bag())' 1) | joiner $(q p2 'P(bag())' 1)"
  [ $early = p2 ] && early=main || early=p2
done
tests/live/compare.sh main p2 | tail -1
