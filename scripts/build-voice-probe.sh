#!/usr/bin/env bash
# build/voice/voice_probe.exe: the sound device part of voice chat alone (tests/native/voice_probe.cpp). Needs build-native.sh first (Opus).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT"; B=build/voice; mkdir -p $B
LLVM="${LLVM_BIN:-$ROOT/tools/llvm/root/usr/lib/llvm-20/bin}"; X="$ROOT/tools/xwin/sdk"
for f in tests/native/voice_probe.cpp src/native/votvmp/voice_device.cpp; do
  "$LLVM/clang" --driver-mode=cl --target=x86_64-pc-windows-msvc /nologo /MT /O2 /EHsc /W3 -Wno-everything /clang:-std=c++20 -DNOMINMAX -DWIN32_LEAN_AND_MEAN -D_WIN32_WINNT=0x0A00 -Ithird_party/opus/include \
    /imsvc "$X/crt/include" /imsvc "$X/sdk/include/ucrt" /imsvc "$X/sdk/include/um" /imsvc "$X/sdk/include/shared" /c "$f" /Fo"$B/$(basename "${f%.cpp}").obj"
done
"$LLVM/lld-link" /nologo /OUT:$B/voice_probe.exe $B/voice_probe.obj $B/voice_device.obj build/native/obj/opus_*.obj /MANIFEST:NO /DEFAULTLIB:libcmt \
  /LIBPATH:"$X/crt/lib/x86_64" /LIBPATH:"$X/sdk/lib/um/x86_64" /LIBPATH:"$X/sdk/lib/ucrt/x86_64" ole32.lib uuid.lib avrt.lib user32.lib kernel32.lib
