#!/usr/bin/env bash
# Builds third_party/opus for this machine, for the offline voice tests: build/opus-linux/libopus.a
set -euo pipefail
cd "$(dirname "$0")/.."; ulimit -v 4000000
T=third_party/opus; B=build/opus-linux; mkdir -p $B
[ -f $B/libopus.a ] && [ -z "$(find $T -newer $B/libopus.a -type f | head -1)" ] && exit 0
export FLAGS="-O2 -w -DOPUS_BUILD -DUSE_ALLOCA -DHAVE_LRINTF -DHAVE_LRINT -DPACKAGE_VERSION=\"1.6.1\" -I$T/include -I$T/celt -I$T/silk -I$T/silk/float -I$T/src -I$T"
rm -f $B/*.o $B/libopus.a
find $T -name '*.c' | xargs -P 4 -I{} sh -c 'gcc $FLAGS -c "$1" -o build/opus-linux/$(echo "$1" | tr / _).o' _ {}
ar rcs $B/libopus.a $B/*.o
