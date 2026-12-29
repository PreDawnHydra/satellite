#!/usr/bin/env bash
# voice_own_two.sh: host and joined player talk in turn in the same room of the big world with the own echo off and strong: the own echo is heard by its owner only.
source "$(dirname "$0")/lib.sh"; source tests/live/voice.sh; trap 'down main p2 2>/dev/null' EXIT
S="$VOICE/said.raw"
vup main "$S" autoload=untitled_1 slot=${SLOT:-votvmp_like} auto=host && until_log main "fixtures: sharing" 60 && sleep 3 && vup p2 "$S" auto=menujoin:127.0.0.1 && until_log p2 "object states: .* brought" 90 || exit 1
sleep 8
set_() { echo "VotVMP.config.set('voice_mode','$2') VotVMP.config.set('voice_own','$3') VotVMP.session.voice.apply() P('set')" | lua $1 2 | grep -q set || echo "NOT SET $*"; }
ears() { sleep 6; echo "== $1"; for c in main p2; do echo "$c: $(echo 'local l=VotVMP.game.local_player():K2_GetActorLocation() P(string.format("at %.0f %.0f %.0f",l.X,l.Y,l.Z))' | lua $c 1.5 | head -1) $(python3 tests/live/levels.py "$VOICE/heard_$c.raw" 3)"; done; }
put main -2300 1300 5450; put p2 -1900 1300 5450; sleep 2
set_ main open off; set_ p2 off off; ears "host talks, echo off"
set_ main open strong; ears "host talks, echo strong"
set_ main off off; set_ p2 open off; ears "joined player talks, echo off"
set_ p2 open strong; ears "joined player talks, echo strong"
set_ p2 open off; for c in main p2; do grep -a "error in" "$(bin $c)/UE4SS.log"; alive $c; done
