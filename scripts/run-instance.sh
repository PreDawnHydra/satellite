#!/usr/bin/env bash
# Launch one test copy of the game on a hidden virtual display (never the real monitor).
# usage: scripts/run-instance.sh <instance-name> [extra game args...]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NAME="${1:?instance name}"; shift || true
TREE="$ROOT/tools/gamerun/${NAME}"
[ "$NAME" = "main" ] && TREE="$ROOT/tools/gamerun"
WIN64="$TREE/WindowsNoEditor/VotV/Binaries/Win64"
DISP="${VOTVMP_DISPLAY:-:120}"
# Never while the user plays, and never on their screen unless asked to show it (SHOW=1). On 2026-12-26 a test copy
# started through Heroic's sandbox came up on the real desktop and took the mouse from the user's own game: Flatpak
# hands the game on to a desktop service, which knows only the real display. Do not start copies through Flatpak.
. "$ROOT/scripts/playing.sh"
if playing; then echo "NOT STARTED: the user's own game is running" >&2; exit 1; fi
REAL="$(tr '\0' '\n' < "/proc/$(pgrep -u "$UID" -x gnome-shell | head -1)/environ" 2>/dev/null | sed -n 's/^DISPLAY=//p')"
if [ "${SHOW:-0}" != 1 ] && { [ "$DISP" = "${REAL:-:1}" ] || [ "$DISP" = ":0" ] || [ "$DISP" = ":1" ]; }; then echo "NOT STARTED: $DISP is the real screen" >&2; exit 1; fi
if ! pgrep -f "Xvfb $DISP" >/dev/null; then
  Xvfb "$DISP" -screen 0 1280x720x24 +extension GLX >/dev/null 2>&1 &
  sleep 1
fi
cd "$WIN64"
export DISPLAY="$DISP" WINEPREFIX="${VOTVMP_PREFIX:-$ROOT/tools/wineprefix}"
export WINEDLLOVERRIDES="dwmapi=n,b${VOTVMP_DLLOVERRIDES:+;$VOTVMP_DLLOVERRIDES}" WINEDEBUG="${WINEDEBUG:--all}"
unset WAYLAND_DISPLAY
# Test copies are always silent: no engine sound, and no route to the desktop's sound server. The test prefixes
# also have Wine's audio driver turned off (HKCU\\Software\\Wine\\Drivers, Audio = "").
# The one exception: SHOW=1 SOUND=1, copies the user asked for to play themselves (scripts/play-two.sh).
QUIET=(-nosound)
if [ "${SHOW:-0}" = 1 ] && [ "${SOUND:-0}" = 1 ]; then QUIET=(); else export PULSE_SERVER="unix:/nonexistent/votvmp-muted" SDL_AUDIODRIVER=dummy ALSA_CONFIG_PATH=/dev/null; fi
# VOTVMP_WINE: wine binary to use (default: system wine). The Proton-GE build matches the user's real setup.
WINE="${VOTVMP_WINE:-wine}"
# A hidden copy sees no real screen, mouse, keyboard, controller or desktop service at all.
WALL=()
if [ "${SHOW:-0}" != 1 ]; then . "$ROOT/scripts/wall.sh"; fi
# The user starts their own game: this copy goes at once.
SERVER="$(dirname "$WINE")/wineserver"; [ -x "$SERVER" ] || SERVER="$(command -v wineserver || ls /usr/lib/x86_64-linux-gnu/wine/wineserver /usr/lib/wine/wineserver /usr/lib/*/wine/wineserver 2>/dev/null | head -1 || true)"
[ -n "$SERVER" ] || { echo "NOT STARTED: no wineserver found, so this copy could not be stopped again" >&2; exit 1; }
stop_copy() { "$SERVER" -k 2>/dev/null || true; sleep 1; local p; for p in $(pgrep -f "VotV-Win64-Shipping.exe -windowed"); do [ "$(readlink "/proc/$p/cwd")" = "$WIN64" ] && kill -9 "$p" 2>/dev/null; done; return 0; }
# On 2026-12-27 the computer ran out of memory twice while two copies were starting, and the system closed the Claude app.
# So a hidden copy goes by itself before memory gets short, may never take more than 6 GB, and is the first the system ends.
low_memory() { [ "${SHOW:-0}" != 1 ] && [ "$(awk '/^MemAvailable/{print int($2/1024)}' /proc/meminfo)" -lt 3000 ] && echo "STOPPED: memory ran low" >&2; }
ME=$$; (set +e; while sleep 1 && kill -0 $ME 2>/dev/null; do { playing || low_memory; } && { stop_copy; break; }; done) >/dev/null &
SIZE=(-ResX=960 -ResY=540); case " $* " in *" -ResX="*) SIZE=();; esac       # the first one counts
CAP=(choom -n 1000 --)
[ "${SHOW:-0}" = 1 ] || CAP=(systemd-run --user --scope -q -p MemoryMax=6G -p MemorySwapMax=0 choom -n 1000 --)
exec "${CAP[@]}" "${WALL[@]}" "$WINE" VotV-Win64-Shipping.exe -windowed "${SIZE[@]}" "${QUIET[@]}" "$@"
