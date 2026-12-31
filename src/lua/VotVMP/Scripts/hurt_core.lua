-- Blows between players. Pure logic, tested in tests/lua/test_hurt.lua.
local M = { HURT = 110, MOST = 1000, WIDE = 30 }        -- WIDE: how far from the middle a body can still be hit

-- One blow: who is hit, how hard, which way it pushes.
function M.pack(id, damage, push) return string.pack("<BBffff", M.HURT, id, damage, push[1], push[2], push[3]) end
function M.unpack(d)
  local ok, _, id, damage, x, y, z = pcall(string.unpack, "<BBffff", d)
  if not ok or #d ~= 18 then return nil end
  for _, v in ipairs({ damage, x, y, z }) do if v ~= v or math.abs(v) > 1e7 then return nil end end
  if damage <= 0 or damage > M.MOST then return nil end
  return id, damage, { x, y, z }
end

-- Where along a straight blow (from, direction of length 1, reach) an upright figure is hit: distance, or nil.
-- half: half its height; at: its middle
function M.touches(from, dir, reach, at, half)
  local flat = dir[1] ^ 2 + dir[2] ^ 2
  local x, y = at[1] - from[1], at[2] - from[2]
  local side = flat > 1e-6 and (x * dir[2] - y * dir[1]) ^ 2 / flat or x * x + y * y
  if side > M.WIDE ^ 2 then return nil end
  local function inside(t) return t >= 0 and t <= reach and math.abs(from[3] + dir[3] * t - at[3]) <= half end
  local first, last = 0, reach
  if flat > 1e-6 then
    local middle, deep = (x * dir[1] + y * dir[2]) / flat, math.sqrt((M.WIDE ^ 2 - side) / flat)
    first, last = math.max(0, middle - deep), math.min(reach, middle + deep)
  end
  if first > last then return nil end
  if inside(first) then return first end
  if math.abs(dir[3]) < 1e-6 then return nil end
  local top, bottom = (at[3] + half - from[3]) / dir[3], (at[3] - half - from[3]) / dir[3]       -- in from above or below
  local t = math.min(top, bottom)
  return t >= first and t <= last and t or nil
end

-- figures: { { id =, at =, half = } } -> the first one hit and how far away
function M.first(from, dir, reach, figures)
  local best, near
  for _, f in ipairs(figures) do
    local t = M.touches(from, dir, reach, f.at, f.half)
    if t and (not near or t < near) then best, near = f, t end
  end
  return best, near
end
return M
