-- Time per frame of every part of the mod, over 60 frames.
local clock, parts = os.clock, {}
local function wrap(t, k, name) local f = t[k]; if not f then return end
  local e = { name = name, t = 0, n = 0, undo = function() t[k] = f end }
  parts[#parts + 1] = e
  t[k] = function(...) local a = clock(); local r = table.pack(f(...)); e.t = e.t + clock() - a; e.n = e.n + 1; return table.unpack(r, 1, r.n) end end
wrap(VotVMP.session, "update", "session total"); wrap(VotVMP.menu, "update", "menu"); wrap(VotVMP.chat, "ensure", "chat")
for _, f in ipairs(VotVMP.session.features) do wrap(f, "on_update", f.name .. " update"); wrap(f, "on_host_update", f.name .. " host update") end
local n, t0 = 0, require("util").now_ms()
DEV_LOOP(function() n = n + 1; if n < 60 then return false end
  P(string.format("frame time %.1f ms", (require("util").now_ms() - t0) / n))
  for _, e in ipairs(parts) do e.undo(); if e.n > 0 then P(string.format("  %-28s %.3f ms per frame", e.name, e.t / n * 1000)) end end
  return true end)
