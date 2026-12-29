-- Watches every object: largest single-frame step, highest speed seen, farthest distance from where it started.
SPREAD = { step = 0, far = 0, n = 0, up = 0 }
local start, last = {}, {}
DEV_LOOP(function() SPREAD.n = SPREAD.n + 1; if SPREAD.n > (FRAMES or 700) then return true end
  for id, o in pairs(VotVMP.session.objects.core.by_id) do local x, y, z = VotVMPObj_Pose(o.h or 0)
    if x then local s = start[id]; if not s then start[id] = { x, y, z }; s = start[id] end
      local l = last[id]; if l then local d = math.sqrt((x - l[1]) ^ 2 + (y - l[2]) ^ 2 + (z - l[3]) ^ 2); if d > SPREAD.step then SPREAD.step, SPREAD.id, SPREAD.mode = d, id, o.mode end end
      last[id] = { x, y, z }
      local f = math.sqrt((x - s[1]) ^ 2 + (y - s[2]) ^ 2); if f > SPREAD.far then SPREAD.far = f end
      if z - s[3] > SPREAD.up then SPREAD.up = z - s[3] end end end
  return false end)
P("watching all")
