-- ID must be set by a line before this file: samples where this copy shows that object, every frame for 6 s.
WATCH = {}
local n, last, big = 0, nil, 0
DEV_LOOP(function() n = n + 1; if n > 700 then return true end
  local o = VotVMP.session.objects.core.by_id[ID]
  if o and o.h then local x, y, z = VotVMPObj_Pose(o.h); if x then
    local t = require("util").now_ms()
    if last then local d = math.sqrt((x - last[1]) ^ 2 + (y - last[2]) ^ 2 + (z - last[3]) ^ 2); if d > big then big = d end end
    last = { x, y, z }; WATCH[#WATCH + 1] = { t, x, y, z, o.mode } end end
  return false end)
function report() local m = {}; for _, w in ipairs(WATCH) do m[w[5]] = (m[w[5]] or 0) + 1 end
  local s = ""; for k, v in pairs(m) do s = s .. k .. "=" .. v .. " " end
  P("frames", #WATCH, "largest step between frames (cm)", string.format("%.1f", big), s)
  for i = 1, #WATCH, math.max(1, #WATCH // 12) do local w = WATCH[i]; P("AT", w[1], string.format("%.0f %.0f %.0f %s", w[2], w[3], w[4], w[5])) end end
P("watching", ID)
