#!/usr/bin/env bash
# Cross-builds the VotVMP C++ mod (Mods/VotVMP/dlls/main.dll) on Linux with clang-cl + xwin.
# Toolchain lives in tools/ (git-ignored): tools/llvm, tools/xwin/sdk, tools/ue4ss-src, tools/ue4ss-deps.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LLVM="${LLVM_BIN:-$ROOT/tools/llvm/root/usr/lib/llvm-20/bin}"
X="$ROOT/tools/xwin/sdk"; U="$ROOT/tools/ue4ss-src"; D="$ROOT/tools/ue4ss-deps"
OUT="$ROOT/build/native"; mkdir -p "$OUT/obj"
UE4SS_DLL="${UE4SS_DLL:-$ROOT/tools/gamerun/WindowsNoEditor/VotV/Binaries/Win64/UE4SS.dll}"

# Import library generated from the exact UE4SS.dll we ship against.
if [ ! -f "$OUT/UE4SS.lib" ] || [ "$UE4SS_DLL" -nt "$OUT/UE4SS.lib" ]; then
  { echo "LIBRARY UE4SS.dll"; echo "EXPORTS"
    "$LLVM/llvm-readobj" --coff-exports "$UE4SS_DLL" | awk '/^ *Name: /{print "  " $2}'; } > "$OUT/UE4SS.def"
  "$LLVM/llvm-dlltool" -m i386:x86-64 -d "$OUT/UE4SS.def" -l "$OUT/UE4SS.lib"
fi

INC=(-I"$ROOT/src/native" -I"$ROOT/src/native/stubs" -I"$ROOT/third_party/enet/include" -I"$ROOT/third_party/opus/include"
     -I"$U/UE4SS/include" -I"$U/UE4SS/generated_include" -I"$U/deps/first/Unreal/generated_include" -I"$U/deps/first/Unreal/include/Unreal" -I"$U/deps/first/Unreal/include/Unreal/Core"
     -I"$D/fmt/include" -I"$D/imgui" -I"$D/glaze/include" -I"$D/ImGuiColorTextEdit" -I"$D/IconFontCppHeaders")
for d in "$U"/deps/first/*/include; do INC+=(-I"$d"); done
# RC_UNREAL_BUILD_STATIC must stay undefined: without it the engine library's variables (such as the engine version)
# are imported properly. With it the linker accepts the build but the values read are garbage that depends on layout.
DEFS=(-DUNICODE -D_UNICODE -D_WIN32_WINNT=0x0A00 -DWINVER=0x0A00 -DNOMINMAX -DWIN32_LEAN_AND_MEAN
      -DUE_GAME -DUE_BUILD_SHIPPING -DPLATFORM_WINDOWS -DPLATFORM_MICROSOFT -DOVERRIDE_PLATFORM_HEADER_NAME=Windows
      -DUBT_COMPILED_PLATFORM=Win64 -DHAS_INPUT -DUE4SS_CONSOLE_COLORS_ENABLED -DFMT_HEADER_ONLY
      -DRC_ASM_HELPER_BUILD_STATIC -DRC_FILE_BUILD_STATIC -DRC_DYNAMIC_OUTPUT_BUILD_STATIC
      -DRC_SINGLE_PASS_SIG_SCANNER_BUILD_STATIC -DRC_SINGLE_PASS_SIG_SCANNER_STATIC
      -DRC_INPUT_BUILD_STATIC -DRC_LUA_MADE_SIMPLE_BUILD_STATIC -DRC_FUNCTION_TIMER_BUILD_STATIC
      -DRC_PARSER_BASE_BUILD_STATIC -DRC_INI_PARSER_BUILD_STATIC -DRC_JSON_BUILD_STATIC -DRC_JSON_PARSER_BUILD_STATIC
      -DRC_LUA_RAW_BUILD_STATIC -DRC_STRING_BUILD_STATIC -DRC_HELPERS_BUILD_STATIC -DRC_CONSTRUCTS_BUILD_STATIC
      -DDISABLE_PROFILER -DIS_TRACY=0 -DIS_SUPERLUMINAL=0 -D_DISABLE_CONSTEXPR_MUTEX_CONSTRUCTOR)
SYS=(/imsvc "$X/crt/include" /imsvc "$X/sdk/include/ucrt" /imsvc "$X/sdk/include/um" /imsvc "$X/sdk/include/shared")
CC=("$LLVM/clang" --driver-mode=cl --target=x86_64-pc-windows-msvc /nologo /MD /O2 /EHsc /GR /W3 -Wno-everything "/clang:-ffile-prefix-map=$ROOT=." "${SYS[@]}")

objs=(); pids=()
for f in "$ROOT"/src/native/votvmp/*.cpp; do
  o="$OUT/obj/$(basename "${f%.cpp}").obj"; objs+=("$o")
  if [ ! -f "$o" ] || [ -n "$(find "$ROOT/src/native" -newer "$o" -type f | head -1)" ]; then
    echo "CXX $(basename "$f")"; { "${CC[@]}" /clang:-std=c++23 "${DEFS[@]}" "${INC[@]}" /c "$f" /Fo"$o" || { rm -f "$o"; exit 1; }; } & pids+=($!)
    [ $((${#pids[@]} % 4)) = 0 ] && { for p in "${pids[@]}"; do wait "$p" || exit 1; done; pids=(); }
  fi
done
for p in "${pids[@]}"; do wait "$p" || exit 1; done
for f in "$ROOT"/third_party/enet/*.c; do
  [ "$(basename "$f")" = unix.c ] && continue
  o="$OUT/obj/enet_$(basename "${f%.c}").obj"; objs+=("$o")
  [ -f "$o" ] || { echo "CC  $(basename "$f")"; "${CC[@]}" -I"$ROOT/third_party/enet/include" /c "$f" /Fo"$o"; }
done
# Opus, the voice codec: plain C without the parts for particular processors, a few files at a time
O="$ROOT/third_party/opus"; OPUS=(-DOPUS_BUILD -DUSE_ALLOCA -DHAVE_LRINTF -DHAVE_LRINT '-DPACKAGE_VERSION="1.6.1"' -I"$O/include" -I"$O/celt" -I"$O/silk" -I"$O/silk/float" -I"$O/src" -I"$O")
running=0
while IFS= read -r f; do
  o="$OUT/obj/opus_$(echo "${f#"$O"/}" | tr / _)"; o="${o%.c}.obj"; objs+=("$o")
  [ -f "$o" ] && continue
  { "${CC[@]}" "${OPUS[@]}" /c "$f" /Fo"$o" || echo "FAILED $f" >&2; } &
  running=$((running + 1)); [ $((running % 4)) = 0 ] && wait
done < <(find "$O" -name '*.c' | sort)
wait; [ $running = 0 ] || echo "CC  opus ($running files)"
"$LLVM/lld-link" /nologo /DLL /OUT:"$OUT/main.dll" /IMPLIB:"$OUT/main.lib" "${objs[@]}" "$OUT/UE4SS.lib" \
  /LIBPATH:"$X/crt/lib/x86_64" /LIBPATH:"$X/sdk/lib/um/x86_64" /LIBPATH:"$X/sdk/lib/ucrt/x86_64" \
  ws2_32.lib winmm.lib kernel32.lib user32.lib ole32.lib uuid.lib avrt.lib /MANIFEST:NO /OPT:REF /MAP:"$OUT/main.map"
echo "built $OUT/main.dll"
