# Creatures and events: source tests/live/lib.sh first. REAL WORLD CONTENT: hidden copies only, never on a monitor.
#   stage <copy>              one line per actor on the stage: id owner real|husk class x y z state-size
#   stage_same <a> <b>        compares two copies (order, owners, places, states)
#   event <host copy> <name>  starts an event of the game's calendar
stage() { cat <<'L' | lua $1 "${2:-3}" | grep -a "^[0-9]" | sort -n; }
local c = VotVMP.session.stage.core
if not c then P("no stage") return end
for id, o in pairs(c.items) do
  local p = o.h and c.w.pose(o.h) or { 0, 0, 0 }
  P(string.format("%d %d %s %s %.0f %.0f %.0f %d", id, o.owner, o.h and (o.owner == VotVMP.session.my_id and "real" or "husk") or "none", o.class:match("[^%.]+$"), p[1], p[2], p[3], o.h and #c.w.export(o.h, true) or 0))
end
L
stage_same() { python3 -I - <(stage $1) <(stage $2) <<'E2'
import sys
def rd(f): return {l.split()[0]:l.split()[1:] for l in open(f) if len(l.split())>=8}
a,b=rd(sys.argv[1]),rd(sys.argv[2]); bad=0
for k in sorted(set(a)|set(b),key=int):
    if k not in a or k not in b: print('ONLY',('first' if k in a else 'second'),k,a.get(k) or b.get(k)); bad+=1; continue
    x,y=a[k],b[k]; d=max(abs(float(p)-float(q)) for p,q in zip(x[3:6],y[3:6]))
    if x[0]!=y[0] or x[2]!=y[2] or d>150 or 'none' in (x[1],y[1]) or (x[1]=='real')==(y[1]=='real')and len(sys.argv)<4 and x[1]=='real': print('DIFF',k,x,y,round(d)); bad+=1
print(len(a),'and',len(b),'on stage,',bad,'different')
E2
}
event() { echo "VotVMP.session.stage.run_event('$2')" | lua $1 1 >/dev/null; }
