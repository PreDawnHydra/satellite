#!/usr/bin/env bash
# wx.sh <copy>...: the weather on these copies at the same moment, one line each
source "$(dirname "$0")/lib.sh"
for c in "$@"; do lua $c 2 < tests/live/weather.lua | grep WX | sed "s/^WX/$c/;s/clouds=[^ ]*//;s/prob=[^ ]*//" > /tmp/wx_$c.txt & done; wait; for c in "$@"; do cat /tmp/wx_$c.txt; done
