#!/usr/bin/env bash
# grips.sh <out.png> <skin>...   a hidden host looks at the hand of a joiner. The joiner renders too: without that the game does not move the arms and
# the holder's own view of a thing is wrong. Items in ITEMS (default hammer, shovel, bucket). "-" = the default look.
source "$(dirname "$0")/lib.sh"; source tests/live/look.sh; source tests/live/life.sh; out=$1; shift; T=$(mktemp -d); down
rm -f "$(bin main)/UE4SS.log" "$(bin p2)/UE4SS.log"; offscreen main autoload=flatgrass slot=votvmp_t9 auto=host; sleep 75; setclock 12 >/dev/null; lua main 3 < tests/live/spawn_grid.lua >/dev/null; offscreen p2 auto=menujoin:127.0.0.1; sleep 90; n=0
for k in ${ITEMS:-prop_hammer prop_shovel prop_bucket}; do { cat tests/live/player.lua; cat <<L
Z=277; local p=VotVMP.game.local_player(); if p.holding_actor:IsValid() then p:throwHoldingProp() end
after(40,function() local a=nearest("${k}_C"); local l=a:K2_GetActorLocation(); put(l.X-60,l.Y,0,0) local r={}; p["Hold Object"](p,false,a,r) end) after(90,function() put(60,-100,150,0) end)
L
} | lua p2 5 >/dev/null; for s in "$@"; do [ "$s" = - ] && s=; { echo "SKIN='$s'"; cat tests/live/skin.lua; } | lua main 3 >/dev/null; { cat tests/live/player.lua; echo 'Z=277; put(-70,-190,32,-12)'; } | lua main 1 >/dev/null; sleep 1; picture main $T/$n.png 2>/dev/null; n=$((n+1)); done; done
python3 - "$out" $# $T/*.png <<'P'
import sys
from PIL import Image
o,c=sys.argv[1],int(sys.argv[2]); f=sorted(sys.argv[3:],key=lambda x:int(x.split('/')[-1][:-4])); w,h=460,560
im=Image.new('RGB',(w*c,h*((len(f)+c-1)//c)))
for i,x in enumerate(f): im.paste(Image.open(x).crop((410,100,410+w,100+h)),(w*(i%c),h*(i//c)))
im.save(o)
P
grep -a "error in" "$(bin main)/UE4SS.log" "$(bin p2)/UE4SS.log" | cut -c100-420
