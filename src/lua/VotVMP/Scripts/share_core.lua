-- Values that belong to everybody: money, mail, orders, upgrades, tasks, collected signals and so on. Pure logic,
-- tested offline.
--
-- Every copy's game changes its own values as always. What changed is noticed and sent as a change, never as the new
-- whole ("30 more", not "367"), so two players doing something in the same moment both count. The host puts all
-- changes in one order; everybody applies them in that order on top of the same start, and a joined player's own
-- changes that are still on their way are kept on top until the host has confirmed them.
--
-- Kinds of field:   sum    numbers that go up and down (also inside a record)
--                   value  the newest wins (inside a record: per field)
--                   list   things added and removed; order kept
--                   host   only the host's changes count
-- world: get(name) -> list of entries | nil    set(name, entries) -> entries as they read back    refresh(name, added, removed)
-- Used twice, with their own message numbers (opts.base): once for what is the same wherever a player is, and once for what
-- belongs to the level (features/share.lua).
local M = { OP = 73, FULL = 74, ASK = 75, LEVEL = 96 }
local Core = {}
Core.__index = Core
local US = "\31"
local ROUND_MS = 300
local TWICE_MS = 10000                     -- the same thing added by two copies within this time is one thing

function M.new(opts)
  local c = setmetatable({ shift = (opts.base or M.OP) - M.OP, host = opts.host, me = opts.me, w = opts.world, send = opts.send, fields = opts.fields, log = opts.log or function() end,
    base = {}, last = {}, pending = {}, seq = 0, next_look = 0, at = 0, ready = opts.host, recent = {} }, Core)
  if c.host then for i, f in ipairs(c.fields) do local v = c.w.get(f.name); if v then v = c.w.set(f.name, v); c.base[i], c.last[i] = v, v end end end
  return c
end

local function copy(t) return table.move(t, 1, #t, 1, {}) end
local function same(a, b) if #a ~= #b then return false end for i = 1, #a do if a[i] ~= b[i] then return false end end return true end
local function split(e) local k, v = e:match("^([%w_ ]+)=(.*)$"); if k then return k, v end return "", e end
local function number(s) if s and s:match("^%-?%d+%.?%d*$") then return tonumber(s) end end
local function text(n) if n == math.floor(n) and math.abs(n) < 1e15 then return string.format("%d", n) end return string.format("%.6f", n) end

-- What happened between two states of a field, as a list of steps.
function M.diff(kind, old, new)
  local steps = {}
  if kind == "list" then
    local a, b = 1, 0
    while a <= #old and a <= #new and old[a] == new[a] do a = a + 1 end
    while b < #old - a + 1 and b < #new - a + 1 and old[#old - b] == new[#new - b] do b = b + 1 end
    for i = #old - b, a, -1 do steps[#steps + 1] = { "-", i, old[i] } end
    for i = a, #new - b do steps[#steps + 1] = { "+", i, new[i] } end
  else
    local was = {}
    for _, e in ipairs(old) do local k, v = split(e); was[k] = v end
    for _, e in ipairs(new) do
      local k, v = split(e)
      if was[k] ~= v then
        local a, b = number(was[k]), number(v)
        if kind == "sum" and a and b then steps[#steps + 1] = { "#", 0, k .. "=" .. string.format("%.6f", b - a) }
        else steps[#steps + 1] = { "=", 0, k .. "=" .. v } end
      end
    end
  end
  return steps
end

function M.apply(state, steps)
  local s = copy(state)
  for _, st in ipairs(steps) do
    local op, i, e = st[1], st[2], st[3]
    if op == "+" then table.insert(s, math.max(1, math.min(i, #s + 1)), e)
    elseif op == "-" then
      if s[i] ~= e then i = nil; for j = 1, #s do if s[j] == e then i = j break end end end
      if i then table.remove(s, i) end
    else
      local k, v = e:match("^([%w_ ]*)=(.*)$")                    -- the name is empty for a plain value
      for j = 1, k and #s or 0 do
        local key, old = split(s[j])
        if key == k then
          if op == "#" then local a, d = number(old), number(v); if a and d then v = text(a + d) else v = old end end
          s[j] = k == "" and v or k .. "=" .. v
          break
        end
      end
    end
  end
  return s
end

local OPS = { ["+"] = 1, ["-"] = 2, ["="] = 3, ["#"] = 4 }
local NAMES = { "+", "-", "=", "#" }
function M.op_message(field, from, seq, steps, shift)
  local t = { string.pack("<BBBI4I2", M.OP + (shift or 0), field, from, seq, #steps) }
  for _, s in ipairs(steps) do t[#t + 1] = string.pack("<BI4s4", OPS[s[1]], s[2], s[3]) end
  return table.concat(t)
end
function M.read_op(d)
  local ok, r = pcall(function()
    local _, field, from, seq, n, pos = string.unpack("<BBBI4I2", d)
    local steps = {}
    for i = 1, n do
      local op, at, e
      op, at, e, pos = string.unpack("<BI4s4", d, pos)
      if e:find(US, 1, true) then error("separator inside") end
      steps[i] = { assert(NAMES[op]), at, e }
    end
    return { field = field, from = from, seq = seq, steps = steps }
  end)
  return ok and r or nil
end
function M.full_message(field, entries, shift)
  local t = { string.pack("<BBI4", M.FULL + (shift or 0), field, #entries) }
  for _, e in ipairs(entries) do t[#t + 1] = string.pack("<s4", e) end
  return table.concat(t)
end
function M.read_full(d)
  local ok, field, entries = pcall(function()
    local _, f, n, pos = string.unpack("<BBI4", d)
    local t = {}
    for i = 1, n do t[i], pos = string.unpack("<s4", d, pos) end
    return f, t
  end)
  if ok then return field, entries end
end

-- Notices what this copy's own game changed.
function Core:look(i)
  local f = self.fields[i]
  local now = self.last[i] and self.w.get(f.name)
  if not now or same(now, self.last[i]) then return end
  if f.kind == "host" and not self.host then                       -- not this copy's to change
    self.last[i] = self.w.set(f.name, self.base[i])
    return
  end
  now = self.w.set(f.name, now)                                    -- in the form it reads back in, the same on every copy
  local steps = M.diff(f.kind == "host" and "value" or f.kind, self.last[i], now)
  self.last[i] = now
  if #steps == 0 then return end
  self.seq = self.seq + 1
  if self.host then
    self.base[i] = M.apply(self.base[i], steps)
    self:remember(i, steps, self.me)
    self.send("all", M.op_message(i, self.me, self.seq, steps, self.shift))
  else
    local p = self.pending[i] or {}
    self.pending[i] = p
    p[#p + 1] = { seq = self.seq, steps = steps }
    self.send(nil, M.op_message(i, self.me, self.seq, steps, self.shift))
  end
end

function Core:show(i, added, removed)
  local f = self.fields[i]
  local want = self.base[i]
  for _, p in ipairs(self.pending[i] or {}) do want = M.apply(want, p.steps) end
  if self.last[i] and same(want, self.last[i]) then return end
  self.last[i] = self.w.set(f.name, want)
  if self.w.refresh then self.w.refresh(f.name, added, removed) end
end

-- Host: things added lately, to tell one mail arriving on two copies from two mails.
function Core:remember(i, steps, from)
  local r = self.recent[i] or {}
  self.recent[i] = r
  for _, s in ipairs(steps) do if s[1] == "+" then r[#r + 1] = { e = s[3], at = self.at, from = from, met = {} } end end
  while #r > 0 and (self.at - r[1].at > TWICE_MS or #r > 200) do table.remove(r, 1) end
end
function Core:first_time(i, e, from)
  for _, r in ipairs(self.recent[i] or {}) do if r.e == e and r.from ~= from and not r.met[from] and self.at - r.at <= TWICE_MS then r.met[from] = true; return false end end
  return true
end

function Core:receive(from, d, now)
  self.at = now or self.at
  local kind = d:byte(1) - self.shift
  if kind == M.ASK then
    if self.host then
      for i in ipairs(self.fields) do if self.base[i] then self:look(i); self.send(from, M.full_message(i, self.base[i], self.shift)) end end
      self.send(from, string.char(M.ASK + self.shift))
    end
  elseif kind == M.FULL then
    local i, entries = M.read_full(d)
    if self.host or not i or not self.fields[i] or not self.w.get(self.fields[i].name) then return end
    self.base[i], self.pending[i] = entries, nil
    self.last[i] = self.last[i] or self.w.get(self.fields[i].name)
    self:show(i)
  elseif kind == M.OP then
    local op = M.read_op(d)
    local f = op and self.fields[op.field]
    local i = op and op.field
    if not f or not self.base[i] then return end
    self:look(i)                                                   -- own news first, so that it is not overwritten
    if self.host then
      if f.kind == "host" then return end
      local steps = {}
      for _, s in ipairs(op.steps) do if s[1] ~= "+" or f.twice or self:first_time(i, s[3], from) then steps[#steps + 1] = s end end
      self:remember(i, steps, from)
      self.base[i] = M.apply(self.base[i], steps)
      self.send("all", M.op_message(i, from, op.seq, steps, self.shift))
      op.steps = steps
    else
      self.base[i] = M.apply(self.base[i], op.steps)
      if op.from == self.me then
        local p = self.pending[i]
        while p and p[1] and p[1].seq <= op.seq do table.remove(p, 1) end
      end
    end
    self:show(i)
    if self.w.happened then self.w.happened(f.name, op.steps, self.host and from or op.from) end
  end
end

-- Host: another level was loaded, and the values with it as they were when it was last saved. The list here is newer.
function Core:renew()
  for i, f in ipairs(self.fields) do
    if self.base[i] then
      if self.w.get(f.name) then self.last[i] = self.w.set(f.name, self.base[i]); if self.w.refresh then self.w.refresh(f.name) end end
    else
      local v = self.w.get(f.name)
      if v then v = self.w.set(f.name, v); self.base[i], self.last[i] = v, v end
    end
  end
end

function Core:update(now)
  self.at = now
  if now < self.next_look then return end
  -- everything has its turn within ROUND_MS, a little per frame
  local dt = math.max(1, math.min(ROUND_MS, now - (self.looked_at or now)))
  self.looked_at = now
  self.due = math.min(#self.fields, (self.due or 0) + #self.fields * dt / ROUND_MS)
  while self.due >= 1 do
    self.due = self.due - 1
    self.turn = (self.turn or 0) % #self.fields + 1
    self:look(self.turn)
  end
end
return M
