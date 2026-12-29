#!/usr/bin/env bash
# Runs the offline Lua tests (pure data code, no game needed) with a plain Lua 5.4 interpreter.
# The interpreter is built once from the Lua sources that ship with the UE4SS source tree in tools/.
# usage: scripts/test-lua.sh            (set VOTVMP_REAL_SAVES="a.sav;b.sav" to include real saves, read-only)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LUA="$ROOT/tools/lua/lua"
if [ ! -x "$LUA" ]; then
  R="$ROOT/tools/ue4ss-src/deps/first/LuaRaw"; mkdir -p "$ROOT/tools/lua"
  printf 'void LuaLock(void*L){(void)L;}\nvoid LuaUnlock(void*L){(void)L;}\nvoid LuaLockInitial(void*L){(void)L;}\nvoid LuaLockFinal(void*L){(void)L;}\n' > "$ROOT/tools/lua/stub.c"
  src=(); for f in "$R"/src/*.c; do case "$f" in */luac.c|*/luauser.c) ;; *) src+=("$f") ;; esac; done
  # a fixed hash seed makes a failing random test fail again with the same SEED
  gcc -O2 -w -DLUA_USE_POSIX '-Dluai_makeseed(L)=1' -I"$R/include" -o "$LUA" "${src[@]}" "$ROOT/tools/lua/stub.c" -lm
fi
# the same for the compiler, whose listing shows every global name the mod uses (test_globals.lua)
LUAC="$ROOT/tools/lua/luac"
if [ ! -x "$LUAC" ]; then
  R="$ROOT/tools/ue4ss-src/deps/first/LuaRaw"
  src=(); for f in "$R"/src/*.c; do case "$f" in */lua.c|*/luauser.c) ;; *) src+=("$f") ;; esac; done
  gcc -O2 -w -DLUA_USE_POSIX -I"$R/include" -o "$LUAC" "${src[@]}" "$ROOT/tools/lua/stub.c" -lm
fi
# four at a time; each one's output in one piece
export LUA ROOT
printf '%s\0' "$ROOT"/tests/lua/test_*.lua | xargs -0 -n1 -P4 bash -c 'out="$("$LUA" "$1" "$ROOT" 2>&1)"; code=$?; printf "== %s\n%s\n" "$(basename "$1")" "$out"; exit $((code != 0))' _
