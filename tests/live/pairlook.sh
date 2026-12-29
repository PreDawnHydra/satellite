#!/usr/bin/env bash
# pairlook.sh <slot>    like pair.sh, but the host draws pictures (without a window), so that the joiner can be looked at
source "$(dirname "$0")/lib.sh"; source tests/live/look.sh; source tests/live/alive.sh; unset SHOW; down
rm -f "$(bin main)/UE4SS.log" "$(bin p2)/UE4SS.log"; offscreen main autoload=untitled_1 slot=$1 auto=host
until grep -aq "fixtures: sharing" "$(bin main)/UE4SS.log" 2>/dev/null; do sleep 3; done; sleep 5; up p2 auto=menujoin:127.0.0.1
for _ in $(seq 100); do grep -aq "object states: .* brought" "$(bin p2)/UE4SS.log" 2>/dev/null && break; sleep 3; done; alive main p2
echo 'P(VotVMP.session.joined and "joined" or "NOT JOINED")' | lua p2 2 | head -1
