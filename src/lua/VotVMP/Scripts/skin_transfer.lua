-- Handing skin packs from one player to another. Pure logic, tested offline; files and network are given in.
--   A pack is offered by name, size and SHA-256. It is sent in pieces, never more than WINDOW bytes ahead of what the
--   other side has confirmed, so a download does not hold up the game. Everything is checked at the end: size, hash,
--   and that it is nothing but a skin (pak_index.lua). The host passes pieces on between players who have a pack and
--   those who want it, without keeping it.
local M = { HAVE = 80, GET = 81, DATA = 82, ACK = 83, STOP = 84, ASK = 85 }
local PIECE, WINDOW = 16000, 512 * 1024
local MAX_PACK = 64 * 1024 * 1024
local QUIET_MS = 20000
M.MAX_PACK = MAX_PACK

local function name_ok(n) return #n >= 1 and #n <= 48 and n:match("^[%w_%-]+$") ~= nil end
M.name_ok = name_ok

-- list = { { id =, name =, hash = 64 hex digits or "", size = } }
function M.have(list)
  local t = { string.pack("<BB", M.HAVE, #list) }
  for _, s in ipairs(list) do t[#t + 1] = string.pack("<Bs1s1I4", s.id, s.name, s.hash, s.size) end
  return table.concat(t)
end
function M.read_have(d)
  local ok, r = pcall(function()
    local _, n, pos = string.unpack("<BB", d)
    local t = {}
    for i = 1, n do
      local s = {}
      s.id, s.name, s.hash, s.size, pos = string.unpack("<Bs1s1I4", d, pos)
      if s.name ~= "" and not name_ok(s.name) or s.hash ~= "" and not s.hash:match("^%x+$") or #s.hash ~= 0 and #s.hash ~= 64 or s.size > MAX_PACK then error("entry") end
      t[i] = s
    end
    return t
  end)
  return ok and r or nil
end

local Core = {}
Core.__index = Core
-- opts: send(to, data)   to = nil: the host (on a joined copy) / a peer (on the host)
--       file(name) -> { size =, read(offset, n) } | nil     owner(name) -> peer who has it | nil  (host)
--       done(name, bytes | nil, why)    progress(name, got, size)
function M.new(opts) return setmetatable({ o = opts, serial = 0, out = {}, inn = {}, relay = {} }, Core) end

local function key(peer, token) return tostring(peer) .. "/" .. token end

-- Ask for a pack. want = { name =, hash =, size = }
function Core:fetch(peer, want, now)
  self.serial = self.serial + 1
  local t = { name = want.name, hash = want.hash, size = want.size, got = 0, acked = 0, parts = {}, peer = peer, token = self.serial, at = now }
  self.inn[key(peer, t.token)] = t
  self.o.send(peer, string.pack("<BI4s1", M.GET, t.token, want.name))
end
function Core:busy() return next(self.inn) ~= nil end
function Core:cancel()
  for k, t in pairs(self.inn) do self.o.send(t.peer, string.pack("<BI4s1", M.STOP, t.token, "")); self.inn[k] = nil end
end

local function pump(self, k, s)
  while s.pos < s.file.size and s.pos - s.acked < WINDOW do
    local d = s.file.read(s.pos, math.min(PIECE, s.file.size - s.pos))
    if not d or #d == 0 then self.out[k] = nil; self.o.send(s.peer, string.pack("<BI4s1", M.STOP, s.token, "could not read the file")); return end
    self.o.send(s.peer, string.pack("<BI4I4", M.DATA, s.token, s.pos) .. d)
    s.pos = s.pos + #d
  end
end
local function finish(self, k, t, bytes, why) self.inn[k] = nil; self.o.done(t.name, bytes, why, t) end

function Core:receive(peer, d, now)
  local kind = d:byte(1)
  if #d < 5 then return end
  local token = string.unpack("<I4", d, 2)
  local k = key(peer, token)
  if kind == M.GET then
    local ok, name = pcall(string.unpack, "<s1", d, 6)
    if not ok or not name_ok(name) then return end
    local f = self.o.file(name)
    if f then
      local s = { file = f, pos = 0, acked = 0, peer = peer, token = token, at = now }
      self.out[k] = s
      return pump(self, k, s)
    end
    local owner = self.o.owner and self.o.owner(name)
    if not owner or owner == peer then return self.o.send(peer, string.pack("<BI4s1", M.STOP, token, "file unavailable")) end
    self.serial = self.serial + 1
    local a, b = { peer = peer, token = token, at = now }, { peer = owner, token = self.serial, at = now }
    self.relay[key(owner, b.token)], self.relay[k] = a, b
    return self.o.send(owner, string.pack("<BI4s1", M.GET, b.token, name))
  end
  local r = self.relay[k]
  if r then                                        -- somebody else's: pass it on under the number they know it by
    r.at = now
    self.o.send(r.peer, d:sub(1, 1) .. string.pack("<I4", r.token) .. d:sub(6))
    if kind == M.STOP then self.relay[k], self.relay[key(r.peer, r.token)] = nil, nil end
    return
  end
  if kind == M.DATA then
    local t = self.inn[k]
    if not t or #d < 10 then return end
    local at = string.unpack("<I4", d, 6)
    local bytes = d:sub(10)
    if at ~= t.got or t.got + #bytes > t.size then self.o.send(peer, string.pack("<BI4s1", M.STOP, token, "")); return finish(self, k, t, nil, "file corrupted") end
    t.parts[#t.parts + 1], t.got, t.at = bytes, t.got + #bytes, now
    if self.o.progress then self.o.progress(t.name, t.got, t.size) end
    if t.got - t.acked >= WINDOW // 4 or t.got == t.size then t.acked = t.got; self.o.send(peer, string.pack("<BI4I4", M.ACK, token, t.got)) end
    if t.got == t.size then finish(self, k, t, table.concat(t.parts)) end
  elseif kind == M.ACK then
    local s = self.out[k]
    if not s or #d < 9 then return end
    local got = string.unpack("<I4", d, 6)
    if got > s.pos or got < s.acked then return end
    s.acked, s.at = got, now
    if got == s.file.size then self.out[k] = nil else pump(self, k, s) end
  elseif kind == M.STOP then
    self.out[k] = nil
    local t = self.inn[k]
    if t then local ok, why = pcall(string.unpack, "<s1", d, 6); finish(self, k, t, nil, ok and why ~= "" and why or "transfer canceled") end
  end
end

function Core:gone(peer)
  for k, s in pairs(self.out) do if s.peer == peer then self.out[k] = nil end end
  for k, t in pairs(self.inn) do if t.peer == peer then finish(self, k, t, nil, "connection lost") end end
  for k, r in pairs(self.relay) do
    if r.peer == peer then
      local other = self.relay[key(r.peer, r.token)]
      self.relay[k], self.relay[key(r.peer, r.token)] = nil, nil
      if other then self.o.send(other.peer, string.pack("<BI4s1", M.STOP, other.token, "the sending player left")) end
    end
  end
end
function Core:update(now)
  for k, t in pairs(self.inn) do if now - t.at > QUIET_MS then self.o.send(t.peer, string.pack("<BI4s1", M.STOP, t.token, "")); finish(self, k, t, nil, "nothing arrived for a while") end end
  for k, s in pairs(self.out) do if now - s.at > QUIET_MS then self.out[k] = nil end end
  for k, r in pairs(self.relay) do if now - r.at > 2 * QUIET_MS then self.relay[k] = nil end end
end
return M
