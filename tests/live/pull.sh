# pull.sh <taker> <nth>   one takes a thing out of the pile, both watch
source tests/live/lib.sh; o=main; [ $1 = main ] && o=p2; S="PX,PY,PZ=34914,-34441,6227"
{ echo "$S SIDE=-180 TAKE=nil"; cat tests/live/pull.lua; } | lua $o 9 >/dev/null & { echo "$S SIDE=180 TAKE=$2"; cat tests/live/pull.lua; } | lua $1 9 | grep -v "^OK"; wait
python3 - "$(bin $1)/Mods/VotVMP/pull.txt" "$(bin $o)/Mods/VotVMP/pull.txt" $1 $2 <<'P'
import sys
r=lambda f:{l.split()[0]:l.split()[1:] for l in open(f)}
a,b=r(sys.argv[1]),r(sys.argv[2]); both=[k for k in a if k in b]
m=lambda t:[float(x) for x in t[:5]]
bad=[(k,m(a[k])[0],m(b[k])[0],m(b[k])[1]) for k in both if m(b[k])[0]>m(a[k])[0]+3]
apart=[k for k in both if sum((x-y)**2 for x,y in zip(m(a[k])[2:],m(b[k])[2:]))**.5>1]
print(f"{sys.argv[3]} took #{sys.argv[4]}: {len(both)} things, moved for the taker {sum(m(a[k])[0]>1 for k in both)}, for the other {sum(m(b[k])[0]>1 for k in both)}; moved farther for the other: {len(bad)} {bad[:5]}; end apart: {len(apart)}")
P
