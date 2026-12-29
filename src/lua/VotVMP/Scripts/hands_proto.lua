-- What a player has in the hand and whether their flashlight is on, as a message. Pure, tested offline.
--   { mesh =, sub = (asset paths or ""), scale = {x,y,z}, turn = {pitch,yaw,roll} seen from the holder, light = nil | { intensity, cone, radius, r, g, b } }
local M = { HANDS = 77 }
local F = "<BBs1s1ffffffBfffBBB"
local function finite(v, limit) return v == v and v > -limit and v < limit end
local function path(p) return p == "" or p:match("^/Game/[%w_/%-%.]+$") ~= nil or p:match("^/Engine/[%w_/%-%.]+$") ~= nil end

function M.write(id, h)
  local l = h.light
  return string.pack(F, M.HANDS, id, h.mesh, h.sub, h.scale[1], h.scale[2], h.scale[3], h.turn[1], h.turn[2], h.turn[3], l and 1 or 0, l and l[1] or 0, l and l[2] or 0, l and l[3] or 0, l and l[4] or 0, l and l[5] or 0, l and l[6] or 0)
end
function M.read(d)
  local ok, _, id, mesh, sub, x, y, z, pitch, yaw, roll, on, i, cone, radius, r, g, b = pcall(string.unpack, F, d)
  if not ok or not path(mesh) or not path(sub) then return nil end
  for _, v in ipairs({ x, y, z }) do if not finite(v, 50) then return nil end end
  if not finite(pitch, 1e3) or not finite(yaw, 1e3) or not finite(roll, 1e3) then return nil end
  if not finite(i, 1e6) or not finite(cone, 91) or not finite(radius, 1e6) then return nil end
  return id, { mesh = mesh, sub = sub, scale = { x, y, z }, turn = { pitch, yaw, roll }, light = on == 1 and { i, cone, radius, r, g, b } or nil }
end
return M
