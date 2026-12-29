#!/usr/bin/env bash
# audit.sh <a> <b>     what differs between two copies: every value of every actor the level placed, summed up by kind and field.
source "$(dirname "$0")/lib.sh"
for c in "$1" "$2"; do cat <<'L' | lua $c 12 | tail -1
local f = io.open(require("util").mod_dir .. "audit.out", "wb"); local n = 0
for _, a in ipairs(FindAllOf("Actor") or {}) do if a:IsValid() then
  local cls = a:GetClass():GetFullName():match("%S+$"); local name = a:GetFName():ToString()
  if cls:find("^/Game/") and not name:find("_C_21474") then n = n + 1; f:write(cls:match("[^%.]+$"), "\t", name, "\t", VotVMPValue_All(a:GetAddress()), "\n") end
end end f:close() P(n)
L
done
python3 -I - "$(bin "$1")/Mods/VotVMP/audit.out" "$(bin "$2")/Mods/VotVMP/audit.out" <<'P'
import sys,collections,re
def rd(p):
    d={}
    for l in open(p,errors='replace'):
        q=l.rstrip('\n').split('\t',2)
        if len(q)==3: d[q[0]+' '+q[1]]=dict(e.split('=',1) for e in q[2].split('\x1f') if '=' in e)
    return d
a,b=rd(sys.argv[1]),rd(sys.argv[2]); c=collections.defaultdict(list); num=re.compile(r'-?\d+\.\d+')
def close(x,y):
    if x==y: return True
    u,v=num.findall(x),num.findall(y)
    return bool(u) and num.sub('',x)==num.sub('',y) and len(u)==len(v) and all(abs(float(p)-float(q))<=0.02*max(1,abs(float(p))) for p,q in zip(u,v))
for k in set(a)|set(b):
    if k not in a or k not in b: c[(k.split()[0],'(exists only in '+('first' if k in a else 'second')+')')].append((k,'','')); continue
    for f in a[k]:
        if not close(a[k][f],b[k].get(f,'')): c[(k.split()[0],f)].append((k,a[k][f][:60],b[k].get(f,'')[:60]))
print(len(a),len(b),'actors compared;',len(c),'kinds of difference')
for (cl,f),l in sorted(c.items(),key=lambda x:(-len(x[1]),x[0])): print(len(l),cl,f,'|',l[0][1],'|',l[0][2])
P
