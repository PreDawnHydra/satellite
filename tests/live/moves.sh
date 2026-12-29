#!/usr/bin/env bash
# moves.sh [dev lines for the host, such as lag=80 jitter=40 loss=5: it acts on what a copy receives]    the joiner walks, runs, jumps, turns, looks and crouches;
# compares where they really were with the body the host sees, after finding out how much later the host sees it.
# EYES=1: the joiner has third person view on.  Leaves the copies running.
source "$(dirname "$0")/lib.sh"; source tests/live/look.sh; source tests/live/life.sh; unset SHOW; T=$(mktemp -d); down
rm -f "$(bin main)/UE4SS.log" "$(bin p2)/UE4SS.log"; ${HOST:-up} main autoload=flatgrass slot=votvmp_t9 auto=host "$@"; sleep 72; up p2 auto=menujoin:127.0.0.1; sleep 75
[ -n "$EYES" ] && echo 'VotVMP.view.on=true' | lua p2 1 >/dev/null
echo 'VotVMP.game.local_player():K2_SetActorLocation({X=0,Y=-900,Z=277},false,{},true) local ST=require("steps") local play=ST.play ST.play=function(...) HEARD=(HEARD or 0)+1 return play(...) end local PP=require("puppets") local f=io.open(require("util").mod_dir.."seen.txt","w") local n=0 DEV_LOOP(function() n=n+1 local p=PP.list[2] if p and p.actor and p.actor:IsValid() then local l,r=p.actor:K2_GetActorLocation(),p.actor:K2_GetActorRotation() local m=p.actor.Mesh:K2_GetComponentLocation() f:write(string.format("%d %.2f %.2f %.2f %.2f %.2f %.2f\n",require("util").now_ms(),l.X,l.Y,l.Z,r.Yaw,p.pos and p.pos.pitch or 0,m.Z)) end if n==1 then T1=require("util").now_ms() end if n>1500 then SEENFPS=math.floor(1500000/(require("util").now_ms()-T1)) f:close() return true end return false end)' | lua main 1 >/dev/null
{ cat tests/live/player.lua; cat <<'L'
Z=277; put(0,0,0,0); local p=G.local_player(); local pc=G.controller(); local U=require("util")
local function K(e,k) p[e](p,{KeyName=FName(k)}) end
local f=io.open(U.mod_dir.."real.txt","w") local n,yaw,dx,dy=0,0,0,0
local at={ [60]=function() dx=1 end, [160]=function() dy=1 end, [230]=function() dx,dy=-1,0 end, [300]=function() K("InpActEvt_jump_K2Node_InputActionEvent_21","SpaceBar") end,
 [306]=function() K("InpActEvt_jump_K2Node_InputActionEvent_20","SpaceBar") end, [380]=function() dx=0 end, [440]=function() K("InpActEvt_crouch_K2Node_InputActionEvent_18","LeftControl") end,
 [520]=function() dx,dy=0,-1 end, [600]=function() dx,dy=0,0 end, [640]=function() K("InpActEvt_crouch_K2Node_InputActionEvent_19","LeftControl") end, [720]=function() dx=1 dy=-1 end, [800]=function() dx,dy=0,0 end }
DEV_LOOP(function() n=n+1 if at[n] then at[n]() end if dx~=0 or dy~=0 then p:AddMovementInput({X=dx,Y=dy,Z=0},1,false) end
 if n>800 and n<1000 then yaw=(yaw+4)%360 end pc:SetControlRotation({Pitch=math.sin(n/40)*50,Yaw=yaw,Roll=0})
 local l,r,c=p:K2_GetActorLocation(),{Yaw=G.body_yaw or p:K2_GetActorRotation().Yaw},p.CapsuleComponent:GetScaledCapsuleHalfHeight()
 f:write(string.format("%d %.2f %.2f %.2f %.2f %.2f %.2f\n",U.now_ms(),l.X,l.Y,l.Z,r.Yaw,pc:GetControlRotation().Pitch,c)) if n==500 then P("crouched: half height",c,"input",p.input_crouch,"place",l.Z) end if not OS then OS=require('steps').play require('steps').play=function(...) TURNS=(TURNS or 0)+1 return OS(...) end end if p.step>1000 and not PEND then OWNSTEPS=(OWNSTEPS or 0)+1 end PEND=p.step>1000 if c<60 and p.step<(LASTSTEP or 0) and LASTSTEP<1000 then CREPT=(CREPT or 0)+1 end LASTSTEP=p.step if n>1100 then f:close() return true end return false end)
L
} | lua p2 24 | grep -v "^OK"
sleep 6; echo 'P("feet that landed there:",(OWNSTEPS or 0)+(TURNS or 0),"of these on the spot",TURNS,"and by the game itself, creeping",CREPT or 0)' | lua p2 1 | head -1; echo 'P("steps heard here:",HEARD or 0,"pictures a second:",SEENFPS)' | lua main 1 | head -1; cp "$(bin main)/Mods/VotVMP/seen.txt" $T/; cp "$(bin p2)/Mods/VotVMP/real.txt" $T/
python3 - $T <<'P'
import sys,bisect,math
rd=lambda n:[list(map(float,l.split())) for l in open(sys.argv[1]+'/'+n)]
R,S=rd('real.txt'),rd('seen.txt'); t=[r[0] for r in R]
def at(x):
    i=bisect.bisect(t,x)
    if i==0 or i>=len(R): return None
    a,b=R[i-1],R[i]; k=(x-a[0])/max(1,b[0]-a[0]); d=(b[4]-a[4]+180)%360-180
    return [a[j]+(b[j]-a[j])*k for j in range(4)]+[a[4]+d*k,a[5]+(((b[5]-a[5]+180)%360)-180)*k,a[6]+(b[6]-a[6])*k]
def cost(off):
    e=[math.dist(p[1:3],s[1:3]) for s in S[::3] for p in [at(s[0]-off)] if p]; return sum(e)/len(e) if len(e)>200 else 1e9
span=(S[0][0]-t[-1],S[-1][0]-t[0]); best=min((cost(o),o) for o in range(int(span[0]),int(span[1]),100)); best=min((cost(best[1]+d),best[1]+d) for d in range(-150,151,5)); off=best[1]
print('samples',len(S),'mean distance %.1f cm'%best[0])
late=[(int(p[0]-t[0]),round((p[3]-p[6])-(s[3]-85),1)) for s in S for p in [at(s[0]-off)] if p and abs((p[3]-p[6])-(s[3]-85))>5]; print('feet off by over 5 cm in',len(late),'pictures',late[:8]) if late else None
rows=[(p,s) for s in S for p in [at(s[0]-off)] if p]; T0=t[0]
def q(v,f): v=sorted(v); return v[int((len(v)-1)*f)]
phase=[('standing',0,60),('walking and turning corners',60,300),('jumping',300,380),('crouching',440,640),('running on',720,800),('turning round',800,1000),('all',0,1100)]
for n,a,b in phase:
    lo,hi=t[a],t[min(b,len(t)-1)]; r=[(p,s) for p,s in rows if lo<=p[0]<=hi]
    if not r: continue
    print('%-28s sideways %5.1f worst %5.1f | feet %5.1f worst %5.1f | turn %4.1f worst %5.1f | look %4.1f worst %5.1f'%((n,)+sum(((q(v,.5),max(v)) for v in ([math.dist(p[1:3],s[1:3]) for p,s in r],[abs((p[3]-p[6])-(s[3]-85)) for p,s in r],[abs((p[4]-s[4]+180)%360-180) for p,s in r],[abs((p[5]-s[5]+180)%360-180) for p,s in r])),())))
P
grep -a "error in" "$(bin main)/UE4SS.log" "$(bin p2)/UE4SS.log" | cut -c1-300; rm -rf "$T"
