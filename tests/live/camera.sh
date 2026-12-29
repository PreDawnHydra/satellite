#!/usr/bin/env bash
# camera.sh [copy]: third person view while paused, switched while paused, and with something close behind.
source "$(dirname "$0")/lib.sh"; C=${1:-p3}; down $C 2>/dev/null; rm -f "$(bin $C)/UE4SS.log"
up $C autoload=flatgrass slot=votvmp_cam || exit 1
for _ in $(seq 60); do grep -aq "in map flatgrass" "$(bin $C)/UE4SS.log" 2>/dev/null && break; sleep 2; done; sleep 5
bad=0
# far = how far the remembered picture is from the player's eyes (paused, that is what is drawn)
far() { lua $C 1 <<'L' | tr -d "\r" | grep -oE "^far -?[0-9]+ .*"
local G=VotVMP.game; local cm,p=G.controller().PlayerCameraManager,G.local_player(); local a,e=cm.CameraCachePrivate.POV.Location,p.Camera:K2_GetComponentLocation()
if not G.gameplay_statics():IsGamePaused(G.controller()) then a=cm.ViewTarget.POV.Location end
local f=VotVMP.view.figure()
P(string.format("far %.0f len %.0f target %s",math.sqrt((a.X-e.X)^2+(a.Y-e.Y)^2+(a.Z-e.Z)^2), f and f.len or -1, tostring(cm.ViewTarget.Target:IsValid())))
L
}
expect() { local r; r="$(far)"; set -- "$1" "$2" "$3" "$r" $r; if [[ "${5:-}" = far && "${6:-}" -ge $2 && "${6:-}" -le $3 && "$4" = *"target true"* ]]; then echo "ok    $1: $4"; else echo "WRONG $1: ${4:-nothing}, wanted $2 to $3"; bad=1; fi; }
do_() { echo "$1" | lua $C 1.5 >/dev/null; }
pause() { do_ "VotVMP.game.gameplay_statics():SetGamePaused(VotVMP.game.controller(),$1)"; }
expect "first person" 0 5; do_ 'VotVMP.view.toggle()'; expect "third person" 230 270
pause true; expect "paused" 230 270; do_ 'VotVMP.view.toggle()'; expect "off while paused" 0 5
do_ 'VotVMP.view.toggle()'; expect "on while paused" 230 270; do_ 'VotVMP.config.set("skin","halo_ce_master_chief")'; expect "other character while paused" 230 270
pause false; expect "going on" 230 270
{ echo 'NX=1 NY=1 OX=300 OY=0 CLASSES={"ATV"}'; cat tests/live/spawn_grid.lua; } | lua $C 3 >/dev/null
{ cat tests/live/player.lua; echo 'Z=277; put(300,0,0,0)'; } | lua $C 2 >/dev/null
for i in 1 2 3; do expect "in the middle of something, eyes instead of chest" 0 12; done
{ cat tests/live/player.lua; echo 'Z=277; put(-300,-300,0,0)'; } | lua $C 2 >/dev/null; expect "free again" 230 270
do_ 'VotVMP.view.toggle()'; expect "first person again" 0 5
grep -a "error in" "$(bin $C)/UE4SS.log" && bad=1; down $C 2>/dev/null; exit $bad
