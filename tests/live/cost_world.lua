-- What the object layer's calls into the game cost, per frame, over FRAMES frames; CORE picks another layer's core.
local us = VotVMPNet_TimeUs; local w = (CORE or VotVMP.session.objects.core).w; local t, keep, n = {}, {}, 0; FRAMES = FRAMES or 400
for k, f in pairs(w) do if type(f) == "function" then keep[k] = f; t[k] = { 0, 0, 0 }; w[k] = function(...) local a = us(); local r = table.pack(f(...)); local d = us() - a; local e = t[k]; e[1] = e[1] + 1; e[2] = e[2] + d; if d > e[3] then e[3] = d end return table.unpack(r, 1, r.n) end end end
DEV_LOOP(function() n = n + 1; if n < FRAMES then return false end for k, f in pairs(keep) do w[k] = f end
  for k, e in pairs(t) do if e[1] > 0 then P(string.format("%-10s %6.1f calls %7.3f ms per frame, worst %6.2f ms", k, e[1] / n, e[2] / n / 1000, e[3] / 1000)) end end return true end)
