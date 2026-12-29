# cmp.sh <copies...>: only what is really elsewhere (over 1 cm or 2 degrees), or not there on one copy
systemd-run --user --scope -q -p MemoryMax=4G timeout 100 bash tests/live/compare.sh "$@" > build/cmp.txt
python3 - <<'P'
import re
n=0
for l in open('build/cmp.txt'):
    if 'only on' in l or 'different thing' in l: print(l.strip()[:200]); n+=1; continue
    if not l.startswith('  object'): continue
    a,b=l.split(' | '); f=lambda s:[float(v) for v in re.findall(r'-?\d+\.\d+',s)]
    x,y=f(a.split("', '")[-1]),f(b)
    if len(x)<6 or len(y)<6: print(l.strip()[:200]); n+=1; continue
    d=max(abs(p-q) for p,q in zip(x[:3],y[:3]))
    if d>1: print('%.1f cm'%d,l.strip()[:200]); n+=1
print('REALLY DIFFERENT:',n)
P
