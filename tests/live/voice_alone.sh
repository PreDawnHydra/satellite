#!/usr/bin/env bash
# voice_alone.sh: all of voice chat is shut while playing alone, whatever the settings; the own echo works while hosting with nobody there. The key is pressed for real (window on the hidden display). SLOT: a save of the big world, in the copy's prefix.
source "$(dirname "$0")/lib.sh"; source tests/live/voice.sh; trap 'down main p2 2>/dev/null' EXIT
set_() { echo "VotVMP.config.set('$1','$2') VotVMP.session.voice.apply() P('set')" | lua main 1.5 | grep -q set || echo "NOT SET: $1 $2"; }
look() { echo "== $1"; echo 'local a={VotVMPVoice_State()} P("sign", VotVMP.session.voice.talking(), "microphone", a[5], "speakers", a[6], "session", tostring(VotVMP.session.mode), "packets waiting", (VotVMPVoice_Take()) and "YES" or "none", "own", VotVMP.config.get("voice_own"), "echo gain", select(2, VotVMPVoice_Own()))' | lua main 1.5 | head -1; python3 tests/live/levels.py "$VOICE/heard_main.raw" 3; }
: > "$VOICE/heard_main.raw"      # what an earlier run left there is not what is heard now
D="-2300 1300 5450"
vwindow main "${1:-$VOICE/said.raw}" autoload=untitled_1 slot=${SLOT:-votvmp_like}; for i in $(seq 70); do echo 'P(VotVMP.game.local_player() and VotVMP.game.map_name())' | lua main 0.3 2>/dev/null | grep -q untitled_1 && break; sleep 1; done; sleep 12
W=$(key search --name "Voices of the Void" | tail -1); key windowfocus $W
set_ voice_key 66; set_ voice_mode open; set_ voice_own strong; put main $D; sleep 6; look "alone, own echo strong: all shut, silence"
set_ voice_mode push; key keydown b; sleep 4.5; look "alone, key held: all shut, silence"; key keyup b
set_ voice_mode open; set_ voice_own normal; echo 'VotVMP.session.host()' | lua main 1 >/dev/null; until_log main "hosting on port" 15; put main $D; sleep 6; look "hosting, nobody else"
set_ voice_mode push; sleep 4; look "hosting, key up: silence"; key keydown b; sleep 4.5; look "hosting, key held"; key keyup b; set_ voice_mode open
echo 'VotVMP.session.leave()' | lua main 1 >/dev/null; sleep 6; look "session left: all shut, silence"
echo 'VotVMPVoice_Set("myself",1)' | lua main 1 >/dev/null; sleep 5; look "microphone test alone: heard"; echo 'VotVMPVoice_Set("myself",0)' | lua main 1 >/dev/null; sleep 4; look "test over: all shut"
echo 'VotVMP.session.host()' | lua main 1 >/dev/null; sleep 5; put main $D; sleep 6; look "hosting again: heard"
set_ voice_own off; sleep 4; look "hosting, own echo off: silence"
grep -a "\[VotVMP\] voice\|error in" "$(bin main)/UE4SS.log" | cut -c1-200; alive main
