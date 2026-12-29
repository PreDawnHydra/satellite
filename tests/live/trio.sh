#!/usr/bin/env bash
# Events with a bad connection, somebody joining in the middle, dying and leaving. Needs a running pair (pair.sh).
source "$(dirname "$0")/lib.sh"; source tests/live/stage.sh; source tests/live/life.sh
say() { echo "--- $*"; }
show() { sleep 3; stage_same main p2 | cut -c1-170 | tail -4; [ -n "$3" ] && stage_same main p3 | cut -c1-170 | tail -4; for c in main p2 $3; do echo "$c owners: $(stage $c 3 | awk '{print $2 $3}' | sort | uniq -c | paste -sd' ')"; done; }
for e in ventCrawler tentacleBalls soltoClean picnic boarwar morningGay; do event main $e; sleep 4; done
say "two players"; show
say "p3 joins in the middle, bad connection"; rm -f "$(bin p3)/UE4SS.log"; up p3 auto=menujoin:127.0.0.1 lag=120 jitter=60 loss=5
for _ in $(seq 100); do grep -aq "object states: .* brought" "$(bin p3)/UE4SS.log" 2>/dev/null && break; sleep 3; done; modlog p3 8 | grep stage; show main p2 p3
for e in borgRozital looker_0-1 ventKnocker wisps tentacleBalls; do event main $e; sleep 4; done; say "more events"; show main p2 p3
say "p2 dies"; kill_player p2; sleep 5; life main p2 p3 | cut -c1-300; show main p2 p3
say "p3 is killed off (hard quit)"; down p3; sleep 15; life main p2 | cut -c1-250; show
say "sun-up"; setclock 5.98; sleep 8; life main p2 | cut -c1-330; show
grep -a "error in\|cut short" "$(bin main)/UE4SS.log" "$(bin p2)/UE4SS.log" "$(bin p3)/UE4SS.log" | sed 's/.*VotVMP\] //' | cut -c1-300 | sort | uniq -c | head
