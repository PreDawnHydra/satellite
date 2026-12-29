-- Who runs what on the stage (creatures, visitors, event actors, effects). Pure logic, tested offline; the game is
-- reached through `world`, the network through `send`.
--
--   * Every actor on the stage has one owner: the player whose game runs it. For everybody else it is a husk that
--     follows the owner's reports. What a player's own game starts is theirs at once; what the world itself starts
--     (always on the host's copy) goes to a living player picked by lot, the host being one among the others.
--   * An owner who dies or leaves hands creatures on to somebody living. Other things end with an owner who leaves.
--   * A creature is after its owner, so it changes owner when somebody else becomes the obvious one: clearly nearer for
--     a while, or the one who just hurt it. Helpers (`loyal`) and devices change only when another player tells them something or uses them.
--   * The host keeps the list, checks that reports come from the owner, and passes them on.
--
-- world:
--   spawn(class, husk, pose, bytes, scale) -> handle|nil   echo(class, pose, bytes, scale)   scale(h) -> {x, y, z}
--     find(class, name, pose) -> handle|nil   (something already there)
--   husk(h, on)   destroy(h)   pose(h) -> 9 numbers in a table|nil   set_pose(h, p)
--   export(h, full) -> bytes   apply(h, bytes)   call(h, fn, params, visitor)   visitor: another player did it   clear_leftovers()
--   set_flag(h, name, on)
local M = { NEW = 64, GONE = 65, STATE = 66, POSE = 67, OWNER = 68, CALL = 69, PART = 70, CUE = 71, READY = 72 }
local Core = {}
Core.__index = Core

local POSE = "<fffffffff"
local POSE_SIZE = string.packsize(POSE)
local STATE_MS, POSE_MS, DELAY_MS = 100, 50, 100
local QUIET_MS, QUIET_POSE_MS, QUIET_STATE_MS = 4000, 150, 400    -- nothing happened with it for a while
local STILL_MS = 1000                  -- something that does not move is still reported this often
local RELEASE_MS = 60000               -- level actors that have finished performing belong to everybody again
local CALLS_PER_SECOND = 20
-- Changing its mind (centimetres and milliseconds)
local NOTICE = 5000                    -- somebody farther away than this is not worth turning around for
local NEARER, NEARER_BY = 0.6, 300     -- how much nearer another player has to be
local FOR_MS, AGAIN_MS = 2500, 8000    -- for how long, and how soon after the last change
local ENGAGED = 400                    -- this close to its target it does not look around
local HURT_AFTER_MS, HURT_AGAIN_MS, GRUDGE_MS, GRUDGE_FAR = 700, 4000, 15000, 6000
local ATTACK = { "damage", "Damage", "playerHitWith", "kicked", "slice", "ignite", "thrown", "exploded" }
local MAX_ITEMS = 2000
M.MADE, M.STANDING, M.ECHO = 1, 2, 3   -- made while playing | there from the start | over at once and run by everybody

-- opts: host, me, world, send(to|nil, bytes, reliable), living() -> list of player numbers, random(n), serial, log
function M.new(opts)
  local c = setmetatable({ host = opts.host, me = opts.me, w = opts.world, send = opts.send, living = opts.living, place = opts.place or function() end, loyal = opts.loyal or function() return false end, device = opts.device or function() return false end,
    random = opts.random or math.random, log = opts.log or function() end, serial = opts.serial or 0,
    items = {}, by_h = {}, ended = {}, count = 0, next_pose = 0, next_state = 0, next_look = 0 }, Core)
  return c
end

local function pack_pose(p) return string.pack(POSE, table.unpack(p, 1, 9)) end
local function finite(v) return v == v and v > -1e9 and v < 1e9 end
local function read_pose(d, pos)
  local p = { string.unpack(POSE, d, pos) }
  for i = 1, 9 do if not finite(p[i]) then return nil end end
  return p, pos + POSE_SIZE
end

function M.new_message(o, bytes)
  return string.pack("<BI4BBBBI4s2s2", M.NEW, o.id, o.owner, o.epoch or 0, o.kind, o.pawn and 1 or 0, o.parent or 0, o.class, o.name) .. pack_pose(o.last) .. string.pack("<fff", table.unpack(o.scale or { 1, 1, 1 })) .. bytes
end
function M.read_new(d)
  local ok, _, id, owner, epoch, kind, pawn, parent, class, name, pos = pcall(string.unpack, "<BI4BBBBI4s2s2", d)
  if not ok or #d < pos + POSE_SIZE + 11 or kind < 1 or kind > 3 or not class:match("^/Game/[%w_/%-%.]+$") then return nil end
  local p, after = read_pose(d, pos)
  if not p then return nil end
  local scale = { string.unpack("<fff", d, after) }
  for i = 1, 3 do if not finite(scale[i]) then return nil end end
  after = after + 12
  return { id = id, owner = owner, epoch = epoch, kind = kind, pawn = pawn == 1, parent = parent ~= 0 and parent or nil, class = class, name = name, last = p, scale = scale, buf = {} }, d:sub(after)
end

-------------------------------------------------------------------------------------------------------------------
-- The list

local function distance(a, b) return b and math.sqrt((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2 + (a[3] - b[3]) ^ 2) or math.huge end

function Core:put(o)
  if not self.items[o.id] then self.count = self.count + 1 end
  self.items[o.id] = o
  if o.h then self.by_h[o.h] = o end
end
function Core:drop(o)
  if self.items[o.id] then self.count = self.count - 1 end
  self.items[o.id] = nil
  if o.h then self.by_h[o.h] = nil end
end

function Core:to_all(data, reliable, except)       -- host: everybody else; joined: the host, who passes it on
  if not self.host then return self.send(nil, data, reliable) end
  self.send("all", data, reliable, except)
end

function Core:pick()
  local list = self.living()
  if #list == 0 then return nil end
  return list[self.random(#list)]
end

-------------------------------------------------------------------------------------------------------------------
-- What this copy's game does

-- Something appeared here. from_world = started by the world itself rather than by a player: drawn by lot.
-- parent = the thing whose script made it: the two stay together (a body and the mind that moves it).
function Core:appeared(h, class, name, kind, pawn, from_world, now, parent)
  if self.by_h[h] or self.count >= MAX_ITEMS then return nil end
  local pose = self.w.pose(h)
  if not pose then return nil end
  self.serial = (self.serial + 1) & 0xFFFFFF
  local o = { id = self.me << 24 | self.serial, owner = self.me, kind = kind, pawn = pawn, class = class, name = name or "", last = pose, h = h, epoch = 0, buf = {}, busy = now or 0, parent = parent and parent.kind == M.MADE and parent.id or nil }
  o.scale = self.w.scale and self.w.scale(h) or nil
  if kind == M.ECHO then self:to_all(M.new_message(o, self.w.export(h, true) or ""), true); return nil end
  self:put(o)
  self:to_all(M.new_message(o, self.w.export(h, true) or ""), true)
  if self.host and from_world and not o.parent then
    -- somebody close by is the obvious one; otherwise anybody in the world, wherever they are
    local who, near = nil, NOTICE
    if pawn then for _, id in ipairs(self.living()) do local d = distance(pose, self.place(id)); if d < near then who, near = id, d end end end
    who = who or self:pick()
    if who and who ~= self.me then self:give(o, who) end
  end
  return o
end

function Core:gone(h)
  local o = self.by_h[h]
  if not o then return end
  o.h, self.by_h[h] = nil, nil
  if o.owner == self.me then
    self:drop(o)
    self.ended[o.id] = o.epoch                      -- a copy of it may still be on its way here
    self:to_all(string.pack("<BI4", M.GONE, o.id), true)
  end                                               -- a husk that vanished by itself is put back by the next update
end

-- A player touched a husk here: the owner's game decides what comes of it.
function Core:touched(h, fn, params, now)
  local o = self.by_h[h]
  if not o or o.owner == self.me then return end
  if now - (o.calls_at or -1e9) >= 1000 then o.calls_at, o.calls = now, 0 end
  o.calls = o.calls + 1
  if o.calls > CALLS_PER_SECOND then return end
  local data = M.call_message(o.id, self.me, fn, params)
  if not self.host then return self.send(nil, data, true) end
  local who = self:noticed(o, self.me, fn, now)
  if who == self.me then if o.h then self.w.call(o.h, fn, params) end else self.send(who, data, true) end
end
-- by: the player who did it. fn = "set <field>" with "1" or "0": a switch on it was turned there.
function M.call_message(id, by, fn, params) return string.pack("<BI4Bs2s2", M.CALL, id, by, fn, params) end
function Core:called(o, by, fn, params)
  if not o.h then return end
  local flag = fn:match("^set (%w+)$")
  if flag then return self.w.set_flag(o.h, flag, params == "1") end
  self.w.call(o.h, fn, params, by ~= self.me)
end

-------------------------------------------------------------------------------------------------------------------
-- Changing hands

-- Things the level itself placed are part of it: they cannot be made anew, so they stay with whoever has them.
function M.movable(o) return o.kind == M.MADE or o.pawn and (o.name:find("^key ") or o.name:find("_C_%d+$")) ~= nil end

local function become(self, o, owner, pose)
  local mine, was = owner == self.me, o.owner == self.me
  o.owner, o.last, o.buf, o.busy, o.t, o.told = owner, pose or o.last, {}, nil, nil, nil
  if mine == was then return end
  if not o.h then return end
  if M.movable(o) and mine then
    -- a script that was switched off cannot pick up its thread: it starts afresh where the husk stood
    local bytes, h = self.w.export(o.h, true), o.h
    local record = self.w.record and self.w.record(h)
    self.by_h[h] = nil; o.h = nil
    self.w.destroy(h)
    o.h = self.w.spawn(o.class, false, o.last, bytes, o.scale)
    if o.h then self.by_h[o.h] = o; if record then self.w.restore(o.h, record) end end
  else
    self.w.husk(o.h, not mine)
  end
end

local function each(self)                           -- in a fixed order, so that a run can be repeated
  local t = {}
  for _, o in pairs(self.items) do t[#t + 1] = o end
  table.sort(t, function(a, b) return a.id < b.id end)
  return ipairs(t)
end

-- Host: whatever this one made goes with it; the next owner's script makes its own.
function Core:end_children(o)
  if o.kind ~= M.MADE then return end
  for _, c in each(self) do
    if c.parent == o.id and self.items[c.id] then
      self:end_children(c)
      self:drop(c)
      self:to_all(string.pack("<BI4", M.GONE, c.id), true)
      if c.h then self.w.destroy(c.h) end
    end
  end
end

function Core:give(o, who)                          -- host
  if o.owner == who then return end
  self:end_children(o)
  local pose = o.owner == self.me and o.h and self.w.pose(o.h) or o.last
  o.epoch = (o.epoch + 1) & 0xFF                     -- so that late reports from the owner before are told apart
  self:to_all(string.pack("<BI4BB", M.OWNER, o.id, who, o.epoch) .. pack_pose(pose), true)
  become(self, o, who, pose)
end

local function is_attack(fn) for _, w in ipairs(ATTACK) do if fn:find(w, 1, true) then return true end end return false end

local function top_of(self, o)
  while o.parent and self.items[o.parent] do o = self.items[o.parent] end
  return o
end

-- Host: `who` did something to it. Returns the player whose game should deal with it.
function Core:noticed(o, who, fn, now)
  if o.owner == who then return who end
  if self.device(o.class) or self.loyal(o.class) and M.movable(top_of(self, o)) then self:give(top_of(self, o), who); return who end
  local top = top_of(self, o)
  if is_attack(fn) and M.movable(top) and (o.pawn or top.pawn) and now - (top.turned or -1e9) >= HURT_AGAIN_MS then
    top.hurt_by, top.hurt_at = who, now                       -- a moment later, so that the blow itself still lands
  end
  return o.owner
end


-- Host, twice a second: is every creature still after the right player?
function Core:look_around(now)
  local alive, lively = {}, {}
  for _, id in ipairs(self.living()) do alive[id] = self.place(id) or nil end
  for _, o in each(self) do if o.pawn then lively[top_of(self, o)] = o end end
  for _, o in each(self) do
    local body = lively[o]
    if body and M.movable(o) and not self.loyal(o.class) and not self.loyal(body.class) then
      local at = body.owner == self.me and body.h and self.w.pose(body.h) or body.last
      local to_target = distance(at, alive[o.owner])
      local best, near = nil, math.huge
      for id, p in pairs(alive) do
        local d = distance(at, p)
        if id ~= o.owner and (d < near or d == near and id < best) then best, near = id, d end
      end
      local since, turn = now - (o.turned or -1e9), nil
      if o.hurt_by and now - o.hurt_at >= HURT_AFTER_MS then
        if alive[o.hurt_by] and o.hurt_by ~= o.owner then turn, o.grudge = o.hurt_by, now + GRUDGE_MS end
        o.hurt_by = nil
      elseif best and not alive[o.owner] then turn = best
      elseif o.grudge and now < o.grudge and to_target < GRUDGE_FAR then o.nearer = nil
      elseif best and near < NOTICE and near < to_target * NEARER and to_target - near > NEARER_BY and to_target > ENGAGED then
        if o.nearer ~= best then o.nearer, o.nearer_at = best, now end
        if now - o.nearer_at >= FOR_MS and since >= AGAIN_MS then turn = best end
      else o.nearer = nil end
      if turn then
        o.turned, o.nearer = now, nil
        self:give(o, turn)
      end
    end
  end
end

-- Host: this player is out. left = gone from the game, otherwise only dead.
function Core:player_out(who, left)
  if not self.host then return end
  local lively = {}                                 -- those that are, or are moved by, a creature
  for _, o in each(self) do
    if o.pawn then lively[top_of(self, o).id] = true end
  end
  for _, o in each(self) do
    if o.owner == who and self.items[o.id] and not (o.parent and self.items[o.parent]) then
      if lively[o.id] and (M.movable(o) or left) then
        local next_one, near = nil, math.huge           -- the nearest of the living
        for _, id in ipairs(self.living()) do
          local d = distance(o.last, self.place(id))
          if id ~= who and (d < near or not next_one) then next_one, near = id, d end
        end
        if next_one or left then self:give(o, next_one or self.me) end
      elseif left then
        self:end_children(o)
        if o.kind == M.STANDING then self:give(o, self.me)
        else
          self:drop(o)
          self:to_all(string.pack("<BI4", M.GONE, o.id), true)
          if o.h then self.w.destroy(o.h) end
        end
      end
    end
  end
end

-------------------------------------------------------------------------------------------------------------------
-- Messages. from = player number at the host, nil on a joined copy.

function Core:enter(o, bytes)
  local husk = o.owner ~= self.me                   -- it can already have been handed to this very player
  if o.kind == M.STANDING then
    o.h = self.w.find(o.class, o.name, o.last)
    if o.h then self.w.husk(o.h, husk); if husk then self.w.apply(o.h, bytes) end end
  end
  if not o.h then o.h = self.w.spawn(o.class, husk, o.last, bytes, o.scale); if o.h and husk then self.w.apply(o.h, bytes) end end
  self:put(o)
end

function Core:receive(from, d, now)
  local kind = d:byte(1)
  if kind == M.NEW then
    local o, bytes = M.read_new(d)
    if not o or self.count >= MAX_ITEMS then return end
    if self.host and (o.owner ~= from or o.id >> 24 ~= from or self.items[o.id]) then return end
    if self.host and o.parent and not (self.items[o.parent] and self.items[o.parent].owner == from) then
      return self.send(from, string.pack("<BI4", M.GONE, o.id), true)          -- its maker was handed on meanwhile
    end
    if o.kind == M.ECHO then
      self.w.echo(o.class, o.last, bytes, o.scale)
      if self.host then self:to_all(d, true, from) end
      return
    end
    if self.items[o.id] or self.ended[o.id] and self.ended[o.id] >= o.epoch then return end
    if o.owner == self.me and o.epoch == 0 then return end
    self:enter(o, bytes)
    if self.host then self:to_all(d, true, from) end
  elseif kind == M.READY then
    if self.host then self:tell(from) end
  elseif kind == M.POSE then
    local out, pos = {}, 6
    local t = #d >= 5 and string.unpack("<I4", d, 2)
    while t and pos + 5 + POSE_SIZE - 1 <= #d do
      local o = self.items[(string.unpack("<I4", d, pos))]
      local p = read_pose(d, pos + 5)
      if o and p and o.epoch == d:byte(pos + 4) and o.owner ~= self.me and (not self.host or o.owner == from) and (not o.t or ((t - o.t) & 0xFFFFFFFF) < 0x80000000) then
        o.t, o.last = t, p
        o.buf[#o.buf + 1] = { at = now, p = p }
        if #o.buf > 12 then table.remove(o.buf, 1) end
        out[#out + 1] = d:sub(pos, pos + 5 + POSE_SIZE - 1)
      end
      pos = pos + 5 + POSE_SIZE
    end
    if self.host and #out > 0 then self:to_all(d:sub(1, 5) .. table.concat(out), false, from) end
  else
    if #d < 5 then return end
    local o = self.items[(string.unpack("<I4", d, 2))]
    if not o then
      -- ended here just as the host handed it to somebody: it lives on there, so ask what it is
      if kind == M.OWNER and not self.host then self.send(nil, string.char(M.READY), true) end
      return
    end
    if kind == M.CALL then
      local ok, _, _, by, fn, params = pcall(string.unpack, "<BI4Bs2s2", d)
      if not ok or not fn:match("^[%w_ ]+$") then return end
      if self.host then by = from end
      local who = self.host and self:noticed(o, from, fn, now) or o.owner
      if who == self.me then self:called(o, by, fn, params)
      elseif self.host then self.send(who, M.call_message(o.id, by, fn, params), true) end
      return
    end
    if kind == M.OWNER then
      local p = not self.host and #d >= 7 + POSE_SIZE and read_pose(d, 8)
      if p then o.epoch = d:byte(7); become(self, o, d:byte(6), p) end
      return
    end
    if self.host and o.owner ~= from then return end                              -- not theirs to report on (any more)
    if o.owner == self.me and (self.host or kind ~= M.GONE) then return end       -- the host may end what is ours
    if kind == M.STATE then
      if o.h then self.w.apply(o.h, d:sub(6)) end
    elseif kind == M.GONE then
      local released = #d >= 6 and d:byte(6) == 1
      self:drop(o)
      if o.h then if released then self.w.husk(o.h, false) else self.w.destroy(o.h) end end
    else return end
    if self.host then self:to_all(d, true, from) end
  end
end

-- Host: everything on the stage, for one player who just arrived.
function Core:tell(who)
  for _, o in each(self) do
    if o.h then
      if o.owner == self.me then o.last = self.w.pose(o.h) or o.last end
      self.send(who, M.new_message(o, self.w.export(o.h, true) or ""), true)
    end
  end
  self.send(who, string.char(M.READY), true)
end

-------------------------------------------------------------------------------------------------------------------

local function between(a, b, t)
  local p = {}
  for i = 1, 9 do
    local d = b[i] - a[i]
    if i >= 4 and i <= 6 then d = (d + 180) % 360 - 180 end
    p[i] = a[i] + d * t
  end
  return p
end
function M.sample(buf, at)
  local n = #buf
  if n == 0 then return nil end
  if at <= buf[1].at then return buf[1].p end
  for i = n - 1, 1, -1 do
    if at >= buf[i].at then
      if at >= buf[i + 1].at then break end
      return between(buf[i].p, buf[i + 1].p, (at - buf[i].at) / (buf[i + 1].at - buf[i].at))
    end
  end
  return buf[n].p
end

function Core:update(now)
  if self.host and now >= self.next_look then self.next_look = now + 500; self:look_around(now) end
  local poses
  local pose_time, state_time = now >= self.next_pose, now >= self.next_state
  if pose_time then self.next_pose, poses = now + POSE_MS, {} end
  if state_time then self.next_state = now + STATE_MS end
  for _, o in pairs(self.items) do
    if o.owner == self.me then
      if o.h and pose_time and (now - (o.busy or now) < QUIET_MS or now - (o.told_at or 0) >= QUIET_POSE_MS) then
        local p = self.w.pose(o.h)
        if p then
          local moved = not o.told
          for i = 1, 9 do if not moved and math.abs(p[i] - o.told[i]) > 0.02 then moved = true end end
          if moved then o.busy = now end
          if moved or now - (o.told_at or 0) >= STILL_MS then
            o.told, o.told_at, o.last = p, now, p
            poses[#poses + 1] = string.pack("<I4B", o.id, o.epoch) .. pack_pose(p)
          end
        end
      end
      if o.h and now >= (o.look_at or 0) then
        -- each has its own turn, so that they do not all come in the same frame; quiet ones have it less often
        o.look_at = now + (now - (o.busy or now) < QUIET_MS and STATE_MS or QUIET_STATE_MS) + (o.look_at and 0 or o.id % 10 * 10)
        local bytes = self.w.export(o.h, false)
        if bytes and #bytes > 0 then o.busy = now; self:to_all(string.pack("<BI4", M.STATE, o.id) .. bytes, true) end
      end
      o.busy = o.busy or now
    else
      if not o.h and not o.lost and (o.pawn or o.kind == M.STANDING) then                   -- the husk went away without its owner saying so
        o.lost = true
        self.log("stage: %s had to be put back", o.class)
        o.h = self.w.spawn(o.class, true, o.last, "", o.scale)
        if o.h then self.by_h[o.h] = o end
      end
      local p = o.h and M.sample(o.buf, now - DELAY_MS)
      if p and p ~= o.shown then o.shown = p; self.w.set_pose(o.h, p) end
    end
  end
  if poses then
    for i = 1, #poses, 25 do
      self:to_all(string.pack("<BI4", M.POSE, now & 0xFFFFFFFF) .. table.concat(poses, "", i, math.min(i + 24, #poses)), false)
    end
  end
  if state_time then
    for _, o in each(self) do
      if o.owner == self.me and o.release and now - (o.busy or now) > RELEASE_MS then
        self:drop(o)
        self:to_all(string.pack("<BI4B", M.GONE, o.id, 1), true)
      end
    end
  end
end

return M
