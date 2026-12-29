#!/usr/bin/env bash
# Every pack in tools/skins_test on recorded poses: arms stay out of the body, feet on the ground, nothing jumps. Damaged packs are refused.
cd "$(git rev-parse --show-toplevel)"; scripts/fit-tool.sh; B=(Game_Files/a09n/WindowsNoEditor/VotV/Content/Paks/VotV-WindowsNoEditor.pak kerfurAnthro/sk/kerfurOmega_KelSkin); a=(); bad=0
for n in halo_ce_master_chief halo_ce_spartan_red halo2a_master_chief new_jersey_bunny; do a+=(tools/skins_test/$n.pak VOTVCoop/$n); done; for n in luther_v1sc walter_v1sc sci_v1sc rvi_scientist_v1sc; do a+=(tools/skins_test/scientists.pak VOTVCoop/$n); done
g++ -std=c++20 -O2 tests/native/gait_test.cpp -o build/gait_test; build/gait_test || bad=1
tests/native/net.sh & net=$!
g++ -std=c++20 -O1 -g -fsanitize=address,undefined -fno-sanitize-recover=undefined tests/native/lz_test.cpp -o build/lz_test && build/lz_test || bad=1
tests/native/walk.sh || bad=1
tests/native/crouch.sh || bad=1
build/fit_tool check tests/fixtures/poses.bin "${B[@]}" "${a[@]}" || bad=1
T=$(mktemp -d); g++ -std=c++20 -g -O1 -fsanitize=address,undefined -fno-sanitize-recover=undefined tests/native/fit_tool.cpp -o $T/tool
python3 - tools/skins_test/halo_ce_master_chief.pak $T <<'P'
import random, sys
d = open(sys.argv[1], 'rb').read(); random.seed(5)
for i in range(150):
    b = bytearray(d)
    if i % 3 == 0: b = b[:random.randrange(len(b))] + b[-221:]
    else:
        at = random.randrange(len(b)) if i % 3 == 1 else len(b) - random.randrange(1, 2500)
        for k in range(random.randrange(1, 12)): b[min(at + k, len(b) - 1)] = random.randrange(256)
    open('%s/%d.pak' % (sys.argv[2], i), 'wb').write(b)
P
no=0; ok=0; for f in $T/*.pak; do $T/tool try $f VOTVCoop/halo_ce_master_chief >$T/out 2>&1; case $? in 0) ok=$((ok+1));; 3) no=$((no+1));; *) echo "CRASH $f"; tail -5 $T/out; bad=1;; esac; done; echo "150 damaged packs: $no refused, $ok still readable"
wait $net || bad=1
rm -rf "$T"; [ $bad = 0 ] && echo "all fine" || { echo FAILED; exit 1; }
