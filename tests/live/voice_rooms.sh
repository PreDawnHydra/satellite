#!/usr/bin/env bash
# voice_rooms.sh: what rooms of different size and material make of one's own voice, in a running host copy in the big world (vup with autoload=untitled_1).
. tests/live/lib.sh; . tests/live/voice.sh
set_() { echo "VotVMP.config.set('$2','$3') VotVMP.session.voice.apply() P('set')" | lua $1 2 | grep -q set || echo "NOT SET $*"; }
at() { put main $2 $3 $4 0; sleep 6; echo "== $1"; echo 'local r={VotVMPVoice_Room()} for i=1,#r do r[i]=string.format("%.2f",r[i]) end P("rings", table.concat(r," ",1,7), "loud", r[8], "across", r[9], "open", r[10], "rays", VotVMP.session.voice.rays, "us", string.format("%.0f",VotVMP.session.voice.cost))' | lua main 1.5 | head -1; python3 tests/live/levels.py "$VOICE/heard_main.raw" 3; }
set_ main voice_mode open; set_ main voice_own normal
at deep -2300 1300 5450; at "one level up" -900 2300 5900; at "ground floor" -1250 2907 6325; at outside 400 2779 6325; at "outside 2" -3300 1300 6300; at "deep again" -2300 1300 5450
