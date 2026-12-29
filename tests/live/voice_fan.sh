#!/usr/bin/env bash
# voice_fan.sh: a loud PC fan beside the microphone, 12 s alone and then with words, between two copies on the small map. build/voice/fan_words.raw: that recording.
source "$(dirname "$0")/lib.sh"; source tests/live/voice.sh; trap 'down main p2 2>/dev/null' EXIT
vup main "$VOICE/fan_words.raw" autoload=flatgrass auto=host || exit 1; vup p2 "" autoload=flatgrass || exit 1
until_log main "hosting on port" 25; until_log p2 "in map flatgrass" 25; echo 'VotVMP.session.join("127.0.0.1:7790")' | lua p2 1 >/dev/null; until_log p2 "joined the game" 10; sleep 1; put main 200 0 277; put p2 0 0 277
echo 'local n, on, t0 = 0, {}, require("util").now_ms(); DEV_LOOP(function() local s = math.floor((require("util").now_ms() - t0) / 1000); on[s] = on[s] or { 0, 0 }; on[s][2] = on[s][2] + 1; if VotVMPVoice_State() then on[s][1] = on[s][1] + 1 end; if s == 29 and n == 0 then n = 1; local l = {}; for i = 0, 28 do l[#l + 1] = string.format("%.0f", 9 * on[i][1] / on[i][2]) end P("microphone open, tenths of each second: " .. table.concat(l)) end end)' | lua main 31 | grep tenths
python3 - "$VOICE/heard_p2.raw" <<'P'
import sys,array,math
a=array.array('f'); a.frombytes(open(sys.argv[1],'rb').read()[-8*48000*28:]); print("heard, dB each second:", *("%.0f"%(10*math.log10(sum(x*x for x in a[i:i+96000:8])/12000+1e-12)) for i in range(0,len(a)-95999,96000)))
P
alive main; alive p2
