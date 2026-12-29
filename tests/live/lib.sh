# Helpers for live tests with hidden or visible copies. Source this from the repo root.
#   up <copy> [dev.txt lines...]     start a copy (main, p2, p3); hidden unless SHOW=1
#   down [copy...]                   stop copies (all by default); also the hard-quit test
#   lua <copy> <seconds> <<< 'code'  run Lua in a running copy and print its output
#   modlog <copy> [n]                last mod log lines
cd "$(git rev-parse --show-toplevel)"
prefix() { case "$1" in main) echo "$PWD/tools/wineprefix";; *) echo "$PWD/tools/wineprefix${1#p}";; esac; }
tree() { case "$1" in main) echo "$PWD/tools/gamerun";; *) echo "$PWD/tools/gamerun/$1";; esac; }
bin() { echo "$(tree "$1")/WindowsNoEditor/VotV/Binaries/Win64"; }
saved() { echo "$(prefix "$1")/drive_c/users/$USER/AppData/Local/VotV/Saved"; }
# A copy in the big world takes 3.5 GB. Too many of them once made the system end one of the user's own programs.
room() { local free=$(awk '/MemAvailable/ {print int($2/1048576)}' /proc/meminfo); [ "$free" -ge 7 ] && return 0; echo "NOT STARTED: only $free GB of memory left" >&2; return 1; }
up() {
  room || return 1
  local c="$1"; shift
  scripts/deploy.sh "$c" >/dev/null
  if [ $# -gt 0 ]; then printf '%s\n' "$@" > "$(bin "$c")/Mods/VotVMP/dev.txt"; fi
  local args=(-nullrhi) env=(VOTVMP_PREFIX="$(prefix "$c")")
  if [ "${SHOW:-0}" = 1 ]; then
    # two windows side by side on the main monitor, muted, on the real graphics card
    local x=20; [ "$c" = p2 ] && x=1290; [ "$c" = p3 ] && x=660
    local y=60; [ "$c" = p3 ] && y=800
    args=(-vulkan -ResX=1240 -ResY=698 -WinX=$x -WinY=$y); env+=(VOTVMP_DISPLAY="$DISPLAY" SHOW=1)
  fi
  (env "${env[@]}" nohup scripts/run-instance.sh "$c" "${args[@]}" >/dev/null 2>"build/start-$c.txt" &)
  sleep 1; grep "NOT STARTED" "build/start-$c.txt" >&2 && return 1; return 0
}
WINESERVER="$(command -v wineserver || ls /usr/lib/x86_64-linux-gnu/wine/wineserver /usr/lib/wine/wineserver /usr/lib/*/wine/wineserver 2>/dev/null | head -1)"      # some packages of Wine do not have it on the path
down() { local l=("$@"); [ $# -eq 0 ] && l=(main p2 p3); for c in "${l[@]}"; do WINEPREFIX="$(prefix "$c")" "$WINESERVER" -k 2>/dev/null; done; sleep 2
  local p; for c in "${l[@]}"; do for p in $(pgrep -f "VotV-Win64-Shipping.exe -windowed"); do [ "$(readlink "/proc/$p/cwd")" = "$(bin "$c")" ] && { echo "STILL RUNNING: $c, process $p" >&2; kill -9 "$p"; }; done; done; return 0; }
lua() { scripts/repl.sh "$1" "$2"; }
modlog() { grep -a "VotVMP" "$(bin "$1")/UE4SS.log" | tail -"${2:-8}" | cut -c30-260; }
