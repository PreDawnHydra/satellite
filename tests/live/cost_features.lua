-- What each feature's part of the frame costs, over FRAMES frames.
local U = require("util"); local S = VotVMP.session; local spent, keep, n = {}, {}, 0
for _, f in ipairs(S.features) do if f.on_update then keep[f] = f.on_update; f.on_update = function(...) local t = U.now_ms(); keep[f](...); spent[f.name] = (spent[f.name] or 0) + U.now_ms() - t end end end
DEV_LOOP(function() n = n + 1; if n <= (FRAMES or 60) then return false end
  for f, fn in pairs(keep) do f.on_update = fn end
  for name, ms in pairs(spent) do P(string.format("%7.2f ms  %s", ms / n, name)) end return true end)
