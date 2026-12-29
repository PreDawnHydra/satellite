# lt_run.sh <copy that presses> [secs]
source tests/live/lib.sh; S=${2:-17}
for c in main p2; do { cat tests/live/lift.lua tests/live/lift_watch.lua; [ $c = $1 ] && echo "press()"; echo "sample($S)"; } | lua $c $((S+2)) > build/lt.$c.txt & done; wait
for c in main p2; do echo "== $c"; cat build/lt.$c.txt; done
