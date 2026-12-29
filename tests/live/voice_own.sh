#!/usr/bin/env bash
# voice_own.sh: one's own voice in the room, in a running host copy (build/voice/world.sh). Mind: a copy reads one piece of Lua at a time.
source "$(dirname "$0")/lib.sh"; source tests/live/voice.sh
set_() { echo "VotVMP.config.set('$1','$2') VotVMP.session.voice.apply()" | lua main 0.4 >/dev/null; }
at() { put main $2 $3 $4 0; sleep 4.4; echo "== $1"; echo 'P(string.format("rings %.2f s, room %.3f, echoes [%s] mouth to ear %.3f s", VotVMPVoice_Own()), "rays", VotVMP.session.voice.rays, "us", VotVMP.session.voice.cost)' | lua main 0.3 | head -1; python3 tests/live/levels.py "$VOICE/heard_main.raw" 3.4; }
D="-2300 1300 5450"
set_ voice_own off; at "off, underground room" $D
set_ voice_own soft; at "soft, underground room" $D; set_ voice_own normal; at "normal, underground room" $D; set_ voice_own strong; at "strong, underground room" $D
set_ voice_own normal; at "normal, ground floor" -1250 2907 6325; at "normal, outside" 400 2779 6325
set_ voice_mode off; at "normal, microphone off" $D; set_ voice_mode open; set_ voice_own off
grep -a "error in" "$(bin main)/UE4SS.log" | tail -3; alive main
