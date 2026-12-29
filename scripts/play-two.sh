#!/usr/bin/env bash
# Two copies in windows on the user's own screen, with sound, for the user to play. Only when the user asks for it.
#   scripts/play-two.sh          host left, second player right, both by the base, in a test world of its own (slot votvmp_play; FRESH=1: from the start)
#   scripts/play-two.sh stop     stop both and put the copies back as tests need them
#   ON=:121                      on a hidden display instead, silent: to try all this. tests/live/desk.sh makes a desktop there
# The copies cannot hold the pointer (Wine's GrabPointer=N; the mod's cursor=soft puts it back to the middle instead), and cursor-guard.py stops both if
# something does or on Ctrl+Alt+Q. On 2026-12-27 they went up without: each took the pointer when it came to the front, and the user was locked out.
cd "$(git -C "$(dirname "$0")" rev-parse --show-toplevel)" && source tests/live/lib.sh
PLAY_PORT=7795
reg_() { WINEPREFIX="$(prefix $1)" WINEDEBUG=-all DISPLAY= timeout 30 wine reg "${@:2}" /f >/dev/null 2>&1; }
settings() { local c; for c in main p2; do ( reg_ $c add 'HKCU\Software\Wine\Drivers' /v Audio /t REG_SZ /d "$1"
  if [ "$2" = N ]; then reg_ $c add 'HKCU\Software\Wine\X11 Driver' /v GrabPointer /t REG_SZ /d N; else reg_ $c delete 'HKCU\Software\Wine\X11 Driver' /v GrabPointer; fi
  WINEPREFIX="$(prefix $c)" timeout 20 "$WINESERVER" -w ) & done; wait; }
set_in() { local f; f="$(bin $1)/Mods/VotVMP/config.txt"; if grep -q "^$2=" "$f"; then sed -i "s|^$2=.*|$2=$3|" "$f"; else echo "$2=$3" >> "$f"; fi; }
if [ "$1" = stop ]; then
  for c in main p2; do for p in $(pgrep -f "VotV-Win64-Shipping.exe -windowed"); do [ "$(readlink /proc/$p/cwd)" = "$(bin $c)" ] && kill -9 $p; done; done 2>/dev/null       # at once: somebody may be locked out
  down main p2; settings "" Y
  for c in main p2; do [ -f "build/play.$c.txt" ] && mv "build/play.$c.txt" "$(bin $c)/Mods/VotVMP/config.txt"; rm -f "$(bin $c)/Mods/VotVMP/dev.txt"; done
  exit 0
fi
for p in $(pgrep -f "VotV-Win64-Shipping.exe"); do echo "NOT STARTED: a copy already runs ($(readlink /proc/$p/cwd))" >&2; exit 1; done
SCREEN="${ON:-$DISPLAY}"
[ "${FRESH:-0}" = 1 ] && rm -f "$(saved main)/SaveGames/votvmp_play.sav"
for c in main p2; do [ -f "build/play.$c.txt" ] || cp "$(bin $c)/Mods/VotVMP/config.txt" "build/play.$c.txt"; set_in $c voice_mode push; done      # two open microphones: one hears oneself twice
set_in main name Host; set_in p2 name Player2; set_in p2 voice_own off
if [ -n "$ON" ]; then settings "" N; else settings pulse N; fi
for c in main p2; do grep -q '"GrabPointer"="N"' "$(prefix $c)/user.reg" || { echo "NOT STARTED: $c could still hold the pointer" >&2; exit 1; }; done
mkdir -p build; setsid nohup python3 scripts/cursor-guard.py "$SCREEN" "$PWD/scripts/play-two.sh" stop > build/guard.txt 2>&1 < /dev/null &
log() { local c=$1 what=$2; for _ in $(seq "$3"); do grep -aq "$what" "$(bin $c)/UE4SS.log" 2>/dev/null && return 0; sleep 1; done; echo "$c: no '$what' in the log" >&2; return 1; }
by() { echo "local p=VotVMP.game.local_player() p:K2_SetActorLocation({X=$2,Y=$3,Z=6340},false,{},true) VotVMP.game.controller():SetControlRotation({Pitch=0,Yaw=$4,Roll=0}) P('there')" | lua $1 1.5; }
go() { local c=$1 x=$2; shift 2; scripts/deploy.sh $c >/dev/null; rm -f "$(bin $c)/UE4SS.log"; printf '%s\n' port=$PLAY_PORT "$@" > "$(bin $c)/Mods/VotVMP/dev.txt"
  (setsid env VOTVMP_PREFIX="$(prefix $c)" VOTVMP_DISPLAY="$SCREEN" SHOW=$([ -n "$ON" ] && echo 0 || echo 1) SOUND=1 nohup scripts/run-instance.sh $c -vulkan -ResX=1240 -ResY=698 -WinX=$x -WinY=90 >/dev/null 2>"build/start-$c.txt" < /dev/null &); }
room || exit 1
go main 20 autoload=untitled_1 slot=votvmp_play auto=host; go p2 1290 autoload=menu
log main "hosting on port" 120 && log p2 "in main menu" 60 || exit 1
sleep 4; echo "VotVMP.menu.join_server({name='Host', address='127.0.0.1', port=$PLAY_PORT}) P('join')" | lua p2 1.5
log p2 "object states: .* brought" 90 || exit 1
sleep 4; by main 400 2779 90; by p2 400 3000 -90
# Only now, and after each window was really in front once: a copy that came up behind something else may think it is in front, and would pull the pointer to itself.
for w in $(DISPLAY="$SCREEN" wmctrl -lG | awk '/ Voices of the Void *$/{print $3, $1}' | sort -rn | cut -d' ' -f2); do DISPLAY="$SCREEN" wmctrl -ia $w; sleep 1; done
for c in main p2; do echo "VotVMP.dev.opts.cursor='soft' P('soft')" | lua $c 1; done
echo "both are in"
