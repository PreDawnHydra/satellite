#!/usr/bin/env bash
# pair.sh <slot> [copies]    fresh hidden host in the real world plus joiners (p2, p3 ...), returns when everybody is in
source "$(dirname "$0")/lib.sh"; unset SHOW; down; slot=$1; shift
rm -f "$(bin main)/UE4SS.log"; up main autoload=untitled_1 slot=$slot auto=host port=7777       # the port in the settings of a test copy may be left over from another test
until grep -aq "fixtures: sharing" "$(bin main)/UE4SS.log" 2>/dev/null; do sleep 3; done; sleep 5
for c in "$@"; do rm -f "$(bin $c)/UE4SS.log"; up $c auto=menujoin:127.0.0.1 port=7777; for _ in $(seq 100); do grep -aq "object states: .* brought" "$(bin $c)/UE4SS.log" 2>/dev/null && break; sleep 3; done; modlog $c 6 | grep "stage"; done
echo 'P(VotVMP.session.joined and "joined" or "NOT JOINED")' | lua "${@: -1}" 2 | head -1
