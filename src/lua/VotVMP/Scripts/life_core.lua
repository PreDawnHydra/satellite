-- Who is dead, when they come back, and when the game is over. Host-side rules, pure logic, tested offline.
--   * A dead player waits until the next sun-up (06:00, when the delivery drone sets out), then comes back.
--   * Quitting does not help: whoever left dead is still dead on return, until a sun-up has passed; if it passed
--     while they were away they come back to life as soon as they are in the game again.
--   * When somebody dies and nobody else in the game is alive, the game is over. Leaving never ends it.
-- Time is "absolute seconds": day number * day length + seconds into the day.
local M = { DIED = 61, DEAD_LIST = 62, GAME_OVER = 63 }
local SUNRISE = 6 / 24
local Core = {}
Core.__index = Core

function M.new() return setmetatable({ due = {}, over = false }, Core) end      -- due: player ID -> absolute seconds

function M.next_sunrise(abs, day_length)
  local day = math.floor(abs / day_length)
  local at = (day + SUNRISE) * day_length
  if at <= abs then at = at + day_length end
  return at
end

function Core:is_dead(pid) return self.due[pid] ~= nil end

-- present = set of player IDs in the game. Returns true when nobody in the game is left alive.
function Core:died(pid, abs, day_length, present)
  if self.over or self.due[pid] then return false end
  self.due[pid] = M.next_sunrise(abs, day_length)
  for p in pairs(present) do if not self.due[p] then return false end end
  self.over = true
  return true
end

-- Returns the IDs of those in the game whose time has come. They count as alive from here on.
function Core:tick(abs, day_length, present)
  if self.over then return {} end
  -- a clock that went back (an older save was loaded) must not make anybody wait for days
  local latest = M.next_sunrise(abs, day_length)
  local back = {}
  for pid, at in pairs(self.due) do
    if at > latest then self.due[pid] = latest
    elseif abs >= at and present[pid] then back[#back + 1] = pid end
  end
  table.sort(back)
  for _, pid in ipairs(back) do self.due[pid] = nil end
  return back
end

function Core:save()
  local t = {}
  for pid, at in pairs(self.due) do t[#t + 1] = pid .. " " .. string.format("%.1f", at) end
  table.sort(t)
  return table.concat(t, "\n")
end
function M.load(text)
  local c = M.new()
  for pid, at in (text or ""):gmatch("(%x+) (%-?%d+%.?%d*)") do if #pid == 32 then c.due[pid] = tonumber(at) end end
  return c
end

function M.dead_list(ids) return string.pack("<BB", M.DEAD_LIST, #ids) .. string.char(table.unpack(ids)) end
function M.read_dead_list(d)
  if #d < 2 or #d < 2 + d:byte(2) then return nil end
  return { d:byte(3, 2 + d:byte(2)) }
end

-- Where the n-th thing dropped by a dead player goes, relative to the body: rings that leave room between things,
-- so a full inventory does not burst apart.
function M.drop_spot(n)
  local ring, first = 1, 1
  while n >= first + ring * 6 do first = first + ring * 6; ring = ring + 1 end
  local a = (n - first) / (ring * 6) * 2 * math.pi
  return math.cos(a) * ring * 55, math.sin(a) * ring * 55
end
return M
