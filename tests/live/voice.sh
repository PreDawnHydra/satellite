# Helpers for voice chat in running copies. Source after lib.sh. Each copy's microphone and speakers are files: no sound device is touched.
# The other checkout's test copies share the network of ours and use port 7777.
export VOTVMP_DISPLAY=:98; VOICE="$PWD/build/voice"; PORT=7790
#   vup <copy> <said.raw or ""> [dev.txt lines...]
vup() { local c=$1 mic=$2; shift 2; rm -f "$(bin $c)/UE4SS.log"; up $c port=$PORT "voice_mic=${mic:+Z:$mic}" "voice_out=Z:$VOICE/heard_$c.raw" "$@"; }
until_log() { local c=$1 what=$2; for _ in $(seq "${3:-60}"); do grep -aq "$what" "$(bin $c)/UE4SS.log" 2>/dev/null && return 0; sleep 2; done; echo "$c: no '$what' in the log" >&2; return 1; }
#   put <copy> <x> <y> <z> [yaw]     stand there and look that way
#   hears <copy> <player>            how that player is heard there, and what the speakers got in the last 3.4 s (one round of made-up speech)
put() { echo "local p=VotVMP.game.local_player(); p:K2_SetActorLocation({X=$2,Y=$3,Z=$4},false,{},true); VotVMP.game.controller():SetControlRotation({Pitch=0,Yaw=${5:-0},Roll=0})" | lua $1 0 >/dev/null; }
hears() { lua $1 0.6 < tests/live/voice_story.lua | grep "^$2 "; python3 tests/live/levels.py "$VOICE/heard_$1.raw" 3.4; }
#   vwindow <copy> <said.raw or ""> [dev.txt lines...]     a copy with a window on the hidden display, for clicks and keys
#   shotv <out.png>    picture of it.   key <xdotool words>  mouse and keys on the hidden display (window at 160,90)
vwindow() { local c=$1 mic=$2; shift 2; room || return 1; scripts/deploy.sh $c >/dev/null; rm -f "$(bin $c)/UE4SS.log"
  printf '%s\n' port=$PORT "voice_mic=${mic:+Z:$mic}" "voice_out=Z:$VOICE/heard_$c.raw" "$@" > "$(bin $c)/Mods/VotVMP/dev.txt"
  (VOTVMP_PREFIX="$(prefix $c)" nohup scripts/run-instance.sh $c -vulkan >/dev/null 2>"build/start-$c.txt" &); }
shotv() { ffmpeg -y -loglevel error -f x11grab -video_size 960x540 -i $VOTVMP_DISPLAY+160,90 -frames:v 1 "$1"; }
key() { DISPLAY=$VOTVMP_DISPLAY xdotool "$@"; }
#   tap <key>, click <x> <y>        held as long as a finger does
tap() { key keydown "$1"; sleep 0.09; key keyup "$1"; sleep 0.4; }
click() { key mousemove $((160+$1)) $((90+$2)); sleep 0.15; key mousedown 1; sleep 0.12; key mouseup 1; sleep 0.4; }
#   alive <copy> <words>             says whether that copy still runs
alive() { local p; for p in $(pgrep -f "VotV-Win64-Shipping.exe -windowed"); do [ "$(readlink /proc/$p/cwd)" = "$(bin $1)" ] && return 0; done; echo "$1 is GONE: $2 $(date +%T)"; return 1; }
#   bad_line <delay ms> <jitter ms> <loss %>     a bad network on port 7791 to the host; join there. Runs until the shell ends or: kill $LINE
bad_line() { DISP=$VOTVMP_DISPLAY; ROOT="$PWD"; . scripts/wall.sh; nsenter --preserve-credentials -U -n -t "$(wall_net)" python3 tests/live/bad_line.py 7791 $PORT "$@" & LINE=$!; }
