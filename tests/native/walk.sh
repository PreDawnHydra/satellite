#!/usr/bin/env bash
# walk.sh        measures walking on every pack in tools/skins_test (walk_sim.cpp). VERBOSE=1 shows every way, TRACE="way name" each picture on the game's character
cd "$(git rev-parse --show-toplevel)"; mkdir -p build; tools/lua/lua tests/native/walk_ways.lua "$PWD" > build/ways.txt
g++ -std=c++20 -O2 tests/native/walk_sim.cpp -o build/walk_sim || exit 1
a=(Game_Files/a09n/WindowsNoEditor/VotV/Content/Paks/VotV-WindowsNoEditor.pak kerfurAnthro/sk/kerfurOmega_KelSkin)
for n in new_jersey_bunny halo2a_master_chief halo_ce_spartan_red; do a+=(tools/skins_test/$n.pak VOTVCoop/$n); done; for n in luther_v1sc rvi_scientist_v1sc; do a+=(tools/skins_test/scientists.pak VOTVCoop/$n); done
for f in 0.6 1.4; do a+=("${a[@]:0:1}" "${a[@]:1:1}@$f"); done      # tiny and huge feet
bad=0; build/walk_sim tests/fixtures/walk_poses.bin build/ways.txt "${a[@]}" || bad=1
# Somebody hammering on the keys at random (SEED=n: other sequences, MASH=n: how many). Every model on its own, all at the same time.
tools/lua/lua tests/native/walk_ways.lua "$PWD" "${MASH:-30}" ${SEED:-} > build/mash.txt; T=$(mktemp -d); p=()
for ((i = 0; i < ${#a[@]}; i += 2)); do build/walk_sim tests/fixtures/walk_poses.bin build/mash.txt "${a[@]:0:2}" $( ((i)) && echo "${a[@]:i:2}") > "$T/$i" & p+=($!); done
for q in "${p[@]}"; do wait "$q" || bad=1; done; n=0
for ((i = 0; i < ${#a[@]}; i += 2)); do if ((i)); then sed '1,/legs inside/d' "$T/$i"; else cat "$T/0"; fi > "$T/one"; n=$((n + $(grep -c "legs inside" "$T/one"))); if [ -n "$VERBOSE" ] || grep -q FAIL "$T/one"; then cat "$T/one"; fi; done
rm -rf "$T"; [ $n = $((${#a[@]} / 2)) ] || { echo "   FAIL hammering: only $n models measured"; bad=1; }; [ $bad = 0 ] && echo "hammering on the keys, $n models: no leg sticks out or leaps"
exit $bad
