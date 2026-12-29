-- Watches things around a table (TABLE_ID): reports each that passes from above its top to below it inside its outline. player.lua first.
local core = VotVMP.session.objects.core; local tb = core.by_id[TABLE_ID]; local ta = actor_of(TABLE_ID)
local c, e = {}, {}; ta:GetActorBounds(true, c, e, false); local up = c.Z + e.Z - ta:K2_GetActorLocation().Z
THROUGH, EDGE = {}, {}; WATCH = (WATCH or 0) + 1; local me = WATCH; local was = {}
local near, n = {}, 0
DEV_LOOP(function() if WATCH ~= me then return true end
  n = n + 1; local tx, ty, tz, tp, tyaw = VotVMPObj_Pose(tb.h)
  if not tx then return true end
  if n % 20 == 1 then near = {} for id, o in pairs(core.by_id) do if o ~= tb and o.h then local q = o.cur or o.pose if (q[1] - tx) ^ 2 + (q[2] - ty) ^ 2 < 250 ^ 2 and math.abs(q[3] - tz) < 250 then near[id] = o end end end end
  local r = math.rad(-ta:K2_GetActorRotation().Yaw); local co, si = math.cos(r), math.sin(r)
  for id, o in pairs(near) do local x, y, z = VotVMPObj_Pose(o.h)
    if x then local dx, dy = x - tx, y - ty; local lx, ly, lz = dx * co - dy * si, dx * si + dy * co, z - tz - up
      local inside = math.abs(lx) < HX and math.abs(ly) < HY
      local w = was[id]
      if lz > -3 then was[id] = { inside = inside, z = lz, n = n, v = w and lz - w.z }
      elseif lz < -12 and w then
        local t = (inside and w.inside) and THROUGH or EDGE
        t[#t + 1] = string.format("%d:%s%s owner %d %s frames %d from %.0f (held %s)", id, o.mode, o.sim and "" or "!", o.owner, o.class:match("[^%.]+$"), n - w.n, w.z, tostring(o.grab)); was[id] = nil end end end
  return false end)
