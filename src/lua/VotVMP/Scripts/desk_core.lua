-- The signal desk, shared while it is being used: where the view is, the scan, the dishes, downloading, processing,
-- playing and the log. Each of these is a lane of its own. Whoever did something to a lane last leads it: their copy
-- runs it, the others show what it says. Nobody in particular leads a lane nobody touched: the keeper of the level does.
-- Pure logic, tested offline; the game's side is features/desk.lua.
--
-- A lane (world.lanes[i]):
--   name, fmt      its name; how its values are packed
--   keys           { place of a value = how far it has to be from what was last known to count as somebody's doing }
--   acts(v, old)   another way to see that somebody did something
--   pace           ms between two messages while it runs or is moved
--   read()         -> values or nil (not there right now)
--   apply(v, old)  show these
--   runs(v)        does it go on by itself (told at its pace)? numbers that are not in keys only go along
--   follow(v)      every frame on copies that do not lead it: keep it from getting ahead
--   ends(v, old)   true: this change is how it ends by itself on every copy, nobody did it
--   keeper_only    what changes here by itself counts on the keeper's copy only; up(v, old) tells a player's doing
--   take_over(v)   its leader left, this copy goes on with it
local M = { LANE = 111, ASK = 112 }
local AGAIN_MS = 3000              -- the keeper repeats every lane this often: whoever missed or overruled something catches up
local MINE_MS = 800                -- what was done here just now is not undone by a message that was already on its way
local ASK_MS = 4000

local Core = {}
Core.__index = Core

function M.new(o)
  local self = setmetatable({ w = o.world, me = o.me, keeper = o.keeper, send = o.send, log = o.log or function() end, lanes = {} }, Core)
  for i, spec in ipairs(o.world.lanes) do self.lanes[i] = { spec = spec, i = i, acted_at = -1e9, sent_at = -1e9 } end
  self.ready = o.keeper
  return self
end

local function differs(spec, a, b)
  for i, far in pairs(spec.keys) do
    local x, y = a[i], b[i]
    if type(x) == "number" and type(y) == "number" then
      if math.abs(x - y) > far then return true end
    elseif x ~= y then return true end
  end
  return false
end
M.differs = differs

function Core:leads(l) if l.leader == nil then return self.keeper end return l.leader == self.me end
function Core:lane(name) for _, l in ipairs(self.lanes) do if l.spec.name == name then return l end end end

-- did: somebody did something; otherwise it only says how far what runs has come
local function message(l, v, did) return string.pack("<BBBI4", M.LANE, l.i, did and 1 or 0, l.leader or 0) .. string.pack(l.spec.fmt, table.unpack(v)) end

function Core:tell(l, v, now, except)
  self.send("all", message(l, v, l.did), except)
  l.sent_at, l.dirty, l.did, l.told = now, false, false, v
end

local function step(self, l, now)
  local s = l.spec
  local v = s.read()
  if not v then l.known = nil return end
  if not l.known then l.known = v return end
  local changed = differs(s, v, l.known) or s.acts ~= nil and s.acts(v, l.known)
  if changed and s.ends and s.ends(v, l.known) then l.known, changed = v, false end
  if changed and s.keeper_only and not self.keeper and not (s.up and s.up(v, l.known)) then changed = false; l.known = s.apply(l.known, v) or l.known end
  if changed then
    if self.ready then
      l.leader, l.acted_at, l.dirty, l.did, l.known = self.me, now, true, true, v
    else l.known = v end
  elseif self:leads(l) then
    if s.runs and s.runs(v) or l.told and differs(s, v, l.told) then l.dirty = true end        -- also what changes slowly
    l.known = v
  elseif s.follow then s.follow(l.known) end
  if l.dirty and self:leads(l) and now - l.sent_at >= s.pace then self:tell(l, v, now)
  elseif self.keeper and now - l.sent_at > AGAIN_MS and not l.dirty then self:tell(l, l.known, now) end
end

function Core:update(now)
  if not self.ready and now - (self.asked_at or -1e9) > ASK_MS then self.asked_at = now; self.send(nil, string.pack("<B", M.ASK)) end
  for _, l in ipairs(self.lanes) do step(self, l, now) end
end

function Core:receive(from, data, now)
  local kind = data:byte(1)
  if kind == M.ASK then
    if not self.keeper then return end
    for _, l in ipairs(self.lanes) do if l.known then self.send(from, message(l, l.known)) end end
    self.send(from, string.pack("<B", M.ASK))
    return
  end
  local ok, _, i, did, leader = pcall(string.unpack, "<BBBI4", data)
  local l = ok and self.lanes[i]
  if not l then return end
  local got = table.pack(pcall(string.unpack, l.spec.fmt, data, 8))
  if not got[1] then return end
  local v = table.move(got, 2, got.n - 1, 1, {})
  for _, x in ipairs(v) do if x ~= x or x == math.huge or x == -math.huge then return end end
  if self.keeper and l.spec.keeper_only and not l.spec.up then return end
  if l.spec.fits and not l.spec.fits(v) then return end
  step(self, l, now)                       -- what was done here since the last look must not be painted over unseen
  if self.keeper and did == 0 and l.leader ~= from then return end        -- does not know yet that somebody else has taken it over
  if self.keeper then leader = from end                       -- nobody speaks for somebody else
  if leader == 0 then leader = nil end
  if not self.keeper then
    if leader == self.me and self:leads(l) then return end          -- my own words coming back
    if now - l.acted_at < MINE_MS then return end
  end
  l.leader = leader
  local old = l.spec.read()
  if self.keeper then l.did = true; self:tell(l, v, now, from) end
  if not old then l.known = nil return end
  l.known = l.spec.apply(v, old) or v
end

function Core:answered() self.ready = true end

function Core:player_gone(id)
  for _, l in ipairs(self.lanes) do
    if l.leader == id then
      l.leader = nil
      if self.keeper and l.known and l.spec.take_over then l.known = l.spec.take_over(l.known) or l.known; l.dirty = true end
    end
  end
end

return M
