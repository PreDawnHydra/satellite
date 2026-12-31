-- The pictures a save keeps: photos, printed photos, drawings. Each kind is a list, and things in the world name a picture by its
-- place in the list, so everybody needs the same list in the same order. The host puts new pictures in order. If two players add one
-- at the same moment, the later one moves to another place, together with the things that name it. Pure logic, tested offline.
--
-- world:
--   count(kind)   sum(kind, i) -> number, 0 = empty   get(kind, i) -> bytes   set(kind, i, bytes)      i counts from 0
--   users(kind, i) -> things that show it              move(things, i)         give those things another picture
--   mine(kind, i) -> may a change here be this player's doing (some pictures are written again and again, never quite the same)
local pack, unpack = string.pack, string.unpack
local M = { BEGIN = 103, CHUNK = 104, PLACED = 105, HELLO = 106 }
M.C = { PIECE = 16384, MAX = 8 * 1024 * 1024, AHEAD = 512, EVERY_MS = 400 }
local C = M.C
local NEW, CHANGE, SET = 1, 2, 3

local Core = {}
Core.__index = Core

-- kinds: { { name =, goes_with = number of the kind whose places it uses, or nil }, ... }     send(to, data): to = nil from a joined copy
function M.new(cfg)
  local self = setmetatable({ host = cfg.host, kinds = cfg.kinds, w = cfg.world, tx = cfg.send, log = cfg.log or function() end,
    base = {}, pending = {}, late = {}, out = {}, sent_at = {}, coming = {}, peers = {}, look = {}, stats = { sent = 0, got = 0, moved = 0 } }, Core)
  for k in ipairs(self.kinds) do
    self.base[k], self.pending[k], self.late[k], self.out[k], self.sent_at[k], self.look[k] = {}, {}, {}, {}, {}, 0
    for i = 0, self.w.count(k) - 1 do self.base[k][i + 1] = self.w.sum(k, i) end
  end
  if not self.host then
    local t = { pack("<B", M.HELLO) }
    for k in ipairs(self.kinds) do
      t[#t + 1] = pack("<I4", #self.base[k])
      for _, s in ipairs(self.base[k]) do t[#t + 1] = pack("<i8", s) end
    end
    self.tx(nil, table.concat(t))
  end
  return self
end

local function transfer(self, to, what, k, i, bytes)
  self.stats.sent = self.stats.sent + 1
  self.tx(to, pack("<BBBI4I4", M.BEGIN, k, what, i, #bytes))
  for pos = 1, #bytes, C.PIECE do self.tx(to, pack("<B", M.CHUNK) .. bytes:sub(pos, pos + C.PIECE - 1)) end
end
-- Joined copy: a change of an existing one. Until the host has it, whatever else it says about that one is older.
local function change(self, k, i, bytes)
  self.out[k][i] = (self.out[k][i] or 0) + 1
  transfer(self, nil, CHANGE, k, i, bytes)
end
local function tell(self, k, i, except)
  local bytes = self.w.get(k, i) or ""
  for p in pairs(self.peers) do if p ~= except then transfer(self, p, SET, k, i, bytes) end end
end
local function put(self, k, i, bytes)
  self.w.set(k, i, bytes)
  for n = #self.base[k], i - 1 do self.base[k][n + 1] = 0 end
  self.base[k][i + 1] = self.w.sum(k, i)
end

-- A picture that goes with one whose place is not settled yet.
local function waits(self, k, i)
  local with = self.kinds[k].goes_with
  return with and self.pending[with][i] ~= nil
end

local function check(self, k, i, now)
  local base, sum = self.base[k], self.w.sum(k, i)
  if not sum or sum == base[i + 1] or self.pending[k][i] or waits(self, k, i) then return end
  if not self.w.mine(k, i) then base[i + 1] = sum; return end
  if now - (self.sent_at[k][i] or -math.huge) < C.EVERY_MS then return end
  self.sent_at[k][i] = now
  base[i + 1] = sum
  if self.host then tell(self, k, i) else change(self, k, i, self.w.get(k, i)) end
end

-- What was added here since the last look. Also done before anything is received, so that nothing is written over it.
local function added(self)
  for k, kind in ipairs(self.kinds) do
    local base, n = self.base[k], self.w.count(k)
    for i = #base, n - 1 do
      base[i + 1] = self.w.sum(k, i)
      if self.host then if base[i + 1] ~= 0 or not kind.goes_with then tell(self, k, i) end
      elseif kind.goes_with then
        if waits(self, k, i) then base[i + 1] = 0         -- goes out once its place is known
        elseif base[i + 1] ~= 0 then change(self, k, i, self.w.get(k, i)) end
      else
        local bytes = self.w.get(k, i)
        self.pending[k][i] = { bytes = bytes, users = self.w.users(k, i) }
        transfer(self, nil, NEW, k, i, bytes)
      end
    end
  end
end

function Core:update(now)
  added(self)
  for k in ipairs(self.kinds) do
    local n = self.w.count(k)
    if n > 0 then self.look[k] = (self.look[k] + 1) % n; check(self, k, self.look[k], now) end
  end
end
-- Look at this one now: the player is working on it.
function Core:hurry(k, i, now) if i >= 0 and i < #self.base[k] then check(self, k, i, now) end end

-- Joined copy: the host has one of our pictures, a new one at place n.
local function placed(self, k, i, n)
  local p = self.pending[k][i]
  if not p then
    local left = (self.out[k][i] or 0) - 1
    self.out[k][i] = left > 0 and left or nil
    return
  end
  self.pending[k][i] = nil
  if n ~= i then
    self.stats.moved = self.stats.moved + 1
    if not self.pending[k][n] then put(self, k, n, p.bytes) else self.late[k][n] = p.bytes end
    self.w.move(p.users, n)
  end
  for j, kind in ipairs(self.kinds) do
    if kind.goes_with == k then
      local ours = i < self.w.count(j) and self.w.sum(j, i) ~= (self.base[j][i + 1] or 0) and self.w.get(j, i)
      if ours then
        if self.pending[k][n] then self.late[j][n] = ours else put(self, j, n, ours) end       -- there waits another one of ours
        change(self, j, n, ours)
      end
      if n ~= i or not ours then
        if self.late[j][i] or ours then put(self, j, i, self.late[j][i] or "") end
      end
      self.late[j][i] = nil
    end
  end
  if self.late[k][i] then put(self, k, i, self.late[k][i]); self.late[k][i] = nil end
end

local function arrived(self, from, c)
  local bytes = table.concat(c.parts)
  local k, i = c.kind, c.i
  self.stats.got = self.stats.got + 1
  if self.host then
    if c.what == NEW then
      local n = self.w.count(k)
      put(self, k, n, bytes)
      tell(self, k, n, from)
      self.tx(from, pack("<BBI4I4", M.PLACED, k, i, n))
    elseif c.what == CHANGE and i <= self.w.count(k) + C.AHEAD then
      put(self, k, i, bytes)
      tell(self, k, i, from)
      self.tx(from, pack("<BBI4I4", M.PLACED, k, i, i))
    end
  elseif c.what == SET and i <= self.w.count(k) + C.AHEAD then
    if waits(self, k, i) then self.late[k][i] = bytes
    elseif not self.out[k][i] then put(self, k, i, bytes) end               -- one of our own may wait at this place: it has its bytes with it
  end
end

function Core:receive(from, d, now)
  local ok, err = pcall(function()
    added(self)
    local kind = d:byte(1)
    local key = from or 0
    if kind == M.BEGIN then
      local _, k, what, i, size = unpack("<BBBI4I4", d)
      if not self.kinds[k] or size > C.MAX then self.coming[key] = nil; return end
      local c = { kind = k, what = what, i = i, size = size, got = 0, parts = {} }
      if size == 0 then return arrived(self, from, c) end
      self.coming[key] = c
    elseif kind == M.CHUNK then
      local c = self.coming[key]
      if not c then return end
      c.parts[#c.parts + 1] = d:sub(2)
      c.got = c.got + #d - 1
      if c.got < c.size then return end
      self.coming[key] = nil
      if c.got == c.size then arrived(self, from, c) end
    elseif kind == M.PLACED and not self.host then
      local _, k, i, n = unpack("<BBI4I4", d)
      if self.kinds[k] and n <= self.w.count(k) + C.AHEAD then placed(self, k, i, n) end
    elseif kind == M.HELLO and self.host then
      self.peers[from] = true
      local pos = 2
      for k in ipairs(self.kinds) do
        local n; n, pos = unpack("<I4", d, pos)
        local sums = {}
        for i = 1, math.min(n, (#d - pos + 1) // 8) do sums[i], pos = unpack("<i8", d, pos) end
        for i = 0, self.w.count(k) - 1 do
          if sums[i + 1] ~= self.w.sum(k, i) then transfer(self, from, SET, k, i, self.w.get(k, i)) end
        end
      end
    end
  end)
  if not ok then self.log("damaged picture message (%s)", tostring(err)) end
end
function Core:player_gone(from) self.peers[from], self.coming[from] = nil, nil end

return M
