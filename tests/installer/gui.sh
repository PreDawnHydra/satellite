#!/usr/bin/env bash
# Clicks through the windows of both installers on hidden displays and looks at what is in the game's folder afterwards.
# usage: tests/installer/gui.sh [linux|windows]       (after scripts/package.sh)   Both at once without a word. Pictures: build/gui-*.png
cd "$(git rev-parse --show-toplevel)"
if [ -z "${1:-}" ]; then
  bash scripts/package.sh 0.99.0 build/package-newer >/dev/null 2>&1 || { echo "no newer version to test with"; exit 1; }
  export NEWER=ready; "$0" linux & a=$!; "$0" windows & b=$!; r=0; wait $a || r=1; wait $b || r=1; rm -rf build/package-newer; exit $r
fi
WHO=$1; [ $WHO = linux ] && DISP=:131 PORT=8131 || DISP=:132 PORT=8132
[ "${NEWER:-}" ] || bash scripts/package.sh 0.99.0 build/package-newer >/dev/null 2>&1
T="$(mktemp -d)"; H="$T/home"; PKG=build/package; V="$(cat $PKG/payload/version.txt)"; fails=0; n=0
Xvfb $DISP -screen 0 1280x800x24 >/dev/null 2>&1 & X=$!; sleep 1
. scripts/wall.sh
# the real games and profiles of this PC are out of reach
WALL+=(--tmpfs /mnt); for d in "$PWD/Game_Files" "$HOME/.config/r2modmanPlus-local"; do [ -d "$d" ] && WALL+=(--ro-bind "$d" "$d"); done
export WINEDEBUG=-all WINEPREFIX="$PWD/tools/wineprefix" NO_AT_BRIDGE=1 PULSE_SERVER=unix:/nonexistent
trap 'pkill -f "$T/web"; kill $X 2>/dev/null; rm -rf "$T"' EXIT      # the server runs behind the wall: found by its folder
ok() { n=$((n+1)); if eval "$2"; then :; else fails=$((fails+1)); echo "FAIL [$WHO window] $1"; shot "FAIL-$n"; fi; }
until_() { for _ in $(seq ${2:-40}); do eval "$1" && return 0; sleep 0.25; done; return 1; }
x() { DISPLAY=$DISP xdotool "$@" >/dev/null 2>&1; }
shot() { DISPLAY=$DISP python3 -c 'import os,sys; from PIL import ImageGrab; ImageGrab.grab(xdisplay=os.environ["DISPLAY"]).crop((320,200,960,600)).save(sys.argv[1])' "build/gui-$WHO-$1.png"; }
shows() { DISPLAY=$DISP xdotool search --name "Voices of the Void Multiplayer Setup" >/dev/null 2>&1; }
first() { sleep 0.4; x mousemove 863 561 click 1; }; second() { sleep 0.4; x mousemove 727 561 click 1; }; remove() { sleep 0.4; x mousemove 517 561 click 1; }
open_() {   # open_ <folder> <updates> [more]
  local g="$1" u="$2"; shift 2
  if [ $WHO = windows ]; then "${WALL[@]}" wine $PKG/VotVMP-Setup.exe /game "Z:${g//\//\\}" /updates "$u" "$@" >/dev/null 2>&1 &
  else HOME="$H" "${WALL[@]}" "$PWD/$PKG/VotVMP-$V-linux/VotVMP-Setup" --game "$g" --updates "$u" "$@" >/dev/null 2>&1 & fi
  until_ shows 80; sleep 1.5
}
gone() { until_ '! shows'; }
has() { grep -q "^S.MOD_VERSION = \"$1\"" "$2/VotV/Binaries/Win64/Mods/VotVMP/Scripts/session.lua" 2>/dev/null; }
game() { local d="$T/$1 ü/WindowsNoEditor"; mkdir -p "$d/VotV/Binaries/Win64" "$d/VotV/Content/Paks"; echo x > "$d/VotV.exe"; echo x > "$d/VotV/Binaries/Win64/VotV-Win64-Shipping.exe"
  (head -c 41 /dev/zero; [ "${2:-}" ] && head -c 20 /dev/zero || sed -n 's/^GAME_PAK = "\([0-9a-f]*\)".*/\1/p' src/installer/installer.py | xxd -r -p; head -c 160 /dev/zero) > "$d/VotV/Content/Paks/VotV-WindowsNoEditor.pak"; echo "$d"; }
mkdir -p "$H" "$T/web/latest/download" "$T/web/download/v0.99.0"
cp build/package-newer/dist/update.txt "$T/web/latest/download/"; cp build/package-newer/dist/VotVMP-* "$T/web/download/v0.99.0/"
"${WALL[@]}" python3 -m http.server $PORT --bind 127.0.0.1 -d "$T/web" >/dev/null 2>&1 &

G="$(game plain)"; B="$G/VotV/Binaries/Win64"
open_ "$G" none; shot 1-start; first; ok "Install installs" "until_ 'has $V \"\$G\" && [ -f \"\$B/dwmapi.dll\" ]' 80"      # the loader comes last; sleep 1; shot 2-installed
second; sleep 0.6; shot 3-again; remove; sleep 0.6; shot 4-remove; second; sleep 0.5; ok "Cancel keeps the mod" "has $V \"\$G\""
echo "player_id=abc" > "$B/Mods/VotVMP/config.txt"
remove; first; ok "Remove removes, settings stay" "until_ '[ ! -e \"\$B/dwmapi.dll\" ]' && [ -f '$B/Mods/VotVMP/config.txt' ]"; sleep 0.7; first; ok "Close closes" gone

open_ "$G" "http://127.0.0.1:1"; shot 5-offline; x key Return; ok "Without a connection it installs its own version, by Enter" "until_ 'has $V \"\$G\"' 60"; sleep 1; x key Escape; sleep 0.5; x key Escape; ok "Escape closes" gone

open_ "$G" "http://127.0.0.1:$PORT"; shot 6-newer; first; ok "A newer version is downloaded and installed" "until_ 'has 0.99.0 \"\$G\"' 120"; sleep 1; shot 7-updated
ok "The update keeps the settings" "grep -q abc '$B/Mods/VotVMP/config.txt'"; first; ok "The new installer closes" gone

G="$(game damaged)"; for f in "$T"/web/download/v0.99.0/VotVMP-*; do printf X | dd of="$f" bs=1 seek=5000 conv=notrunc 2>/dev/null; done
open_ "$G" "http://127.0.0.1:$PORT"; first; sleep 5; shot 8-damaged; ok "A damaged download changes nothing" "shows && [ -z \"\$(ls -A '$G/VotV/Binaries/Win64' | grep -v Shipping)\" ]"
first; ok "and the installer's own version can be taken" "until_ 'has $V \"\$G\"'"; sleep 1; first; gone

G="$(game other wrong)"; open_ "$G" none; shot 9-other-game; first; sleep 1.5; shot 10-other-game
ok "Another version of the game: asks first" "shows && [ -z \"\$(ls -A '$G/VotV/Binaries/Win64' | grep -v Shipping)\" ]"
first; ok "and installs when told to" "until_ 'has $V \"\$G\"'"; sleep 1; first; ok "closes at the end" gone
[ $WHO = windows ] && rm -rf tools/wineprefix/drive_c/users/*/AppData/Local/Temp/VotVMP tools/wineprefix/drive_c/users/*/Temp/VotVMP
echo "$WHO window: $n checks, $fails failed"; [ $fails = 0 ]
