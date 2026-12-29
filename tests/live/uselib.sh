# source lib.sh first.  use <copy> <class> [component|-] [hold frames] [nth] [seconds]: a player there uses a part of a thing;  still <copy> <class> [nth]: see same.sh
use() { { echo "CLASS='$2' COMP=$([ "${3:--}" = - ] && echo nil || echo "'$3'") HOLD_FRAMES=${4:-3} NTH=${5:-1} ACTION=${ACTION:-nil}"; cat tests/live/use.lua; } | lua $1 ${6:-9} | grep "T "; }
