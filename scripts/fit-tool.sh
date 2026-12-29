#!/usr/bin/env bash
# Builds tests/native/fit_tool.cpp and makes src/native/votvmp/fit_reference.hpp anew from the game's own character.
# usage: scripts/fit-tool.sh           then: build/fit_tool check <poses> <pak> <asset> ...
set -euo pipefail
cd "$(dirname "$0")/.."; mkdir -p build
g++ -std=c++20 -O2 -DNO_REF tests/native/fit_tool.cpp -o build/fit_tool
build/fit_tool reference Game_Files/a09n/WindowsNoEditor/VotV/Content/Paks/VotV-WindowsNoEditor.pak kerfurAnthro/sk/kerfurOmega_KelSkin > build/ref.hpp
cmp -s build/ref.hpp src/native/votvmp/fit_reference.hpp || cp build/ref.hpp src/native/votvmp/fit_reference.hpp
g++ -std=c++20 -O2 tests/native/fit_tool.cpp -o build/fit_tool
