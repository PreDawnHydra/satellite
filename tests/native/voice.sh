#!/usr/bin/env bash
# Voice chat without the game. VERBOSE=1 for all numbers. The second program also runs under the thread and address checkers.
cd "$(git rev-parse --show-toplevel)"; mkdir -p build/voice; scripts/opus-linux.sh || exit 1
I=(-Ithird_party/opus/include); L=(build/opus-linux/libopus.a -lm -lpthread)
one() { # name, source, flags: builds and runs it; what it says goes to a file, so that several can run at once
  local n="$1" s="$2"; shift 2
  { g++ -std=c++20 -Wall -Wextra "$@" "${I[@]}" "tests/native/$s.cpp" "${L[@]}" -o "build/voice/$n" && timeout 120 setarch -R "build/voice/$n" ${VERBOSE:+v}; } >"build/voice/$n.txt" 2>&1; }
names=(sound engine threads memory); pids=()
one sound voice_test -O2 & pids+=($!)
one engine voice_engine_test -O2 & pids+=($!)
QUICK=1 one threads voice_engine_test -O1 -g -fsanitize=thread & pids+=($!)
QUICK=1 one memory voice_engine_test -O1 -g -fsanitize=address,undefined -fno-sanitize-recover=undefined & pids+=($!)
bad=0
for i in 0 1 2 3; do wait "${pids[$i]}" || { bad=1; echo "FAILED: ${names[$i]}"; grep -m5 -A12 -E "WARNING|ERROR|error:|FAILED" "build/voice/${names[$i]}.txt"; }; [ -z "$VERBOSE" ] || cat "build/voice/${names[$i]}.txt"; done
[ $bad = 0 ] && echo "all fine: $(cat build/voice/{sound,engine}.txt | grep -h 'checks,' | tr '\n' ' ')" || { echo FAILED; exit 1; }
