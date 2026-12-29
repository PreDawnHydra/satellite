#!/usr/bin/env bash
# plough.sh <x> <y>: the joiner walks back and forth through whatever stands from there on; then all copies are compared
source "$(dirname "$0")/lib.sh"
for c in main p2; do lua $c 1 < tests/live/spread.lua | head -1; done
{ cat tests/live/player.lua; echo "put($1,$2,0,-15) after(25,function() walk(1,0.0,200) end) after(230,function() walk(-0.6,-0.8,100) end)  after(340,function() walk(-0.6,1,100) end)  after(450,function() walk(1,-0.3,150) end)"; } | lua p2 4 | head -1; tests/live/shot.sh /tmp/votvmp_a.png; sleep 12
for c in main p2; do echo 'P(string.format("largest step %.1f cm (object %s, %s), farthest moved %.0f, highest %.0f", SPREAD.step, tostring(SPREAD.id), tostring(SPREAD.mode), SPREAD.far, SPREAD.up))' | lua $c 1 | head -1; done
sleep 2; tests/live/compare.sh main p2 | tail -7
