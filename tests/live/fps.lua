-- Frame time over 60 frames, and the part of it the mod's own update takes.
local U = require("util"); local S = VotVMP.session; local n, t0, mine = 0, nil, 0
local real = S.update; S.update = function() local t = U.now_ms(); real(); mine = mine + U.now_ms() - t end
DEV_LOOP(function() n = n + 1; if n == 1 then t0, mine = U.now_ms(), 0 end
  if n == (FRAMES or 60) + 1 then S.update = real; local a = 0; for _, x in ipairs(FindAllOf("Actor") or {}) do a = a + 1 end
    P(string.format("%.1f ms per frame, mod %.1f ms, %d actors", (U.now_ms() - t0) / (n - 1), mine / (n - 1), a)) return true end return false end)
