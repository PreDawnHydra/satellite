-- Which way a body is turned while its owner looks around: eyes and head go first, the upper body follows a part of the way,
-- and only when it gets uncomfortable the hips and feet turn after it. Walking sideways, the hips turn a little towards where it
-- goes; the feet do the rest (gait.hpp). The owner's copy works this out, the others are
-- told, so everybody sees the same. Pure, tested offline. Angles in degrees.
local M = {}
M.WALKS = 40                     -- cm/s: from here on it goes somewhere
local COMFORT, MOST = 55, 95     -- standing: how far the look may be to the side for long, and at all
local SETTLE, SETTLE_MS = 20, 1300        -- a smaller angle is given up after a while
-- walking: how far the hips turn from the look, for a way so many degrees to the side of it
local HIPS = { { 0, 0 }, { 45, 30 }, { 90, 55 }, { 135, -28 }, { 180, 0 } }
M.HIPS = HIPS
local FAST, STIFF = 170, 6       -- degrees a second at most; how eagerly the body follows (more = snappier)

local function wrap(a) return (a + 180) % 360 - 180 end
M.wrap = wrap

function M.new(look) return { yaw = look, turning = false, off_ms = 0, speed = 0 } end

-- How far the hips turn for a way so many degrees to the side of the look: most when going sideways, little when slanting
-- back, not at all straight ahead or back. Without a leap anywhere, so that no change of keys throws the hips around.
function M.hips(way)
  local off = math.abs(way)
  for i = 2, #HIPS do local a, b = HIPS[i - 1], HIPS[i]
    if off <= b[1] then return (way < 0 and -1 or 1) * (a[2] + (b[2] - a[2]) * (off - a[1]) / (b[1] - a[1])) end end
  return 0
end

-- s = what new() gave; ms = time since the last call. -> where the body is turned to
function M.update(s, look, vx, vy, ms)
  local dt = math.min(math.max(ms, 0), 250) / 1000
  local want
  if vx * vx + vy * vy > M.WALKS ^ 2 then
    want = look + M.hips(wrap(math.deg(math.atan(vy, vx)) - look))
    s.turning, s.off_ms = false, 0
  else
    local off = wrap(look - s.yaw)
    s.off_ms = math.abs(off) > SETTLE and s.off_ms + ms or 0
    if math.abs(off) > COMFORT or s.off_ms > SETTLE_MS then s.turning = true end
    if s.turning then want = look; if math.abs(off) < 3 then s.turning, s.off_ms = false, 0 end end
  end
  -- a soft spring: sets off and arrives gently, never swings over. In small steps, so that few pictures a second change nothing.
  local by, left = 0, dt
  while left > 1e-6 do
    local h = math.min(left, 1 / 120); left = left - h
    local off = want and wrap(want - s.yaw - by) or 0
    s.speed = s.speed + (off * STIFF * STIFF - 2 * STIFF * s.speed) * h
    s.speed = math.max(-FAST, math.min(FAST, s.speed))
    by = by + s.speed * h
  end
  s.yaw = wrap(s.yaw + by)
  -- nobody looks over their own back: a quick turn of the head takes the body along
  local off = wrap(look - s.yaw)
  if math.abs(off) > MOST then s.yaw = wrap(look - (off > 0 and MOST or -MOST)) end
  return s.yaw
end
return M
