-- For SECONDS s this player keeps using random doors and switches within reach (without moving).
local c = VotVMP.session.fixtures.core
local stop, n, used = require("util").now_ms() + (SECONDS or 60) * 1000, 0, 0
local list = {}
for _, f in ipairs(c.near) do
  local class = VotVMPFix_Info(f.i)
  if class == "lightswitch_C" then list[#list + 1] = { f, "use" }
  elseif class == "door_C" then list[#list + 1] = { f, "door" } end
end
P("in reach", #list)
BUSY = "running"
DEV_LOOP(function() n = n + 1
  if require("util").now_ms() > stop then BUSY = "done, used " .. used return true end
  if n % 25 ~= 0 or #list == 0 or math.random() < 0.5 then return false end
  local e = list[math.random(#list)]
  local fn = e[2]
  if fn == "door" then fn = VotVMPFix_Flag(e[1].i, "isOpened") and "doorClose" or "doorOpen" end
  VotVMPFix_Call(e[1].i, fn, false); used = used + 1
  return false end)
