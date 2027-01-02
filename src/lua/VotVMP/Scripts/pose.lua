-- Positions and rotations of world objects, and playing back somebody else's movement smoothly.
-- A pose is { x, y, z, pitch, yaw, roll } in game units and degrees. Pure math, tested offline.
local M = {}
local rad, sin, cos, sqrt, abs = math.rad, math.sin, math.cos, math.sqrt, math.abs
local function atan2(y, x) return math.atan(y, x) end

-- Same conventions as the engine's FRotator::Quaternion and FQuat::Rotator.
function M.quat(p)
  local sp, cp = sin(rad(p[4]) / 2), cos(rad(p[4]) / 2)
  local sy, cy = sin(rad(p[5]) / 2), cos(rad(p[5]) / 2)
  local sr, cr = sin(rad(p[6]) / 2), cos(rad(p[6]) / 2)
  return cr * sp * sy - sr * cp * cy, -cr * sp * cy - sr * cp * sy, cr * cp * sy - sr * sp * cy, cr * cp * cy + sr * sp * sy
end
function M.rotator(x, y, z, w)
  local t = z * x - w * y
  local yy, yx = 2 * (w * z + x * y), 1 - 2 * (y * y + z * z)
  local yaw = math.deg(atan2(yy, yx))
  if t < -0.4999995 then return -90, yaw, (-yaw - 2 * math.deg(atan2(x, w)) + 180) % 360 - 180 end
  if t > 0.4999995 then return 90, yaw, (yaw - 2 * math.deg(atan2(x, w)) + 180) % 360 - 180 end
  return math.deg(math.asin(2 * t)), yaw, math.deg(atan2(-2 * (w * x + y * z), 1 - 2 * (x * x + y * y)))
end

-- Turns written as {pitch, yaw, roll}: b as seen from a, and b on top of a.
local function q3(r) return M.quat({ 0, 0, 0, r[1], r[2], r[3] }) end
local function mul(ax, ay, az, aw, bx, by, bz, bw)
  return aw * bx + ax * bw + ay * bz - az * by, aw * by - ax * bz + ay * bw + az * bx, aw * bz + ax * by - ay * bx + az * bw, aw * bw - ax * bx - ay * by - az * bz
end
function M.turn_from(a, b) local x, y, z, w = q3(a); return { M.rotator(mul(-x, -y, -z, w, q3(b))) } end
function M.turn_on(a, b) local x, y, z, w = q3(a); return { M.rotator(mul(x, y, z, w, q3(b))) } end

local function turned(x, y, z, w, v)                -- v turned by a quaternion
  local tx, ty, tz = 2 * (y * v[3] - z * v[2]), 2 * (z * v[1] - x * v[3]), 2 * (x * v[2] - y * v[1])
  return { v[1] + w * tx + y * tz - z * ty, v[2] + w * ty + z * tx - x * tz, v[3] + w * tz + x * ty - y * tx }
end
-- v, a direction in the world, as seen from something that lies like p; and where q ends up when what it lies on goes from a to b.
function M.seen_from(p, v) local x, y, z, w = M.quat(p); return turned(-x, -y, -z, w, v) end
function M.moved_along(a, b, q)
  local v = M.seen_from(a, { q[1] - a[1], q[2] - a[2], q[3] - a[3] })
  local x, y, z, w = M.quat(b)
  v = turned(x, y, z, w, v)
  local ax, ay, az, aw = M.quat(a)
  local qx, qy, qz, qw = mul(-ax, -ay, -az, aw, M.quat(q))
  return { b[1] + v[1], b[2] + v[2], b[3] + v[3], M.rotator(mul(x, y, z, w, qx, qy, qz, qw)) }
end
function M.point(r, v) local x, y, z, w = q3(r); return turned(x, y, z, w, v) end
-- How something long lies in the fist of a hanging arm: its working end ahead and a little up. The hand is at the
-- origin, so the working end is the one that reaches further from it. turn = how the holder sees it: decides how it is
-- rolled, and which end is ahead when both are as long. size = lowest and highest corner; roll = degrees more around
-- its length. Returns nil for things that are not long.
local AHEAD = { cos(rad(25)) * cos(rad(8)), cos(rad(25)) * sin(rad(8)), sin(rad(25)) }
function M.hold_long(turn, lo, hi, roll)
  local size = { hi[1] - lo[1], hi[2] - lo[2], hi[3] - lo[3] }
  local k = size[1] >= size[2] and size[1] >= size[3] and 1 or size[2] >= size[3] and 2 or 3
  for i = 1, 3 do if i ~= k and size[i] * 1.5 > size[k] then return nil end end
  local x, y, z, w = q3(turn)
  local along = { 0, 0, 0 }; along[k] = 1
  local v, off = turned(x, y, z, w, along), lo[k] + hi[k]
  local s = off >= 0 and 1 or -1
  if abs(off) < 0.15 * size[k] then s = v[1] * AHEAD[1] + v[2] * AHEAD[2] + v[3] * AHEAD[3] >= 0 and 1 or -1 end
  v = { v[1] * s, v[2] * s, v[3] * s }
  -- the shortest way from where it points to where it should
  local cx, cy, cz = v[2] * AHEAD[3] - v[3] * AHEAD[2], v[3] * AHEAD[1] - v[1] * AHEAD[3], v[1] * AHEAD[2] - v[2] * AHEAD[1]
  local cw = 1 + v[1] * AHEAD[1] + v[2] * AHEAD[2] + v[3] * AHEAD[3]
  if cw < 1e-4 then cx, cy, cz, cw = 0, 0, 1, 0 end          -- right behind: about face
  local n = sqrt(cx * cx + cy * cy + cz * cz + cw * cw)
  x, y, z, w = mul(cx / n, cy / n, cz / n, cw / n, x, y, z, w)
  local h = rad(roll or 0) / 2
  x, y, z, w = mul(AHEAD[1] * sin(h), AHEAD[2] * sin(h), AHEAD[3] * sin(h), cos(h), x, y, z, w)
  return { M.rotator(x, y, z, w) }
end

function M.dist2(a, b)
  local dx, dy, dz = a[1] - b[1], a[2] - b[2], a[3] - b[3]
  return dx * dx + dy * dy + dz * dz
end
-- Angle in degrees between two orientations (the same orientation written differently counts as 0).
function M.angle(a, b)
  if a[4] == b[4] and a[5] == b[5] and a[6] == b[6] then return 0 end
  local x1, y1, z1, w1 = M.quat(a)
  local x2, y2, z2, w2 = M.quat(b)
  -- via the difference vector: accurate for tiny angles, where the dot product is not
  if x1 * x2 + y1 * y2 + z1 * z2 + w1 * w2 < 0 then x2, y2, z2, w2 = -x2, -y2, -z2, -w2 end
  local d = sqrt((x1 - x2) ^ 2 + (y1 - y2) ^ 2 + (z1 - z2) ^ 2 + (w1 - w2) ^ 2)
  return math.deg(4 * math.asin(math.min(1, d / 2)))
end
function M.differs(a, b, cm, degrees)
  if M.dist2(a, b) > cm * cm then return true end
  -- the angle is never more than the three differences together: settles nearly every case without the real sum
  local x, y, z = a[4] - b[4], a[5] - b[5], a[6] - b[6]
  if (x < 0 and -x or x) + (y < 0 and -y or y) + (z < 0 and -z or z) <= degrees then return false end
  return M.angle(a, b) > degrees
end
function M.sane(p)
  for i = 1, 6 do
    local v = p[i]
    if type(v) ~= "number" or v ~= v or abs(v) > 1e8 then return false end
  end
  return true
end

function M.mix(a, b, t)
  if t <= 0 then return a elseif t >= 1 then return b end
  local x1, y1, z1, w1 = M.quat(a)
  local x2, y2, z2, w2 = M.quat(b)
  if x1 * x2 + y1 * y2 + z1 * z2 + w1 * w2 < 0 then x2, y2, z2, w2 = -x2, -y2, -z2, -w2 end
  local x, y, z, w = x1 + (x2 - x1) * t, y1 + (y2 - y1) * t, z1 + (z2 - z1) * t, w1 + (w2 - w1) * t
  local n = sqrt(x * x + y * y + z * z + w * w)
  if n < 1e-6 then return b end
  local p, yw, r = M.rotator(x / n, y / n, z / n, w / n)
  return { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t, p, yw, r }
end

---------------------------------------------------------------------------------------------------------------
-- Clock offset to another player's computer, from message times: the fastest delivery seen lately is the best
-- estimate, and the estimate may creep up slowly so that a route that got slower is followed.
function M.new_clock() return { off = nil, at = 0 } end
function M.clock_push(c, sent, now)
  local d = now - sent
  if not c.off then c.off, c.at = d, now; return end
  c.off = c.off + (now - c.at) * 0.002        -- 2 ms per second
  c.at = now
  if d < c.off then c.off = d end
end

-- A track holds the last received poses of one object with their sender times.
function M.new_track() return { n = 0 } end
function M.track_push(tr, t, pose)
  local last = tr[tr.n]
  if last and t <= last.t then return false end
  tr.n = tr.n + 1
  tr[tr.n] = { t = t, p = pose }
  if tr.n > 32 then table.remove(tr, 1); tr.n = tr.n - 1 end
  return true
end
-- Pose at sender time t. Second value: true when t is past the newest entry (it then holds still there).
function M.track_at(tr, t)
  local n = tr.n
  if n == 0 then return nil, true end
  if t >= tr[n].t then return tr[n].p, true end
  for i = n - 1, 1, -1 do
    local a = tr[i]
    if t >= a.t then
      local b = tr[i + 1]
      return M.mix(a.p, b.p, (t - a.t) / (b.t - a.t)), false
    end
  end
  return tr[1].p, false
end

return M
