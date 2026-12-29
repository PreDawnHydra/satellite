-- Time and number of calls per frame of every native object function and slow helper, over 60 frames.
local clock, parts = os.clock, {}
for k, f in pairs(_G) do if type(k) == "string" and k:match("^VotVMPObj_") then
  local e = { name = k, t = 0, n = 0, undo = function() _G[k] = f end }; parts[#parts + 1] = e
  _G[k] = function(...) local a = clock(); local r = table.pack(f(...)); e.t = e.t + clock() - a; e.n = e.n + 1; return table.unpack(r, 1, r.n) end end end
local n = 0
DEV_LOOP(function() n = n + 1; if n < 60 then return false end
  for _, e in ipairs(parts) do e.undo(); if e.n > 0 then P(string.format("  %-24s %.3f ms, %.1f calls per frame", e.name, e.t / n * 1000, e.n / n)) end end
  return true end)
