-- Messages about who sits where and how a vehicle is doing. Pure, tested offline.
--   SEAT: player, kind (0 none, 1 on a vehicle, 2 on something that stands still), object id, place relative to it
--   RIG:  object id, { field = text }        only fields that changed; `all` marks the full state for a newcomer
local M = { SEAT = 78, RIG = 79 }
local function finite(v, limit) return v == v and v > -limit and v < limit end
function M.seat(who, s) return string.pack("<BBBI4ffff", M.SEAT, who, s.kind, s.object, s.x, s.y, s.z, s.yaw) end
function M.read_seat(d)
  local ok, _, who, kind, object, x, y, z, yaw = pcall(string.unpack, "<BBBI4ffff", d)
  if not ok or kind > 2 then return nil end
  -- on a vehicle the place is one on the vehicle; on a chair z is how high its floor is in the world
  if not (finite(x, 2000) and finite(y, 2000) and finite(z, kind == 2 and 1e6 or 2000) and finite(yaw, 1e4)) then return nil end
  return who, { kind = kind, object = object, x = x, y = y, z = z, yaw = yaw }
end
function M.rig(object, fields)
  local t, n = {}, 0
  for k, v in pairs(fields) do n = n + 1; t[n] = string.pack("<s1s2", k, v) end
  table.sort(t)
  return string.pack("<BI4B", M.RIG, object, n) .. table.concat(t)
end
-- allowed = set of field names; anything else in the message makes it worthless
function M.read_rig(d, allowed)
  local ok, object, fields = pcall(function()
    local _, id, n, pos = string.unpack("<BI4B", d)
    local f = {}
    for _ = 1, n do
      local k, v
      k, v, pos = string.unpack("<s1s2", d, pos)
      if not allowed[k] or #v > 400 or v:find("[\n\31]") then error("field") end
      f[k] = v
    end
    return id, f
  end)
  if ok then return object, fields end
end
-- Did this value change enough to tell the others? Fuel and the like run down all the time; whole steps will do.
function M.news(old, new, step)
  if old == new then return false end
  if not old or not step then return true end
  local a, b = {}, {}
  for x in old:gmatch("%-?%d+%.?%d*") do a[#a + 1] = tonumber(x) end
  for x in new:gmatch("%-?%d+%.?%d*") do b[#b + 1] = tonumber(x) end
  if #a ~= #b then return true end
  for i = 1, #a do if math.abs(a[i] - b[i]) >= step then return true end end
  return false
end
return M
