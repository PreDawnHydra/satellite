-- The scripts called most often over 60 frames, and how long those frames took.
local U = require("util"); VotVMPStage_Profile(true); local n, t0 = 0, U.now_ms()
DEV_LOOP(function() n = n + 1; if n < 60 and U.now_ms() - t0 < 20000 then return false end
  local l, all = {}, 0; for c, f in VotVMPStage_Profile(false):gmatch("(%d+) ([^\n]+)") do l[#l + 1] = { tonumber(c), f }; all = all + c end
  table.sort(l, function(a, b) return a[1] > b[1] end); P(string.format("%.1f ms per frame, %d script calls per frame", (U.now_ms() - t0) / n, all // n))
  for i = 1, math.min(14, #l) do P(l[i][1] // n, l[i][2]) end return true end)
