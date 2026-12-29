-- Running total of messages received by type: count, bytes, time spent handling. Printed by MSGS().
local U = require("util"); local S = VotVMP.session; MSG = {}
local side = S.mode == "host" and "host" or "client"
for _, f in ipairs(S.features) do for t, h in pairs(f.messages or {}) do local fn = h[side]; if fn then
  h[side] = function(...) local a = os.clock(); local data = side == "client" and ... or select(3, ...); fn(...); local m = MSG[t] or { 0, 0, 0, f.name }; MSG[t] = m; m[1] = m[1] + 1; m[2] = m[2] + #data; m[3] = m[3] + os.clock() - a end end end end
function MSGS() local l = {}; for t, m in pairs(MSG) do l[#l + 1] = { t, m } end table.sort(l, function(a, b) return a[2][3] > b[2][3] end)
  for i = 1, math.min(8, #l) do local m = l[i][2]; P(string.format("type %d (%s): %d messages, %d bytes, %.0f ms", l[i][1], m[4], m[1], m[2], m[3] * 1000)) end MSG = {} end
P("counting")
