-- The mod's part of FRAMES frames, by feature: average, the worst one in a hundred, the worst. Milliseconds.
local us = VotVMPNet_TimeUs; local S = VotVMP.session; local rec, keep, n = {}, {}, 0; FRAMES = FRAMES or 600
local function wrap(t, k, name) local f = t[k]; if not f then return end; keep[#keep + 1] = function() t[k] = f end; local r = { name = name, v = {}, now = 0 }; rec[#rec + 1] = r
  t[k] = function(...) local a = us(); local x = table.pack(f(...)); r.now = r.now + us() - a; return table.unpack(x, 1, x.n) end end
wrap(S, "update", "ALL"); wrap(VotVMP.menu, "update", "menu"); wrap(VotVMP.chat, "ensure", "chat")
for _, f in ipairs(S.features) do wrap(f, "on_update", f.name); wrap(f, "on_host_update", f.name .. " (host)") end
DEV_LOOP(function() n = n + 1
  for _, r in ipairs(rec) do if n > 1 then r.v[#r.v + 1] = r.now end r.now = 0 end
  if n <= FRAMES then return false end
  for _, u in ipairs(keep) do u() end
  for _, r in ipairs(rec) do table.sort(r.v); local s = 0; for _, x in ipairs(r.v) do s = s + x end
    if s / #r.v > 10 then P(string.format("%-16s %6.2f avg %6.2f p99 %6.2f max", r.name, s / #r.v / 1000, r.v[math.ceil(#r.v * 0.99)] / 1000, r.v[#r.v] / 1000)) end end
  return true end)
