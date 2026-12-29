-- Following the authority's clock. Pure logic (no game calls) so it can be tested offline.
-- The authority reports where its clock is about once a second; a follower shows the time in between by
-- continuing at the rate the last two reports imply (that covers every way the game speeds time up or stops it)
-- and holds still when reports stop coming.
local M = {}

-- Keep running this long past the last report, then hold. Reports are sent unreliably once a second, so a few
-- in a row can be lost on a poor connection without it meaning anything; the session itself times out at 15 s.
local HOLD_MS = 10000
local MAX_RATE = 5000       -- game seconds per real second we are willing to believe

local function finite(x) return type(x) == "number" and x == x and x > -math.huge and x < math.huge end

function M.new() return { last = nil, rate = 0 } end

-- msg = { seq, host_ms, day, total, day_number, scale, max }. Returns true when the report was taken.
function M.accept(f, msg, now)
  if not (finite(msg.day) and finite(msg.total) and finite(msg.scale) and finite(msg.max)) then return false end
  if type(msg.day_number) ~= "number" or msg.day_number < 0 or msg.day_number > 10000000 then return false end
  if msg.max < 1 or msg.max > 1000000 or msg.day < 0 or msg.day > msg.max then return false end
  if msg.scale < 0 or msg.scale > MAX_RATE or msg.total < 0 then return false end
  local prev = f.last
  if prev and ((msg.seq - prev.seq) & 0xFFFFFFFF) >= 0x80000000 then return false end   -- older than what we have
  if prev and msg.seq == prev.seq then return false end
  local abs = msg.day_number * msg.max + msg.day
  local rate = msg.scale
  if prev and prev.max == msg.max then
    local dt = ((msg.host_ms - prev.host_ms) & 0xFFFFFFFF) / 1000
    if dt > 0.05 and dt < 5 then
      local measured = (abs - prev.abs) / dt
      if measured >= 0 and measured <= MAX_RATE then rate = measured end   -- a jump back or far ahead: not a rate
    end
  end
  f.last = { seq = msg.seq, host_ms = msg.host_ms, abs = abs, total = msg.total, max = msg.max, scale = msg.scale, recv = now }
  f.rate = rate
  return true
end

-- Where the clock is now: day seconds, day number, total seconds, and whether we are holding (reports stopped).
function M.at(f, now)
  local l = f.last
  if not l then return nil end
  local age = now - l.recv
  local holding = age > HOLD_MS
  local dt = math.max(0, math.min(age, HOLD_MS)) / 1000
  local abs = l.abs + f.rate * dt
  local day_number = math.floor(abs / l.max)
  return abs - day_number * l.max, day_number, l.total + f.rate * dt, holding
end

return M
