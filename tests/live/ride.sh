#!/usr/bin/env bash
# ride.sh <picture folder>: host (renders without a window) watches the joiner drive on the flat map.
source "$(dirname "$0")/lib.sh"; source tests/live/look.sh; source tests/live/life.sh; S=$1; down
rm -f "$(bin main)/UE4SS.log" "$(bin p2)/UE4SS.log"; offscreen main autoload=flatgrass slot=votvmp_ride$RANDOM auto=host; sleep 75; setclock 12
{ echo 'NX=1 NY=1 OX=300 OY=0 CLASSES={"ATV"}'; cat tests/live/spawn_grid.lua; } | lua main 3; up p2 auto=menujoin:127.0.0.1; sleep 80
[ -n "$SKIN" ] && echo "VotVMP.config.set(\"skin\",\"$SKIN\")" | lua p2 1 >/dev/null
state() { for c in main p2; do cat <<'L' | lua $c 1 | grep -v "^OK"
local a=FindFirstOf("ATV_C"); local l=a:K2_GetActorLocation(); local w=a.frontWheel_L:K2_GetComponentLocation(); local b=a.backWheelRoot:K2_GetComponentLocation(); local s="" for id,x in pairs(VotVMP.session.ride.seats) do s=s..id..":"..x.kind.." " end
P(string.format("vehicle %.0f %.0f %.0f, wheels %.0f and %.0f away, brake %s drive %s lights %s fuel %.1f, seats %s",l.X,l.Y,l.Z,math.sqrt((w.X-l.X)^2+(w.Y-l.Y)^2+(w.Z-l.Z)^2),math.sqrt((b.X-l.X)^2+(b.Y-l.Y)^2+(b.Z-l.Z)^2),tostring(a.Brake),tostring(a.IsDrive),tostring(a.lights),a.fuel,s))
L
done; }
echo "--- standing"; state; { cat tests/live/player.lua; echo 'Z=277'; cat tests/live/mount.lua; } | lua p2 6 | grep -v "^OK"; { cat tests/live/player.lua; echo 'Z=277; put(300,330,-60,-14)'; } | lua main 1 >/dev/null; echo "--- mounted"; state; picture main $S/ride_a.png 2>/dev/null
echo 'JIT={} DEV_LOOP(function() local a=FindFirstOf("ATV_C"); for id,p in pairs(require("puppets").list) do local l,q=p.actor:K2_GetActorLocation(),a:K2_GetActorLocation(); JIT[#JIT+1]={q.X,q.Y,q.Z,math.sqrt((l.X-q.X)^2+(l.Y-q.Y)^2+(l.Z-q.Z)^2)} end return #JIT>300 end)' | lua main 0
cat <<'L' | lua p2 1 >/dev/null
local a=FindFirstOf("ATV_C"); local function K(e,k) a[e](a,{KeyName=FName(k)}) end if a.Brake then K("InpActEvt_atv_brake_K2Node_InputActionEvent_22","SpaceBar") end K("InpActEvt_atv_lights_K2Node_InputActionEvent_3","F") K("InpActEvt_atv_forward_K2Node_InputActionEvent_4","W")
local n=0 DEV_LOOP(function() n=n+1 if n==100 then K("InpActEvt_atv_forward_K2Node_InputActionEvent_5","W") K("InpActEvt_atv_brake_K2Node_InputActionEvent_22","SpaceBar") end return n>100 end)
L
sleep 0; picture main $S/ride_b.png 2>/dev/null; sleep 2; lua main 2 <<'L' | grep -v "^OK"
local worst,mn,mx=0,1e9,0 for i=2,#JIT do local a,b=JIT[i-1],JIT[i]; worst=math.max(worst,math.sqrt((a[1]-b[1])^2+(a[2]-b[2])^2)); mn=math.min(mn,b[4]) mx=math.max(mx,b[4]) end P(string.format("seen by the host: moved %.0f cm, largest step %.1f cm, rider to vehicle %.1f..%.1f cm",math.abs(JIT[#JIT][1]-JIT[1][1]),worst,mn,mx))
L
echo "--- driven"; state; echo 'FindFirstOf("ATV_C"):dismount()' | lua p2 3 >/dev/null; echo "--- got off"; state; picture main $S/ride_c.png 2>/dev/null
grep -a "error in" "$(bin main)/UE4SS.log" "$(bin p2)/UE4SS.log" | cut -c100-420
