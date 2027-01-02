#!/usr/bin/env bash
# compare.sh <copy> <copy>... : are the objects identical on these running copies? Positions to 0.02 cm.
source "$(dirname "$0")/lib.sh"
for c in "$@"; do lua "$c" ${WAIT:-3} < tests/live/state.lua > "/tmp/votvmp_state_$c.txt" & done; wait
python3 - "$@" <<'P'
import sys,re
from math import sin,cos,radians,acos,degrees
def quat(p,y,r):
    p,y,r=[radians(v)/2 for v in (p,y,r)]; sp,cp,sy,cy,sr,cr=sin(p),cos(p),sin(y),cos(y),sin(r),cos(r)
    return (cr*sp*sy-sr*cp*cy,-cr*sp*cy-sr*cp*sy,cr*cp*sy-sr*sp*cy,cr*cp*cy+sr*sp*sy)
def turn(a,b): return degrees(2*acos(min(1,abs(sum(p*q for p,q in zip(quat(*a),quat(*b)))))))
def load(c):
    d={}; s=''
    for l in open('/tmp/votvmp_state_%s.txt'%c):
        if l.startswith('OBJ'):
            _,i,cl,rest=l.split(' ',3); key,rest=rest.split(' ',1); d[i]=(cl,key,rest.strip())
        elif l.startswith('SUM'): s=l.strip()
    return d,s
copies=sys.argv[1:]; ref,s=load(copies[0]); print(copies[0],s); (len(ref) or sys.exit('NO ANSWER from '+copies[0])); bad=0; mp=ma=0; mi=''
for c in copies[1:]:
    d,s=load(c); print(c,s)
    if not d: sys.exit('NO ANSWER from '+c)
    for i in sorted(set(ref)|set(d),key=int):
        a,b=ref.get(i),d.get(i)
        if not a or not b: bad+=1; print('  object',i,'only on',copies[0] if a else c,a or b); continue
        if a[:2]!=b[:2]: bad+=1; print('  object',i,'is a different thing',a,b); continue
        try:
            x=[float(v) for v in re.findall(r'-?\d+\.\d+',a[2])]; y=[float(v) for v in re.findall(r'-?\d+\.\d+',b[2])]
            pos=max(abs(p-q) for p,q in zip(x[:3],y[:3])); ang=turn(x[3:],y[3:])
        except ValueError: pos=9e9; ang=0
        if len(x)==6 and len(y)==6:
            if pos>mp: mp,mi=pos,i
            ma=max(ma,ang)
        if len(x)!=6 or len(y)!=6 or pos>0.02 or ang>0.1 or a[2].split('sim=')[1:]!=b[2].split('sim=')[1:]: bad+=1; print('  object',i,a,'|',b[2])
print('largest difference: %.3f cm (object %s), %.3f degrees'%(mp,mi,ma))
print('IDENTICAL' if not bad else '%d DIFFERENCES'%bad)
P
