#!/usr/bin/env bash
# mash.sh [dev lines for the host]    the joiner first walks steadily, then hammers on the keys at random for 40 seconds (the same every time);
# the host measures the legs it really shows: how far from under the hip, and how fast they go past the body. Leaves the copies running.
source "$(dirname "$0")/lib.sh"; unset SHOW; down; rm -f "$(bin main)/UE4SS.log" "$(bin p2)/UE4SS.log"
wait_for() { for _ in $(seq 60); do grep -aq "$2" "$(bin "$1")/UE4SS.log" 2>/dev/null && return 0; sleep 2; done; echo "$1 never said: $2"; modlog "$1" 12; exit 1; }
up main autoload=flatgrass slot=votvmp_t9 auto=host "$@" || exit 1; wait_for main "fixtures: sharing"; sleep 3; up p2 auto=menujoin:127.0.0.1 || exit 1; wait_for p2 "object states: .* brought"; sleep 6
F="$(bin main)/Mods/VotVMP/legs.txt"; rm -f "$F"
lua main 1 >/dev/null <<'L'
VotVMP.game.local_player():K2_SetActorLocation({X=0,Y=-1500,Z=277},false,{},true)
local PP,U=require("puppets"),require("util") local f=io.open(U.mod_dir.."legs.txt","w") local t0=U.now_ms()
DEV_LOOP(function() local p=PP.list[2] local t=U.now_ms()-t0 if p and p.actor and p.actor:IsValid() then local m=p.actor.Mesh local r={}
 for _,b in ipairs({"thigh_R","foot_R","lowerLeg_R","thigh_L","foot_L","lowerLeg_L"}) do local l=m:GetSocketLocation(FName(b)) r[#r+1]=string.format("%.2f %.2f %.2f",l.X,l.Y,l.Z) end
 f:write(t," ",table.concat(r," "),"\n") end if t>62000 then f:close() return true end return false end)
L
{ cat tests/live/player.lua; cat <<'L'
Z=277; put(0,0,0,0); math.randomseed(77); local U=require("util"); local t0,till,dx,dy=U.now_ms(),0,1,0
DEV_LOOP(function() local t=U.now_ms()-t0; if t>54000 then P("done") return true end
 if t<12000 then local k=math.floor(t/2000)%4 dx,dy=({1,0,-1,0})[k+1],({0,1,0,-1})[k+1]
 elseif t>till then till=t+(math.random()<0.12 and 300+math.random(600) or 20+math.random(180)); dx=(math.random()<0.38 and 1 or 0)-(math.random()<0.38 and 1 or 0); dy=(math.random()<0.38 and 1 or 0)-(math.random()<0.38 and 1 or 0) end
 local p=G.local_player(); if p and (dx~=0 or dy~=0) then p:AddMovementInput({X=dx,Y=dy,Z=0},1.0,false) end return false end)
L
} | lua p2 58 | grep -v "^OK"
sleep 6; python3 -I - "$F" <<'P'
import sys, math
R = [list(map(float, l.split())) for l in open(sys.argv[1]) if len(l.split()) == 19]
if len(R) < 1500: sys.exit(f"FAIL only {len(R)} pictures")
out = {'steady': ([], [], []), 'hammering': ([], [], [])}; was = None; went = 0
for r in R:
    t = r[0]; now = []
    for i in (0, 9):
        h, f, k = r[1+i:4+i], r[4+i:7+i], r[7+i:10+i]; now.append(([f[j]-h[j] for j in range(3)], [k[j]-h[j] for j in range(3)]))
    if was and 0 < t - was[0] < 60 and (3000 < t < 11000 or 15000 < t < 52000):
        o = out['steady' if t < 11000 else 'hammering']; went += abs(r[1]-was[2][0])
        for a, b in zip(now, was[1]): o[0].append(math.hypot(a[0][0], a[0][1])); o[1].append(math.dist(a[0], b[0])); o[2].append(math.dist(a[1], b[1]))
    was = (t, now, r[1:4])
print(f"{len(R)} pictures, {len(R)/(R[-1][0]-R[0][0])*1000:.0f} a second, went {went/100:.0f} m to and fro")
q = lambda v, s: sorted(v)[min(len(v)-1, int(len(v)*s))]
for k, o in out.items(): print(f"{k:10} foot from under the hip: 99.9% {q(o[0],.999):.0f}, most {max(o[0]):.0f} cm | foot moves in one picture: 99% {q(o[1],.99):.1f}, 99.9% {q(o[1],.999):.1f}, most {max(o[1]):.1f} cm | knee: 99.9% {q(o[2],.999):.1f}, most {max(o[2]):.1f} cm")
P
