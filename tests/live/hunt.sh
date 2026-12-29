#!/usr/bin/env bash
# hunt.sh <class path without _C>...   puts one creature between two players and moves them: does it go for the right one?
# Needs a running pair. The host is at A, p2 at B 60 m away; then the host leaves and p2 comes close; then p2 leaves and the host returns.
source "$(dirname "$0")/lib.sh"
X=${X:-30000}; Y=${Y:-36000}
tp() { echo "local G=VotVMP.game; local p=G.local_player(); local ks=StaticFindObject('/Script/Engine.Default__KismetSystemLibrary'); local h={}
ks:LineTraceSingle(p,{X=$2,Y=$3,Z=40000},{X=$2,Y=$3,Z=-20000},0,false,{},0,h,true,{R=0,G=0,B=0,A=0},{R=0,G=0,B=0,A=0},0)
p:K2_SetActorLocation({X=$2,Y=$3,Z=h.ImpactPoint.Z+120},false,{},true) VotVMP.game.gamemode().immortal=true p.startInvinc=true" | lua $1 1 >/dev/null; }
watch() { for _ in $(seq $1); do echo "local c=VotVMP.session.stage.core local o=c.items[HUNT or 0] for _,q in pairs(c.items) do if q.class:find(NAME,1,true) then o=q HUNT=q.id end end
if not o then P('gone') else local p=o.owner==1 and c.w.pose(o.h) or o.last local function d(i) local s=VotVMP.session.players[i].state return math.sqrt((p[1]-s.x)^2+(p[2]-s.y)^2+(p[3]-s.z)^2)/100 end
P(string.format('after %d: %.0f m from host, %.0f m from p2',o.owner,d(1),d(2))) end" | lua main 1 | grep -v "^OK"; sleep 1.5; done; }
for path in "$@"; do
  n=$(basename $path)_C; echo "=== $n"
  tp main $X $Y; tp p2 $((X+6000)) $Y; sleep 2
  { echo "NAME='$n' HUNT=nil"; cat <<L
local path="/Game/$path."..("$path"):match("[^/]+\$").."_C"; pcall(LoadAsset,path); local cls=StaticFindObject(path); local G=VotVMP.game; local gs=G.gameplay_statics(); local l=G.local_player():K2_GetActorLocation()
local tr={Rotation={X=0,Y=0,Z=0,W=1},Translation={X=l.X+1500,Y=l.Y,Z=l.Z+150},Scale3D={X=1,Y=1,Z=1}}
local a=gs:BeginDeferredActorSpawnFromClass(G.controller(),cls,tr,1,nil); gs:FinishSpawningActor(a,tr) P("made",a:IsValid())
L
  } | lua main 2 | grep -v "^OK"
  echo "- host 15 m away, p2 45 m:"; watch 4
  echo "- host walks off, p2 comes near:"; tp p2 $((X+1200)) $Y; tp main $((X-30000)) $Y; watch 9
  echo "- p2 walks off, host comes near:"; tp main $((X+500)) $Y; tp p2 $((X-30000)) $Y; watch 9
  echo "for id,q in pairs(VotVMP.session.stage.core.items) do if q.class:find('$n',1,true) then VotVMP.session.stage.core.w.destroy(q.h) end end" | lua main 1 >/dev/null; echo "for id,q in pairs(VotVMP.session.stage.core.items) do if q.class:find('$n',1,true) and q.owner==2 then VotVMP.session.stage.core.w.destroy(q.h) end end" | lua p2 1 >/dev/null
done
grep -a "error in\|cut short" "$(bin main)/UE4SS.log" "$(bin p2)/UE4SS.log" | sed 's/.*VotVMP\] //' | cut -c1-300 | sort | uniq -c | head
