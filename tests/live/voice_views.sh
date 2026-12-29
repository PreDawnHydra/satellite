#!/usr/bin/env bash
# voice_views.sh: is a voice as loud and from the same side in third person view and on a vehicle as in first person?
source "$(dirname "$0")/lib.sh"; source tests/live/voice.sh; M=("$VOICE/said2.raw" "$VOICE/said2.raw")
[ -s "${M[0]}" ] || { echo "make build/voice/said2.raw first (tests/native/voice_speech.cpp)"; exit 1; }
trap 'down main p2 2>/dev/null' EXIT; down main p2 2>/dev/null
vup main "${M[0]}" autoload=flatgrass slot=votvmp_vv auto=host || exit 1; until_log main "fittings: sharing" || exit 1
{ echo 'NX=1 NY=1 OX=0 OY=600 CLASSES={"ATV"}'; cat tests/live/spawn_grid.lua; } | lua main 3 >/dev/null
vup p2 "${M[1]}" auto=menujoin:127.0.0.1 || exit 1; until_log p2 "fittings: .* shared" || exit 1; sleep 5
say_() { echo "$2" | lua $1 1 >/dev/null; }
# told <what>: the host hears the joiner, the joiner hears the host
told() { sleep 4.5; echo "== $1"; echo "host   $(hears main 2 | tr '\n' ' ')"; echo "joiner $(hears p2 1 | tr '\n' ' ')"; }
put main 0 0 277 0; put p2 0 -400 277 0; told "side by side, first person"
say_ main 'VotVMP.view.toggle()'; told "host in third person, from behind"
say_ main 'VotVMP.config.set("view_camera","front")'; told "host in third person, from the front"
say_ main 'VotVMP.config.set("view_camera","behind"); VotVMP.game.gameplay_statics():SetGamePaused(VotVMP.game.controller(),false)'
{ cat tests/live/player.lua; echo 'Z=277'; cat tests/live/mount.lua; } | lua main 6 | grep riding; put p2 0 200 277 0; told "host on a vehicle, third person"
say_ main 'VotVMP.view.toggle()'; told "host on a vehicle, first person"
say_ main 'FindFirstOf("ATV_C"):dismount()'; put main 0 200 277 0; sleep 1
{ cat tests/live/player.lua; echo 'Z=277'; cat tests/live/mount.lua; } | lua p2 6 | grep riding; told "joiner on the vehicle"
grep -a "error in" "$(bin main)/UE4SS.log" "$(bin p2)/UE4SS.log" | cut -c1-300 | head
