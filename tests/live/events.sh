#!/usr/bin/env bash
# events.sh <seconds each> <event>...   starts events one after another on a running host + p2 (hidden copies only) and compares.
source "$(dirname "$0")/lib.sh"; source tests/live/stage.sh
gap=$1; shift
for e in "$@"; do
  event main "$e"; sleep "$gap"
  r=$(stage_same main p2); n=$(echo "$r" | tail -1)
  echo "$e | $n | $(stage p2 | awk '$2==2' | wc -l) run by p2 | $(echo "$r" | head -n -1 | cut -c1-150 | head -4 | paste -sd';')"
  case "$n" in "0 and"*|*"and 0 on"*) echo "STOPPED RESPONDING"; break;; esac
done
grep -a "error in\|failed" "$(bin main)/UE4SS.log" "$(bin p2)/UE4SS.log" | sed 's/.*VotVMP\] //' | cut -c1-300 | sort | uniq -c | head
