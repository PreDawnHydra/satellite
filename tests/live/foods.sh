#!/usr/bin/env bash
# foods.sh <a> <b>    how far food and plants have come apart between two copies: ripeness or water, temperature or growth
source "$(dirname "$0")/lib.sh"
for c in "$1" "$2"; do cat <<'L' | lua $c 3 >/dev/null
local by=VotVMP.session.objects.core.by_h local f=io.open(require("util").mod_dir.."foods.txt","w") for _,k in ipairs{"prop_food_C","growingPlant_C"} do for _,a in ipairs(FindAllOf(k) or {}) do local o=by[VotVMPObj_FromAddress(a:GetAddress())] if o then f:write(o.id," ",k," ",k=="growingPlant_C" and a.water or a.ripeness," ",k=="growingPlant_C" and a.grow or a.Celsius,"\n") end end end f:close()
L
done
python3 -I - "$(bin "$1")/Mods/VotVMP/foods.txt" "$(bin "$2")/Mods/VotVMP/foods.txt" <<'P'
import sys
r=lambda p:{l.split()[0]:l.split() for l in open(p)}
a,b=map(r,sys.argv[1:]); n=0
for i in sorted(set(a)&set(b)):
    x,y=[float(v) for v in a[i][2:]],[float(v) for v in b[i][2:]]
    if abs(x[0]-y[0])>max(15,.04*abs(x[0])) or abs(x[1]-y[1])>max(.05,.1*abs(x[1])): n+=1; n<8 and print(i,a[i][1],x,y)
print(len(a),'and',len(b),'compared;',n,'far apart; only on one side:',sorted(set(a)^set(b))[:5])
P
