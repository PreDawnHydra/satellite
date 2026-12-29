#!/usr/bin/env bash
# voice_alone_join.sh: a copy that talks alone, joins and leaves: the host hears it only in between, and alone its microphone is shut. Open field, so no echo is right here; indoors: voice_own_two.sh.
source "$(dirname "$0")/lib.sh"; source tests/live/voice.sh; trap 'down main p2 2>/dev/null' EXIT
vup main "" autoload=flatgrass auto=host || exit 1; vup p2 "$VOICE/said.raw" autoload=flatgrass || exit 1
until_log main "hosting on port" 25; until_log p2 "in map flatgrass" 25; sleep 3
state() { echo "== $1"; echo 'P("session", tostring(VotVMP.session.mode), "sign", VotVMP.session.voice.talking(), "own", VotVMP.config.get("voice_own"), "answers", VotVMPVoice_Answers(), "microphone", select(5, VotVMPVoice_State()) and "open" or "shut")' | lua p2 1.2 | head -1; python3 tests/live/levels.py "$VOICE/heard_p2.raw" 3; }
echo 'VotVMP.config.set("voice_mode","open") VotVMP.config.set("voice_own","strong") VotVMP.session.voice.apply()' | lua p2 1.2 >/dev/null; put p2 0 0 277; put main 200 0 277; sleep 5; state "p2 alone"
echo "host before"; python3 tests/live/levels.py "$VOICE/heard_main.raw" 3
echo 'VotVMP.session.join("127.0.0.1:7790")' | lua p2 1.2 >/dev/null; until_log p2 "joined the game" 10; sleep 1; put p2 0 0 277; put main 200 0 277; sleep 6; state "p2 joined"; echo "host hears"; hears main 2 | cut -c1-140
echo 'VotVMP.session.leave()' | lua p2 1.2 >/dev/null; sleep 5; state "p2 left, alone again"; echo "host after"; python3 tests/live/levels.py "$VOICE/heard_main.raw" 3
echo 'VotVMP.config.set("voice_own","off")' | lua p2 1.2 >/dev/null
for c in main p2; do grep -a "error in" "$(bin $c)/UE4SS.log"; alive $c; done
