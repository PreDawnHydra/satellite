#!/usr/bin/env bash
# rampage.sh <id for joiner> <id for host>: both players grab a chair and swing it through the furniture at the same
# time, from opposite sides, then let go. Prints how rough it looked on each copy and compares all objects.
source "$(dirname "$0")/lib.sh"
for c in main p2; do { echo 'FRAMES=1100'; cat tests/live/spread.lua; } | lua $c 1 | head -1; done
{ cat tests/live/player.lua; echo "beside($1,-110,0) take_hold(actor_of($1), function() walk(1,0.3,170) after(180,function() walk(-0.5,1,110) end) after(300,function() walk(0.6,-1,160) end) after(470,let_go) end)"; } | lua p2 0 >/dev/null
{ cat tests/live/player.lua; echo "beside($2,110,0) take_hold(actor_of($2), function() walk(-1,0.3,170) after(180,function() walk(0.5,1,110) end) after(300,function() walk(-0.6,-1,160) end) after(470,let_go) end)"; } | lua main 5 | head -3
tests/live/shot.sh /tmp/votvmp_a.png; sleep 14; head -3 "$(bin p2)/Mods/VotVMP/repl.out"
for c in main p2; do echo 'P(string.format("largest step %.1f cm (object %s, %s), farthest moved %.0f, highest %.0f", SPREAD.step, tostring(SPREAD.id), tostring(SPREAD.mode), SPREAD.far, SPREAD.up))' | lua $c 2 | head -1; done
sleep 3; tests/live/compare.sh main p2 | tail -7
