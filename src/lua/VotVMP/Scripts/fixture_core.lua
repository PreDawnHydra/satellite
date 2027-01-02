-- State that things have besides their place: doors and switches of the level ("fixtures"), and what loose objects
-- are like (switched on, half eaten, charged). Pure logic, no game calls, tested offline. Used once for each of the
-- two, with their own message numbers.
--
-- Every copy runs the same machinery, so a change usually plays out the same everywhere once it has been started.
-- What is shared is the result: whoever is next to a fixture when it changes reports its new state, the host puts
-- the reports in order and passes them on, and every other copy brings its own fixture to that state. A fixture
-- that changes on a joined copy while its player is nowhere near is put back to the host's state.
--
-- world:
--   count()   info(i) -> name, {x, y, z}      name is the same on every copy
--   read(i) -> state text or nil              apply(i, text)      player() -> {x, y, z} or nil
--   optional: place(i) -> {x, y, z} for things that move          same(text) -> the part of a state that has to agree
--             between two copies that have run apart for a moment (default: all of it)
--   looked_at() -> name of what the local player looks at or uses right now, or nil: watched closely, so that the
--             others see a change at once, however much there is in a room
local pack, unpack = string.pack, string.unpack
local F = { HELLO = 46, SUMS = 47, GET = 48, SET = 49, REPORT = 50, ACK = 51,      -- fixtures
  OBJECT_STATES = 55 }                    -- first of six numbers, in the same order, for loose objects

local C = {
  REACH = 1200,          -- a change this close to the local player is taken to be the player's doing
  NEAR_PER_FRAME = 3, FAR_PER_FRAME = 2,
  SWEEP = 60,
  NEAR_LIST_MS = 1000,
  SETTLE_MS = 600,       -- after a state was applied it is left alone this long, then looked at again
  ASK_MS = 3000,         -- at most this often the host is asked about the same fixture
  BUSY_N = 8, BUSY_MS = 10000,      -- one that changes this often by itself (a flickering lamp) is not reported
  MAX_TEXT = 4 * 1024 * 1024,   -- a drive with a signal on it carries the signal's picture, 80 KB and more as text
  WATCH_MS = 10000, LOOK_EVERY = 4,     -- how long something is watched after being looked at
  SUMS_PER_FRAME = 100,  -- checksums sent to somebody who joins, per frame
}
F.C = C

local Core = {}
Core.__index = Core

local function hash(s)
  local h, n = 0xcbf29ce484222325 ~ #s, #s - #s % 8
  for i = 1, n, 8 do h = (h ~ unpack("<i8", s, i)) * 0x9E3779B97F4A7C15; h = h ~ (h >> 29) end
  for i = n + 1, #s do h = (h ~ s:byte(i)) * 0x100000001b3 end
  return h
end
F.hash = hash

function F.new(cfg)
  local self = setmetatable({ host = cfg.host, me = cfg.me, w = cfg.world, tx = cfg.send, log = cfg.log or function() end,
    what = cfg.what or "fixtures", base = cfg.base or F.HELLO, list = {}, by_name = {}, near = {}, near_at = -math.huge,
    n_i = 0, f_i = 0, a_i = 0, always = {}, watched = {}, frame = 0, no = 0, peers = {}, telling = {}, stats = { reported = 0, applied = 0, put_back = 0 } }, Core)
  for i = 1, self.w.count and self.w.count() or 0 do
    local name, pos = self.w.info(i)
    if name then self:add(i, name, pos) end
  end
  if not self.host then self.tx(nil, pack("<B", self.base)) end
  return self
end

-- Things that come and go. The state is read when it is first needed.
function Core:add(i, name, pos)
  if self.by_name[name] then return end
  local f = { i = i, name = name, pos = pos or { 0, 0, 0 }, changes = {}, slot = #self.list + 1 }
  self.list[f.slot] = f
  self.by_name[name] = f
end
function Core:remove(name)
  local f = self.by_name[name]
  if not f then return end
  local last = self.list[#self.list]
  self.list[f.slot], last.slot = last, f.slot
  self.list[#self.list] = nil
  self.by_name[name], f.gone = nil, true
end

-- For the few things that are changed without being looked at (a cable is plugged in at its other end): these are gone through
-- all the time, wherever they are.
function Core:look_often(name)
  local f = self.by_name[name]
  if f and not f.often then f.often = true; self.always[#self.always + 1] = f end
end

-- Joined copy: something appeared while playing. Make sure it is in the state the host's one is in.
function Core:refresh(name)
  local f = self.by_name[name]
  if self.host or not self.ready or not f then return end
  f.fresh = true
  self.tx(nil, pack("<BI2s2", self.base + 2, 1, name))
end

local function first_look(self, f)
  if f.text == nil then
    local text = self.w.read(f.i)
    f.text, f.seen = text, text
  end
  return f.text
end
local function sum_of(self, f)
  local text = first_look(self, f)
  return text and hash(self.w.same and self.w.same(text) or text)
end

local function msg_set(self, f) return pack("<Bs2s4", self.base + 3, f.name, f.text) end
local function all(self, data, except) for p in pairs(self.peers) do if p ~= except then self.tx(p, data) end end end

local function close(self, f) local p = self.player
  if p and self.w.place then f.pos = self.w.place(f.i) or f.pos end
  return p and (p[1] - f.pos[1]) ^ 2 + (p[2] - f.pos[2]) ^ 2 + (p[3] - f.pos[3]) ^ 2 <= C.REACH ^ 2 end

-- Bring this copy's fixture to a state somebody else reached.
local function apply(self, f, text, now)
  f.text = text
  if self.w.read(f.i) ~= text then
    self.stats.applied = self.stats.applied + 1
    self.w.apply(f.i, text)
    f.settle = now + C.SETTLE_MS
  end
  f.seen = self.w.read(f.i) or text
  f.reached = f.seen          -- as close as this copy got at once; a door may need a moment for the rest
end

local function check(self, f, now)
  if f.text == nil then first_look(self, f); return end
  local text = self.w.read(f.i)
  if not text then return end
  if f.settle then
    if now < f.settle then return end                  -- still getting to the state we were given
    f.settle = nil
    if text == f.reached then f.seen = text; return end      -- did not get any further, and nobody touched it
  elseif text == f.seen then return end
  local before = f.seen
  f.seen = text
  if text == f.text then return end
  if self.host then
    f.text = text
    all(self, msg_set(self, f))
    return
  end
  local ch = f.changes
  if ch[#ch] ~= now then ch[#ch + 1] = now end
  while ch[1] and now - ch[1] > C.BUSY_MS do table.remove(ch, 1) end
  if close(self, f) and #ch < C.BUSY_N then
    self.no = (self.no + 1) & 0xFFFFFFFF
    f.pending, f.text = self.no, text
    self.stats.reported = self.stats.reported + 1
    self.tx(nil, pack("<BI4s2s4", self.base + 4, self.no, f.name, text))
  elseif not f.asked or now - f.asked > C.ASK_MS then
    f.asked = now
    self.stats.put_back = self.stats.put_back + 1
    self.tx(nil, pack("<BI2s2", self.base + 2, 1, f.name))
  else f.seen = before end            -- asked a moment ago: look at it again next time
end

-- Something is happening to this one on this copy: look at it now, whether anybody looks at it or not.
function Core:look(name, now)
  local f = self.by_name[name]
  if f then check(self, f, now) end
end

function Core:update(now)
  self.player = self.w.player()
  -- the list of what is near is made a slice per frame: all at once takes too long in a big world
  local list, i = self.list, self.sweep or 1
  if i > 1 or now - self.near_at > C.NEAR_LIST_MS then
    if i == 1 then self.near_at, self.finding = now, {} end
    local stop = math.min(#list, i + C.SWEEP - 1)
    for k = i, stop do if close(self, list[k]) then self.finding[#self.finding + 1] = list[k] end end
    self.sweep = stop + 1
    if stop >= #list then self.near, self.finding, self.sweep = self.finding, nil, 1 end
  end
  self.frame = self.frame + 1
  if self.w.looked_at and self.frame % C.LOOK_EVERY == 0 then
    local name = self.w.looked_at()
    if name and self.by_name[name] then self.watched[name] = now + C.WATCH_MS end
    for n, till in pairs(self.watched) do
      local f = self.by_name[n]
      if not f or now > till then self.watched[n] = nil else check(self, f, now) end
    end
  end
  for _ = 1, math.min(#self.near, C.NEAR_PER_FRAME) do
    self.n_i = self.n_i % #self.near + 1
    local f = self.near[self.n_i]
    if not f.gone then check(self, f, now) end
  end
  if #self.always > 0 then
    self.a_i = self.a_i % #self.always + 1
    local f = self.always[self.a_i]
    if f.gone then table.remove(self.always, self.a_i) else check(self, f, now) end
  end
  for _ = 1, math.min(#self.list, C.FAR_PER_FRAME) do
    self.f_i = self.f_i % #self.list + 1
    check(self, self.list[self.f_i], now)
  end
  -- checksums for somebody who joined, a few per frame
  for peer, names in pairs(self.telling) do
    local t = {}
    while #t < C.SUMS_PER_FRAME and #names > 0 do
      local f = self.by_name[table.remove(names)]
      local sum = f and sum_of(self, f)
      if sum then t[#t + 1] = pack("<s2i8", f.name, sum) end
    end
    self.tx(peer, pack("<BBI2", self.base + 1, #names == 0 and 1 or 0, #t) .. table.concat(t))
    if #names == 0 then self.telling[peer] = nil end
  end
end

local host_on, client_on = {}, {}
host_on[0] = function(self, from)
  self.peers[from] = true
  local names = {}
  for i, f in ipairs(self.list) do names[i] = f.name end
  self.telling[from] = names
end
host_on[2] = function(self, from, d)
  local n, pos = unpack("<I2", d, 2)
  for _ = 1, n do
    local name; name, pos = unpack("<s2", d, pos)
    local f = self.by_name[name]
    if f and first_look(self, f) then self.tx(from, msg_set(self, f)) end
  end
end
host_on[4] = function(self, from, d, now)
  local no, name, text = unpack("<I4s2s4", d, 2)
  local f = self.by_name[name]
  if f and #text <= C.MAX_TEXT then
    apply(self, f, text, now)
    all(self, msg_set(self, f), from)
  elseif f then self.log("the state of %s is too long (%d)", name, #text) end
  self.tx(from, pack("<BI4s2", self.base + 5, no, name))
end
client_on[1] = function(self, d)
  local last, n, pos = unpack("<BI2", d, 2)
  local ask = {}
  for _ = 1, n do
    local name, h; name, h, pos = unpack("<s2i8", d, pos)
    local f = self.by_name[name]
    if f and sum_of(self, f) ~= h then ask[#ask + 1] = pack("<s2", name) end
  end
  self.shared, self.asked = (self.shared or 0) + n, (self.asked or 0) + #ask
  if #ask > 0 then self.tx(nil, pack("<BI2", self.base + 2, #ask) .. table.concat(ask)) end
  if last == 1 then self.ready = true; self.log("%s: %d shared, %d brought up to date", self.what, self.shared, self.asked) end
end
client_on[3] = function(self, d, now)
  local name, text = unpack("<s2s4", d, 2)
  local f = self.by_name[name]
  -- while a report of ours is on its way the host will order it after this one, so ours stands
  if not f or f.pending then return end
  local have = f.fresh and self.w.read(f.i)
  f.fresh = nil
  if have and self.w.same and self.w.same(have) == self.w.same(text) then f.text, f.seen = text, have; return end
  apply(self, f, text, now)
end
client_on[5] = function(self, d)
  local no, name = unpack("<I4s2", d, 2)
  local f = self.by_name[name]
  if f and f.pending == no then f.pending = nil end
end

function Core:receive(from, d, now)
  local h = (self.host and host_on or client_on)[d:byte(1) - self.base]
  if not h then return end
  local ok, err = pcall(h, self, self.host and from or d, self.host and d or now, now)
  if not ok then self.log("damaged fixture message (%s)", tostring(err)) end
end
-- Host: passes on what this one is like right now, although nobody did anything to it. For numbers that run by themselves
-- on every copy and slowly come apart.
function Core:retell(f, text)
  if not self.host or f.gone or not next(self.peers) then return end
  f.text, f.seen = text, text
  all(self, msg_set(self, f))
end
function Core:player_gone(id) self.peers[id], self.telling[id] = nil, nil end

return F
