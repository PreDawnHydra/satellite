#!/usr/bin/env bash
# crouch.sh: somebody crouched (150 cm a second, as fast as the game lets them) plays with the keys, on every pack in tools/skins_test (crouch_test.cpp)
cd "$(git rev-parse --show-toplevel)"; mkdir -p build; FAST=150 tools/lua/lua tests/native/walk_ways.lua "$PWD" > build/creep_ways.txt
g++ -std=c++20 -O2 tests/native/crouch_test.cpp -o build/crouch_test || exit 1
a=(Game_Files/a09n/WindowsNoEditor/VotV/Content/Paks/VotV-WindowsNoEditor.pak kerfurAnthro/sk/kerfurOmega_KelSkin)
for n in new_jersey_bunny halo2a_master_chief halo_ce_master_chief halo_ce_spartan_red; do a+=(tools/skins_test/$n.pak VOTVCoop/$n); done; for n in luther_v1sc rvi_scientist_v1sc; do a+=(tools/skins_test/scientists.pak VOTVCoop/$n); done
build/crouch_test tests/fixtures/walk_poses.bin build/creep_ways.txt "${a[@]}"
