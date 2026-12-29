-- Offline tests for the object sync: several copies of a small simulated world, joined by a bad network.
-- The world has its own crude physics on every copy (with different numerical noise on each, like real machines),
-- so nothing agrees by accident. After every scenario the copies are compared object by object.
local ROOT = arg[1]
package.path = ROOT .. "/src/lua/VotVMP/Scripts/?.lua;" .. package.path
local Core = require("object_core")
local Pose = require("pose")
local O = require("object_proto")
local failed, passed = 0, 0
local ONLY = os.getenv("ONLY")                  -- run only the tests whose name contains this
local function test(name, fn)
  if ONLY and not name:find(ONLY, 1, true) then return end
  local ok, err = xpcall(fn, debug.traceback)
  if ok then passed = passed + 1; print("ok    " .. name) else failed = failed + 1; print("FAIL  " .. name .. "\n" .. err) end
end
local rnd = math.random
local Box = require("contents")

---------------------------------------------------------------------------------------------------------------
-- One copy's world

local World = {}
World.__index = World
local HALF, RADIUS = 20, 40                      -- object half height, contact distance
function World.new(noise)
  return setmetatable({ o = {}, n = 0, ev = {}, seen = {}, noise = noise or 0, pl = nil, inv = {}, grab = nil, contact = 0, jumps = 0, maxstep = 0 }, World)
end
function World:make(class, key, p, quiet)
  self.n = self.n + 1
  local h = self.n
  self.o[h] = { class = class, key = key, p = { table.unpack(p) }, v = { 0, 0, 0 }, sim = true, awake = true }
  self.seen[h] = { table.unpack(p) }
  if class == "crate" then self.o[h].items = {} end
  if not quiet then self.ev[#self.ev + 1] = { kind = "new", h = h } end
  return h
end
-- crates hold items: { key =, class = }
local ITEM = '(key_64_0A="%s",class="%s")'
function World:box(h)
  local a = self.o[h]
  if not a or not a.items then return nil end
  local t = {}
  for i, it in ipairs(a.items) do t[i] = ITEM:format(it.key, it.class) end
  return #t == 0 and "()" or "(obj_11_0A=(" .. table.concat(t, ",") .. "))"
end
function World:set_box(h, items)
  local a = self.o[h]; a.items = {}
  for i, it in ipairs(items) do local k, c = it.text:match('"([^"]*)",class="([^"]*)"'); a.items[i] = { key = k, class = c } end
end
local function to_items(items)
  local t = {}
  for i, it in ipairs(items) do local k, c = it.text:match('"([^"]*)",class="([^"]*)"'); t[i] = { key = k, class = c } end
  return t
end
function World:carried_box(key)
  for _, it in ipairs(self.inv) do if it.items and it.key:lower() == key:lower() then
    local t = {}
    for i, x in ipairs(it.items) do t[i] = { key = x.key:lower(), text = ITEM:format(x.key, x.class) } end
    return t
  end end
end
function World:set_carried_box(key, items)
  for _, it in ipairs(self.inv) do if it.items and it.key:lower() == key:lower() then it.items = to_items(items) end end
end
function World:unpack_item(text)
  local k, c = text:match('"([^"]*)",class="([^"]*)"')
  local p = self.pl or { 0, 0, 0 }
  return self:make(c, k, { p[1], p[2], 90, 0, 0, 0 }, true)
end
function World:put(h, crate)                       -- a loose thing into a crate
  local a, b = self.o[h], self.o[crate]
  if not a or not b or a.items or not a.sim or a.follow then return end
  table.insert(b.items, 1, { key = a.key, class = a.class })
  self:kill(h)
end
function World:unpack(crate, to_bag)               -- something out of a crate, into the bag or onto the floor
  local b = self.o[crate]
  if not b or #b.items == 0 then return end
  local it = table.remove(b.items, rnd(#b.items))
  if to_bag then self.inv[#self.inv + 1] = it
  else self:make(it.class, it.key, { b.p[1] + 60, b.p[2], 80, 0, 0, 0 }) end
end
function World:kill(h, quiet)
  if not self.o[h] then return end
  self.o[h] = nil
  if self.grab == h then self.grab = nil end
  if not quiet then self.ev[#self.ev + 1] = { kind = "gone", h = h } end
end
function World:step(dt)
  for h, a in pairs(self.o) do
    if self.grab == h and a.sim and not a.follow then
      local t = { self.pl[1] + 120, self.pl[2], self.pl[3] + 40 }
      for i = 1, 3 do a.v[i] = (t[i] - a.p[i]) * 8 end
      a.awake = true
    end
    -- the player shoves what is in the way
    if self.pl and a.sim and not a.follow then
      local dx, dy = a.p[1] - self.pl[1], a.p[2] - self.pl[2]
      local d = math.sqrt(dx * dx + dy * dy)
      if d < RADIUS + 10 and math.abs(a.p[3] - self.pl[3]) < 100 and self.grab ~= h then
        if d < 0.01 then dx, d = 1, 1 end
        a.v[1], a.v[2] = dx / d * 300, dy / d * 300
        a.awake = true
      end
    end
  end
  for h, a in pairs(self.o) do
    if a.sim and not a.follow and a.awake then
      for k, b in pairs(self.o) do                 -- shove neighbours apart; ones being followed do not push
        if k ~= h and not b.follow then
          local dx, dy, dz = b.p[1] - a.p[1], b.p[2] - a.p[2], b.p[3] - a.p[3]
          local d2 = dx * dx + dy * dy + dz * dz
          if d2 < RADIUS * RADIUS and d2 > 0.01 and b.sim then
            local d = math.sqrt(d2)
            b.awake = true
            b.v[1], b.v[2] = b.v[1] + dx / d * 60, b.v[2] + dy / d * 60
            a.v[1], a.v[2] = a.v[1] - dx / d * 30, a.v[2] - dy / d * 30
          end
        end
      end
      if self.grab ~= h then a.v[3] = a.v[3] - 980 * dt end
      for i = 1, 3 do a.p[i] = a.p[i] + a.v[i] * dt * (1 + (rnd() - 0.5) * self.noise) end
      a.p[5] = a.p[5] + a.v[1] * dt * 0.3
      if a.rock then self.t = (self.t or 0) + dt; a.v[1] = math.cos(self.t * 9) > 0 and 20 or -20 end
      if a.p[3] <= HALF then
        a.p[3], a.v[3] = HALF, 0
        a.v[1], a.v[2] = a.v[1] * (1 - 4 * dt), a.v[2] * (1 - 4 * dt)
        if a.v[1] ^ 2 + a.v[2] ^ 2 < 25 and self.grab ~= h then a.v, a.awake = { 0, 0, 0 }, false end
      end
    end
  end
end
-- interface the core uses
function World:events() local e = self.ev; self.ev = {}; return e end
function World:moved()
  local l = {}
  for h, a in pairs(self.o) do
    if Pose.differs(a.p, self.seen[h], 0.05, 0.05) then self.seen[h] = { table.unpack(a.p) }; l[#l + 1] = { h = h, pose = { table.unpack(a.p) } } end
  end
  return l
end
function World:set_key(h, key) self.o[h].key = key end
function World:unsettled() return false end
function World:list() local l = {}; for h in pairs(self.o) do l[#l + 1] = h end; return l end
function World:describe(h) local a = self.o[h]; return a and { class = a.class, key = a.key } end
function World:pose(h) local a = self.o[h]; return a and { table.unpack(a.p) } end
function World:sim(h) return self.o[h] and self.o[h].sim or false end
function World:set_pose(h, p)
  local a = self.o[h]; if not a then return end
  local d = math.sqrt(Pose.dist2(a.p, p))
  if d > self.maxstep then self.maxstep = d end
  a.p = { table.unpack(p) }; self.seen[h] = { table.unpack(p) }
end
function World:looked_at() return self.looks end
function World:set_sim(h, on) if self.o[h] then self.o[h].sim = on end end
function World:follow(h, on) if self.o[h] then self.o[h].follow = on; if on then self.o[h].v = { 0, 0, 0 } end end end
function World:sleep(h) local a = self.o[h]; if a then a.v, a.awake = { 0, 0, 0 }, false end end
function World:wake(h) local a = self.o[h]; if a then a.awake, a.woken = true, (a.woken or 0) + 1 end end
function World:set_vel(h, v) local a = self.o[h]; if a then a.v = { v[1], v[2], v[3] }; a.awake = true end end
function World:data(h) return self.o[h].key, self:box(h) end
function World:spawn(class, data, contents, p)
  if class == "bad" then return nil end
  local h = self:make(class, data, p, true)
  if contents and contents ~= "" then self:set_box(h, require("contents").parse(contents)) end
  return h
end
function World:destroy(h) self:kill(h, true) end
function World:player() return self.pl end
function World:held() return self.grab and { [self.grab] = true } or {} end
function World:drop_held() self.grab = nil end
function World:owns(key) for _, it in ipairs(self.inv) do if it.key:lower() == key:lower() then return true end end return false end
function World:untake(key)
  for i, it in ipairs(self.inv) do if it.key:lower() == key:lower() then table.remove(self.inv, i); return true end end
  return false
end
-- what players do
function World:pick(h)                              -- into the inventory, like the game: only a loose physics object
  local a = self.o[h]
  if not a or not a.sim or a.follow then return false end
  self.inv[#self.inv + 1] = { class = a.class, key = a.key, items = a.items }
  self:kill(h)
  return true
end
function World:throw()
  local it = table.remove(self.inv); if not it then return end
  local h = self:make(it.class, it.key, { self.pl[1] + 80, self.pl[2], 100, 0, 0, 0 })
  if it.items then self.o[h].items = it.items end
  self.o[h].v = { 500, rnd(-200, 200), 200 }
  return h
end

-- The core calls world functions with a dot; bind them.
local function bind(w)
  return setmetatable({}, { __index = function(_, k) local f = World[k]; return f and function(...) return f(w, ...) end end })
end

---------------------------------------------------------------------------------------------------------------
-- A session

local Net = {}
Net.__index = Net
local FRAME = 16
local function session(opts)
  opts = opts or {}
  local s = setmetatable({ now = 1000000, copies = {}, queue = {}, last = {}, opts = opts, bytes = 0 }, Net)
  local w = World.new(0.02)
  local host = { id = 1, w = w, skew = 0 }
  s.copies[1] = host
  host.core = Core.new({ host = true, half_rtt = function() return (s.opts.lag or 40) + (s.opts.jitter or 30) / 2 end, me = 1, world = bind(w), send = function(to, d, reliable) s:push(1, to, d, reliable) end })
  local area = math.floor(math.max(600, 45 * math.sqrt(opts.objects or 20)))
  for i = 1, opts.objects or 20 do
    w:make(i % 7 == 0 and "chair" or opts.crates and i % 5 == 0 and "crate" or "bucket", i % 9 == 0 and i % 5 ~= 0 and "" or ("Key" .. i), { rnd(-area, area), rnd(-area, area), HALF, 0, rnd(-180, 180), 0 }, true)
  end
  for _ = 1, 200 do w:step(0.016) end
  host.core:begin_host(w:list())
  s:run(600)
  for i = 2, opts.players or 3 do s:join(i) end
  s:run(opts.warm or 2500)
  return s
end
function Net:join(id)
  -- the joiner loads the host's save: same keys, slightly different places, order and handles
  local hw = self.copies[1].w
  local w = World.new(0.02)
  w.n = rnd(1, 500)
  local hs = hw:list()
  for i = #hs, 2, -1 do local j = rnd(i); hs[i], hs[j] = hs[j], hs[i] end
  for _, h in ipairs(hs) do
    local a = hw.o[h]
    local p = { table.unpack(a.p) }; p[1] = p[1] + rnd() * 2; p[3] = p[3] + 3
    -- like in the game, some things get a new key on every load
    if a.class == "chair" and a.key ~= "" and not a.key:find("^F") then p = { table.unpack(a.p) }; w:make(a.class, "New" .. rnd(1, 1e9), p, true)
    else
      local n = w:make(a.class, a.key, p, true)
      if a.items then for i, it in ipairs(a.items) do w.o[n].items[i] = it end end
    end
  end
  local c = { id = id, w = w, skew = rnd(-5000000, 5000000) }
  self.copies[id] = c
  c.core = Core.new({ host = false, me = id, world = bind(w), send = function(_, d, reliable) self:push(id, 1, d, reliable) end })
  if self.opts.late then self:run(self.opts.late) end        -- the world moves on while this copy is loading
  c.core:begin_join(w:list())
  return c
end
local NAMES = {}
for k, v in pairs(O) do if type(v) == "number" then NAMES[v] = k end end
function Net:push(from, to, data, reliable)
  if TRACE and data:byte(1) ~= O.STATES and data:byte(1) ~= O.DIGEST then
    local kind = data:byte(1)
    io.write(kind == O.BOX_OP and ("op out " .. #O.read_box_op(data).out .. " in " .. #O.read_box_op(data).into .. " ") or kind == O.BOX and ("n=" .. #Box.parse(O.read_box(data).text) .. " by " .. O.read_box(data).by .. " ") or "") print(self.now % 1000000, from .. ">" .. to, NAMES[kind], kind ~= O.MANIFEST and #data >= 5 and string.unpack("<I4", data, 2) or "", kind == O.REMOVE_ACK and data:byte(6) or kind == O.SPAWN_ACK and string.unpack("<I4", data, 6) or kind == O.SPAWN and data:sub(-30):gsub("[^%w]", ".") or "")
  end
  local o = self.opts
  self.bytes = self.bytes + #data
  if not reliable and rnd() < (o.loss or 0) then return end
  local at = self.now + (o.lag or 40) + rnd() * (o.jitter or 30)
  if reliable then
    if rnd() < (o.loss or 0) then at = at + 200 end          -- resent
    local k = from .. ">" .. to
    if self.last[k] and at < self.last[k] then at = self.last[k] end
    self.last[k] = at
  end
  self.queue[#self.queue + 1] = { at = at, seq = #self.queue, from = from, to = to, d = data }
end
function Net:run(ms, each)
  local stop = self.now + ms
  while self.now < stop do
    self.now = self.now + FRAME
    if each then each(self.now) end
    local due, rest = {}, {}
    if not self.cut then for _, m in ipairs(self.queue) do if m.at <= self.now then due[#due + 1] = m else rest[#rest + 1] = m end end else rest = self.queue end
    table.sort(due, function(a, b) if a.at ~= b.at then return a.at < b.at end return a.seq < b.seq end)
    self.queue = rest
    for i, m in ipairs(rest) do m.seq = i end
    for _, m in ipairs(due) do
      local c = self.copies[m.to]
      if c and self.copies[m.from] then c.core:receive(m.from, m.d, self.now + c.skew) end
    end
    for _, c in pairs(self.copies) do
      c.w:step(FRAME / 1000)
      c.core:update(self.now + c.skew)
    end
  end
end
function Net:leave(id)
  self.copies[id] = nil
  local q = {}
  for _, m in ipairs(self.queue) do if m.from ~= id and m.to ~= id then q[#q + 1] = m end end
  self.queue = q
  self.copies[1].core:player_gone(id)
end
-- Everything must be the same on all copies, to a fiftieth of a centimetre and degree.
function Net:check()
  local ref = self.copies[1]
  local function view(c)
    local t, n = {}, 0
    for id, o in pairs(c.core.by_id) do
      local a = c.w.o[o.h]
      if not a then error("copy " .. c.id .. ": object " .. id .. " is listed but does not exist") end
      if o.mode ~= "rest" then error("copy " .. c.id .. ": object " .. id .. " has not settled (" .. o.mode .. ")") end
      if a.follow then error("copy " .. c.id .. ": object " .. id .. " is at rest but still being followed") end
      if not a.sim and not o.quiet then error("copy " .. c.id .. ": object " .. id .. " lost its physics") end
      t[id] = a; n = n + 1
    end
    local real = 0
    for _ in pairs(c.w.o) do real = real + 1 end
    if real ~= n then error(string.format("copy %d: %d objects exist, %d are listed", c.id, real, n)) end
    return t, n
  end
  local a, na = view(ref)
  for id, c in pairs(self.copies) do
    if c ~= ref then
      local b, nb = view(c)
      if na ~= nb then error(string.format("copy %d has %d objects, the host has %d", id, nb, na)) end
      for oid, x in pairs(a) do
        local y = b[oid]
        if not y then error("copy " .. id .. " lacks object " .. oid) end
        if x.key:lower() ~= y.key:lower() or x.class ~= y.class then error("object " .. oid .. " is a different thing on copy " .. id) end
        if x.items then
          local function keys(l) local t = {}; for i, it in ipairs(l) do t[i] = it.key:lower() end; table.sort(t); return table.concat(t, " ") end
          if keys(x.items) ~= keys(y.items) then error("crate " .. oid .. " holds [" .. keys(y.items) .. "] on copy " .. id .. ", [" .. keys(x.items) .. "] on the host") end
        end
        if Pose.differs(x.p, y.p, 0.02, 0.05) then
          error(string.format("object %d is elsewhere on copy %d: %.3f cm and %.3f degrees off", oid, id, math.sqrt(Pose.dist2(x.p, y.p)), Pose.angle(x.p, y.p)))
        end
      end
    end
  end
  return na
end
-- No item may be lost or doubled: every key exists once, in the world or in one inventory.
function Net:check_items(expected)
  local count, total = {}, 0
  local function see(t)
    if t.key ~= "" then count[t.key] = (count[t.key] or 0) + 1; total = total + 1 end
    for _, it in ipairs(t.items or {}) do see(it) end
  end
  for _, a in pairs(self.copies[1].w.o) do see(a) end
  for _, c in pairs(self.copies) do for _, it in ipairs(c.w.inv) do see(it) end end
  for k, n in pairs(count) do if n ~= 1 then error("item " .. k .. " exists " .. n .. " times") end end
  if not self.all then self.all = count end
  for k in pairs(self.all) do if not count[k] then error("item " .. k .. " is lost") end end
  if expected and total ~= expected then error("expected " .. expected .. " items, found " .. total) end
  return total
end
local function handle(c, key) for h, a in pairs(c.w.o) do if a.key == key then return h end end end
local BAD = { lag = 80, jitter = 90, loss = 0.15 }

---------------------------------------------------------------------------------------------------------------
math.randomseed(tonumber(os.getenv("SEED") or 4))

test("angles: the same orientation written two ways is no difference, small turns are measured", function()
  assert(Pose.angle({ 0, 0, 0, 0, 180, 0 }, { 0, 0, 0, 0, -180, 0 }) < 1e-3)
  assert(Pose.angle({ 0, 0, 0, 100, 0, 0 }, { 0, 0, 0, 80, 180, 180 }) < 1e-3)
  local a = Pose.angle({ 0, 0, 0, 10, 20, 30 }, { 0, 0, 0, 10, 20.5, 30 }); assert(a > 0.4 and a < 0.51, a)
  for _ = 1, 500 do
    local p = { 0, 0, 0, rnd() * 178 - 89, rnd() * 360 - 180, rnd() * 360 - 180 }
    local q = { 0, 0, 0, Pose.rotator(Pose.quat(p)) }
    assert(Pose.angle(p, q) < 1e-3, "rotation does not survive the round trip")
  end
end)

test("joining: every copy ends up with exactly the host's objects", function()
  local s = session({ objects = 60, players = 4 })
  assert(s:check() == 60)
end)

test("joining while the host is moving, taking and making objects", function()
  local s = session({ objects = 40, players = 1 })
  local hw = s.copies[1].w
  s.opts.late = 1500
  hw.pl = { 0, 0, 0 }
  local t = 0
  local co = s.copies[1]
  local c
  local orig = s.run
  -- while copy 2 loads: walk through things, take three, make two
  function s:run(ms, f) return orig(self, ms, function(now) t = t + 1; hw.pl[1] = math.sin(t / 30) * 400; hw.pl[2] = math.cos(t / 47) * 400
    if t == 20 then hw:pick(handle(co, "Key1")); hw:pick(handle(co, "Key2")); hw:pick(handle(co, "Key3")) end
    if t == 50 then hw:throw() end if f then f(now) end end) end
  c = s:join(2)
  s:run(1500)
  hw.pl = nil
  s.run = orig
  s:run(6000)
  assert(s:check() == 38)
end)

test("a carried object is seen moving by everyone, without jumps, and ends in the same place", function()
  local s = session({ objects = 15, players = 3 })
  local a, b = s.copies[2], s.copies[3]
  local h = handle(a, "Key1")
  local p = a.w.o[h].p
  a.w.pl = { p[1] - 120, p[2], 0 }
  a.w.grab = h
  s:run(1500)
  a.w.maxstep, b.w.maxstep, s.copies[1].w.maxstep = 0, 0, 0
  local worst, moved = 0, 0
  local start = { table.unpack(b.w.o[handle(b, "Key1")].p) }
  s:run(4000, function() a.w.pl[1] = a.w.pl[1] + 4 end)
  for _, c in ipairs({ s.copies[1], b }) do
    local o = c.w.o[handle(c, "Key1")]
    local lag = a.w.o[h].p[1] - o.p[1]
    if os.getenv("DBG") then local x, y = a.core.by_h[h], c.core.by_h[handle(c, "Key1")]; print(c.id, x.mode, x.epoch, x.owner, x.await, "/", y.mode, y.epoch, y.owner, y.source, y.track and y.track.n, y.final) end
    if lag > 120 or lag < 0 then error("copy " .. c.id .. " shows it " .. lag .. " away from where it is") end
    if c.w.maxstep > 12 then error("copy " .. c.id .. " saw it jump by " .. c.w.maxstep) end     -- 4 per frame is the true speed
  end
  assert(b.w.o[handle(b, "Key1")].p[1] - start[1] > 800)
  a.w.grab = nil
  s:run(3000)
  s:check()
end)

test("two players grab the same object at the same moment: one has it, the other's hand is empty", function()
  for _ = 1, 12 do
    local s = session({ objects = 6, players = 3, lag = 60, jitter = 60 })
    local a, b = s.copies[2], s.copies[3]
    local p = a.w.o[handle(a, "Key1")].p
    a.w.pl, b.w.pl = { p[1] - 100, p[2], 0 }, { p[1] - 100, p[2] + 60, 0 }
    a.w.grab, b.w.grab = handle(a, "Key1"), handle(b, "Key1")
    s:run(1000)
    assert((a.w.grab ~= nil) ~= (b.w.grab ~= nil), "both or neither hold it")
    a.w.grab, b.w.grab, a.w.pl, b.w.pl = nil, nil, nil, nil
    s:run(4000)
    s:check()
  end
end)

test("picking up: gone for everyone, exactly one owner even when three players take it at once", function()
  for round = 1, 15 do
    local s = session({ objects = 10, players = 4, lag = 50, jitter = 80 })
    local n = s:check_items()
    for id = 1, 4 do local c = s.copies[id]; c.w.pl = { 0, 0, 700 }; if id > 1 or round % 2 == 0 then c.w:pick(handle(c, "Key1")) end end
    s:run(1500)
    s:check_items(n)
    s:check()
    for id = 1, 4 do assert(not handle(s.copies[id], "Key1"), "still lying there on copy " .. id) end
  end
end)

test("taking the same thing nearly at once: whoever was first gets it, also against the host", function()
  local first, host_wins, n = 0, 0, 120
  for i = 1, n do
    local s = session({ objects = 6, players = 3, lag = 80, jitter = 20 })
    local total = s:check_items()
    local a, b = s.copies[i % 2 == 0 and 1 or 3], s.copies[2]
    for _, c in ipairs({ a, b }) do
      -- some movement first, so the host knows the players' clocks
      local k = handle(c, c == a and "Key3" or "Key4")
      c.w.pl = { c.w.o[k].p[1] - 120, c.w.o[k].p[2], 0 }; c.w.grab = k
    end
    s:run(400); a.w.grab, b.w.grab = nil, nil; a.w.pl, b.w.pl = nil, nil
    -- then nobody touches anything for a while; only the players' own movement keeps arriving
    s:run(20000, function(now) for id = 2, 3 do if rnd() < 0.3 then s.copies[1].core:note_clock(id, (now + s.copies[id].skew - 80 - rnd(0, 20)) & 0xFFFFFFFF, now) end end end)
    for _, c in ipairs({ a, b }) do local p = c.w.o[handle(c, "Key1")].p; c.w.pl = { p[1], p[2], 200 } end
    local x, y = a, b
    if rnd() < 0.5 then x, y = b, a end
    assert(x.w:pick(handle(x, "Key1"))); s:run(48)
    local h = handle(y, "Key1"); if h then y.w:pick(h) end
    s:run(2500)
    s:check_items(total); a.w.pl, b.w.pl = nil, nil; s:run(1500); s:check()
    if x.w:owns("Key1") then first = first + 1 end
    if s.copies[1].w:owns("Key1") then host_wins = host_wins + 1 end
  end
  print(string.format("      (the first got it in %d of %d, the host in %d of the %d it took part in)", first, n, host_wins, n / 2))
  assert(first > n * 0.95, "the first player got it only " .. first .. " times")
end)

test("dropping: the same object appears for everyone where it was thrown, and can be taken by somebody else", function()
  local s = session({ objects = 10, players = 4, lag = 50, jitter = 80 })
  local n = s:check_items()
  local a, b = s.copies[2], s.copies[3]
  a.w.pl, b.w.pl = { 0, 0, 0 }, { 0, 0, 700 }
  a.w:pick(handle(a, "Key4")); s:run(1000)
  a.w:throw(); a.w.pl = nil; s:run(4000)
  s:check(); s:check_items(n)
  assert(b.w:pick(handle(b, "Key4"))); s:run(1000)
  s:check(); s:check_items(n)
end)

test("take and drop in quick succession, faster than the connection", function()
  local s = session({ objects = 10, players = 3, lag = 100, jitter = 100, loss = 0.1 })
  local n = s:check_items()
  local a = s.copies[2]
  a.w.pl = { 0, 0, 700 }
  local t = 0
  TRACE = os.getenv("TRACE")
  s:run(3000, function()
    t = t + 1
    if t % 6 == 0 then
      if #a.w.inv > 0 then a.w:throw() else a.w:pick(handle(a, "Key5")) end
    end
  end)
  while #a.w.inv > 0 do a.w:throw() end
  a.w.pl = nil
  s:run(6000)
  s:check(); s:check_items(n)
end)

test("ploughing through a packed room: no copy goes wild and all agree afterwards", function()
  local s = session({ objects = 0, players = 1 })
  local hw = s.copies[1].w
  for x = 0, 7 do for y = 0, 7 do hw:make("chair", "F" .. x .. "_" .. y, { x * 45, y * 45, HALF, 0, 0, 0 }) end end
  s:run(3000)
  s.opts.lag, s.opts.jitter, s.opts.loss = 80, 90, 0.15
  s:join(2); s:join(3); s:run(3000)
  assert(s:check() == 64)
  local a = s.copies[2]
  a.w.pl = { -200, 150, 0 }
  for _, c in pairs(s.copies) do c.w.maxstep = 0; c.core.stats.put_back = 0 end
  s:run(4000, function() a.w.pl[1] = a.w.pl[1] + 3.5 end)
  a.w.pl = nil
  s:run(8000)
  s:check()
  local far = 0
  for _, o in pairs(a.w.o) do far = math.max(far, math.abs(o.p[1]), math.abs(o.p[2])) end
  assert(far < 2500, "furniture was launched " .. far)
  assert(a.core.stats.taken > 5, "nothing was pushed, the test proves nothing")
  for _, id in ipairs({ 1, 3 }) do
    local c = s.copies[id]
    if c.w.maxstep > 90 then error("copy " .. id .. " saw furniture jump by " .. c.w.maxstep) end
  end
end)

test("two players ploughing through the same furniture from both sides on a bad connection", function()
  for _ = 1, 4 do
    local s = session({ objects = 0, players = 1 })
    local hw = s.copies[1].w
    for x = 0, 5 do for y = 0, 5 do hw:make("chair", "F" .. x .. "_" .. y, { x * 45, y * 45, HALF, 0, 0, 0 }) end end
    s:run(2500)
    s:join(2); s:join(3); s:run(2500)
    for k, v in pairs(BAD) do s.opts[k] = v end
    local a, b = s.copies[2], s.copies[3]
    a.w.pl, b.w.pl = { -200, 110, 0 }, { 450, 120, 0 }
    s:run(3500, function() a.w.pl[1] = a.w.pl[1] + 3; b.w.pl[1] = b.w.pl[1] - 3 end)
    a.w.pl, b.w.pl = nil, nil
    s:run(9000)
    assert(s:check() == 36)
    for _, o in pairs(hw.o) do assert(math.abs(o.p[1]) < 3000 and math.abs(o.p[2]) < 3000, "furniture was launched") end
  end
end)

test("an object that moves by itself on one player's copy is put back", function()
  local s = session({ objects = 20, players = 3 })
  local b = s.copies[3]
  b.w.pl = { 50000, 0, 0 }
  local h = handle(b, "Key2")
  b.w.o[h].p[1] = b.w.o[h].p[1] + 300; b.w.o[h].awake = true
  s:run(2000)
  s:check()
  assert(b.core.stats.put_back > 0)
end)

test("a pile that finds no rest on one copy is not put back over and over, and can be taken as usual", function()
  local s = session({ objects = 20, players = 3 })
  local b = s.copies[3]
  b.w.pl = { 50000, 0, 0 }
  local h = handle(b, "Key2")
  local a = b.w.o[h]
  local o = b.core.by_h[h]
  a.uneasy = true
  -- the ground of this pile is lower here than it is for the host
  local step = World.step
  World.step = function(w, dt) step(w, dt); if w == b.w and a.uneasy and a.sim and not a.follow then a.p[3] = a.p[3] - 0.5 end end
  s:run(4000)
  local n = b.core.stats.put_back
  assert(n >= 4 and n < 12, "put back " .. n .. " times")
  s:run(4000)
  assert(b.core.stats.put_back == n, "still being put back")
  assert(not a.sim and o.sim, "held still here only")
  -- the host moves it: it follows, and has its physics afterwards
  local hw = s.copies[1]; local hh = handle(hw, "Key2")
  hw.w.pl = { hw.w.o[hh].p[1] - 120, hw.w.o[hh].p[2], 0 }; hw.w.grab = hh
  s:run(300); hw.w.pl[1] = hw.w.pl[1] + 300; s:run(300)
  assert(o.mode == "follow", "does not follow: " .. o.mode)
  hw.w.grab, hw.w.pl = nil, nil; s:run(1500)
  a.uneasy = false; s:run(1000)
  -- held still again, then its player walks up to it and takes it
  a.uneasy = true; s:run(4000); assert(not a.sim, "not held still again"); World.step = step; a.uneasy = false
  b.w.pl = { a.p[1] - 120, a.p[2], 0 }; s:run(50)
  assert(a.sim, "cannot be touched")
  b.w.grab = h; s:run(1000)
  assert(o.mode == "mine" and (a.woken or 0) >= 3, "not taken: " .. o.mode .. " woken " .. tostring(a.woken) .. " held " .. tostring(b.w.grab == h) .. " owner " .. o.owner)
  b.w.grab, b.w.pl = nil, nil; s:run(3000)
  s:check()
end)

test("what lies around a thing somebody else moves is held still on the other copies, and free again afterwards", function()
  local s = session({ objects = 12, players = 3 })
  local a, b = s.copies[2], s.copies[3]
  local ha = handle(a, "Key1"); local pa = { table.unpack(a.w.o[ha].p) }
  local near_id, far_id = a.core.by_h[handle(a, "Key2")].id, a.core.by_h[handle(a, "Key3")].id
  for _, c in pairs(s.copies) do
    for id, dx in pairs({ [near_id] = 90, [far_id] = 2000 }) do
      local o = c.core.by_id[id]; local at = { pa[1] + dx, pa[2], pa[3], 0, 0, 0 }
      o.pose = at; c.w.o[o.h].p = { table.unpack(at) }; c.w.seen[o.h] = { table.unpack(at) }; c.w:set_pose(o.h, at)
    end
  end
  for _, c in pairs(s.copies) do for _, id in ipairs({ near_id, far_id }) do local o = c.core.by_id[id]; c.core:put_on_map(o) end end
  b.w.pl = { pa[1] + 150, pa[2] + 100, 0 }                                -- stands beside it, does nothing
  a.w.pl = { pa[1] - 120, pa[2], 0 }; a.w.grab = ha
  s:run(800)
  local function sim(c, id) return c.w.o[c.core.by_id[id].h].sim end
  assert(not sim(b, near_id), "the neighbour can be pressed into what is under it")
  assert(sim(b, far_id), "things far away are held too")
  assert(sim(a, near_id), "it is held for the player who moves things there")
  b.w.looks = b.core.by_id[near_id].h; s:run(100)
  assert(sim(b, near_id), "what is looked at cannot be taken")
  b.w.looks = nil; s:run(400); assert(not sim(b, near_id), "not held again")
  a.w.grab, a.w.pl = nil, nil; s:run(3000)
  assert(sim(b, near_id), "still held")
  b.w.pl = nil; s:run(1000); s:check()
end)

test("what leans on a thing somebody else takes does not fall through it on the other copies", function()
  for _, taker in ipairs({ 1, 2 }) do
    local s = session({ objects = 12, players = 3 })
    local a = s.copies[taker]
    local ha, hb = handle(a, "Key1"), handle(a, "Key2")
    local ia, ib = a.core.by_h[ha].id, a.core.by_h[hb].id
    local pa = { table.unpack(a.w.o[ha].p) }
    -- Key2 lies beside Key1 for everybody, and both have settled
    for _, c in pairs(s.copies) do
      local o = c.core.by_id[ib]; local at = { pa[1] + 55, pa[2], pa[3], 0, 0, 0 }
      o.pose = at; c.w.o[o.h].p = { table.unpack(at) }; c.w.seen[o.h] = { table.unpack(at) }
      c.w.pl = { pa[1] - 150, pa[2] + 100, 0 }                              -- everybody stands around it
    end
    s:run(500)
    local step, low = World.step, 0
    World.step = function(w, dt)                                           -- where Key1 only follows, Key2 has nothing to lie on
      step(w, dt)
      for _, c in pairs(s.copies) do if c.w == w and c ~= a then
        local oa, ob = c.core.by_id[ia], c.core.by_id[ib]
        local xb = c.w.o[ob.h]
        if oa.mode == "follow" and Pose.dist2(c.w.o[oa.h].p, xb.p) < 150 ^ 2 and xb.sim and not xb.follow then xb.p[3] = xb.p[3] - 3 end
        low = math.min(low, xb.p[3] - pa[3])
      end end
    end
    a.w.pl = { pa[1] - 120, pa[2], 0 }; a.w.grab = ha
    s:run(400)
    for id, c in pairs(s.copies) do assert(id == taker or c.core.stats.put_back <= 3, "put back " .. c.core.stats.put_back .. " times") end
    for id, c in pairs(s.copies) do local o = c.core.by_id[ib]; assert(id == taker or o.mode ~= "mine", "copy " .. id .. " took it for its own doing") end
    a.w.pl = { pa[1] - 700, pa[2], 0 }; s:run(1500); a.w.grab = nil; s:run(300)
    World.step = step
    assert(low > -7, "it fell by " .. low)
    for _, c in pairs(s.copies) do c.w.pl = nil end
    s:run(3000); s:check()
  end
end)

test("an object that vanishes on one player's copy for no reason comes back", function()
  local s = session({ objects = 20, players = 3 })
  local b = s.copies[3]
  b.w.pl = { 50000, 0, 0 }
  local n = s:check_items()
  b.w:kill(handle(b, "Key2"))
  s:run(1500)
  s:check(); s:check_items(n)
  -- and one that vanishes without even an event is found by the audit
  b.w:kill(handle(b, "Key4"), true)
  s:run(1500)
  s:check(); s:check_items(n)
end)

test("something a joined player's own world makes far away does not stay", function()
  local s = session({ objects = 10, players = 3 })
  s.copies[2].w.pl = { 0, 0, 0 }
  s.copies[2].w:make("event thing", "X1", { 90000, 0, 20, 0, 0, 0 })
  s:run(500)
  s.copies[2].w.pl = nil
  s:run(4000)
  s:check()
end)

test("a player who quits while carrying: the object drops where it was and everyone agrees", function()
  local s = session({ objects = 10, players = 4 })
  local a = s.copies[2]
  local h = handle(a, "Key1")
  a.w.pl = { a.w.o[h].p[1] - 120, a.w.o[h].p[2], 0 }
  a.w.grab = h
  s:run(1500, function() a.w.pl[1] = a.w.pl[1] + 4 end)
  s:leave(2)
  s:run(5000)
  s:check()
  assert(handle(s.copies[1], "Key1"))
end)

test("a five second gap in the connection: nothing runs wild, everything agrees afterwards", function()
  local s = session({ objects = 25, players = 3 })
  local n = s:check_items()
  local a, b = s.copies[2], s.copies[3]
  local h = handle(a, "Key1")
  a.w.pl = { a.w.o[h].p[1] - 120, a.w.o[h].p[2], 0 }
  a.w.grab = h
  s:run(1000, function() a.w.pl[1] = a.w.pl[1] + 4 end)
  s.cut = true
  b.w.pl = { 0, 0, 700 }
  b.w.maxstep = 0
  s:run(5000, function() a.w.pl[2] = a.w.pl[2] + 2 end)
  assert(b.w.maxstep < 12, "an object jumped during the gap: " .. b.w.maxstep)
  b.w:pick(handle(b, "Key2"))
  s:run(500)
  s.cut = false
  a.w.grab, a.w.pl = nil, nil
  s:run(6000)
  s:check(); s:check_items(n)
end)

test("damage to a copy's own list is found by the digest and repaired", function()
  local s = session({ objects = 30, players = 2 })
  local c = s.copies[2].core
  local i = 0
  for id, o in pairs(c.by_id) do
    i = i + 1
    if i == 1 then c.by_id[id] = nil; c.buckets[id % 16][id] = nil; c.by_h[o.h] = nil; s.copies[2].w:kill(o.h, true); c.count = c.count - 1
    elseif i == 2 then o.rev = o.rev + 5; o.pose = { 1, 2, 3, 0, 0, 0 }; s.copies[2].w:set_pose(o.h, o.pose)
    elseif i == 3 then break end
  end
  s:run(6000)
  s:check()
end)

test("a very slow push is not undone", function()
  local s = session({ objects = 6, players = 3 })
  local a = s.copies[2]
  local h = handle(a, "Key2")
  local x = a.w.o[h].p[1]
  a.w.pl = { x - 200, a.w.o[h].p[2], 0 }
  s:run(3000, function() local o = a.w.o[h]; o.v[1], o.awake = 8, true end)
  a.w.pl = nil
  s:run(3000)
  s:check()
  assert(a.w.o[h].p[1] - x > 15, "it was held back: moved only " .. a.w.o[h].p[1] - x)
end)

test("an object that rocks on the spot forever is brought to rest, the same for everyone", function()
  local s = session({ objects = 8, players = 3 })
  local a = s.copies[2]
  local h = handle(a, "Key3")
  a.w.pl = { a.w.o[h].p[1] - 200, a.w.o[h].p[2], 0 }
  a.w.o[h].rock, a.w.o[h].awake = true, true
  s:run(3000)
  assert(a.core.by_h[h].mode == "mine", "it never started rocking: " .. a.core.by_h[h].mode .. " " .. tostring(a.w.o[h].awake) .. " " .. a.w.o[h].v[1])
  s:run(6000)
  a.w.pl = nil
  s:run(2000)
  s:check()
end)

test("a refused object does not stay on the maker's copy", function()
  local s = session({ objects = 5, players = 3 })
  s.copies[2].w.pl = { 0, 0, 0 }
  s.copies[2].w:make("bad", "B1", { 10, 10, 20, 0, 0, 0 })
  s:run(500)
  s.copies[2].w.pl = nil
  s:run(4000)
  s:check()
end)

test("contents text: quotes, brackets and escapes inside items, damaged text", function()
  local a = [[(key_64_0F="K(1)",name="he said \"(\" and left)",n=((x=1),(x=2)))]]
  local b = [[(key_64_0F=plain9,v=(1.0))]]
  local items = assert(Box.parse("(obj_11_AB=(" .. a .. "," .. b .. "))"))
  assert(#items == 2 and items[1].key == "k(1)" and items[1].text == a and items[2].key == "plain9")
  assert(Box.build("obj_11_AB", items) == "(obj_11_AB=(" .. a .. "," .. b .. "))")
  assert(#Box.parse("()") == 0 and #Box.parse("(obj_11_AB=())") == 0)
  local full = "(obj_11_AB=(" .. a .. "," .. b .. "))"
  for cut = 1, #full - 1 do assert(Box.parse(full:sub(1, cut)) == nil, "accepted text cut at " .. cut) end
end)

local function above(c, key) local p = c.w.o[handle(c, key)].p; c.w.pl = { p[1], p[2], 300 } end

test("a crate: what one player puts in, another sees and can take out", function()
  local s = session({ objects = 20, players = 3, crates = true })
  local n = s:check_items()
  local a, b, hw = s.copies[2], s.copies[3], s.copies[1]
  TRACE = os.getenv("TRACE")
  for _, c in ipairs({ a, b, hw }) do above(c, "Key5") end
  a.w:put(handle(a, "Key1"), handle(a, "Key5")); s:run(1000)
  hw.w:put(handle(hw, "Key2"), handle(hw, "Key5")); s:run(1000)
  assert(#b.w.o[handle(b, "Key5")].items == 2)
  b.w:unpack(handle(b, "Key5"), true); b.w:unpack(handle(b, "Key5"), true); s:run(1000)
  assert(#b.w.inv == 2 and #a.w.o[handle(a, "Key5")].items == 0 and #hw.w.o[handle(hw, "Key5")].items == 0)
  s:check(); s:check_items(n)
end)

test("everybody grabs into the same crate at the same moment", function()
  for _ = 1, 20 do
    local s = session({ objects = 20, players = 4, crates = true, lag = 60, jitter = 60 })
    local n = s:check_items()
    for _, c in pairs(s.copies) do above(c, "Key5") end
    for _, k in ipairs({ "Key1", "Key2", "Key3" }) do s.copies[2].w:put(handle(s.copies[2], k), handle(s.copies[2], "Key5")) end
    s:run(1000)
    for _, c in pairs(s.copies) do c.w:unpack(handle(c, "Key5"), rnd() < 0.6); if rnd() < 0.5 then c.w:unpack(handle(c, "Key5"), rnd() < 0.6) end end
    s:run(300)
    for _, c in pairs(s.copies) do if #c.w.inv > 0 and rnd() < 0.5 then c.w:throw() end end
    s:run(500); for _, c in pairs(s.copies) do c.w.pl = nil end
    s:run(4000)
    s:check(); s:check_items(n)
  end
end)

test("a crate's contents travel with it when it is taken and dropped elsewhere", function()
  local s = session({ objects = 20, players = 3, crates = true })
  local n = s:check_items()
  local a = s.copies[2]
  above(a, "Key5")
  a.w:put(handle(a, "Key1"), handle(a, "Key5")); s:run(1000)
  a.w:pick(handle(a, "Key5")); s:run(1000); a.w:throw(); a.w.pl = nil; s:run(4000)
  s:check(); s:check_items(n)
  assert(#s.copies[3].w.o[handle(s.copies[3], "Key5")].items == 1)
end)

test("a crate that changes by itself on one player's copy is put right", function()
  local s = session({ objects = 20, players = 3, crates = true })
  s.copies[2].w.o[handle(s.copies[2], "Key5")].items[1] = { key = "Loot", class = "bucket" }
  s.copies[2].w.pl = { 90000, 0, 0 }
  s:run(6000)
  s:check()
end)

test("chaos: five players grab, bump, take and throw for two minutes on a bad connection, one leaves, one joins", function()
  for _ = 1, tonumber(os.getenv("CHAOS") or 3) do
    local s = session({ objects = 50, players = 5, crates = true })
    for k, v in pairs(BAD) do s.opts[k] = v end
    local n = s:check_items()
    local t = 0
    local function act()
      t = t + 1
      for id, c in pairs(s.copies) do
        local w = c.w
        w.pl = w.pl or { rnd(-500, 500), rnd(-500, 500), 0 }
        w.dir = (t % 90 == id * 7 or not w.dir) and rnd() * 6.28 or w.dir
        w.pl[1] = math.max(-900, math.min(900, w.pl[1] + math.cos(w.dir) * 4))
        w.pl[2] = math.max(-900, math.min(900, w.pl[2] + math.sin(w.dir) * 4))
        if rnd() < 0.02 then
          local near = {}
          for h, a in pairs(w.o) do if a.sim and not a.follow and Pose.dist2(a.p, w.pl) < 250 ^ 2 then near[#near + 1] = h end end
          local h = near[rnd(math.max(1, #near))]
          local r = rnd()
          if w.grab then w.grab = nil
          elseif r < 0.4 and h then w.grab = h
          elseif r < 0.55 and h then w:pick(h)
          elseif r < 0.8 and #near > 1 then
            local crate
            for _, k in ipairs(near) do if w.o[k].items then crate = k end end
            if crate and rnd() < 0.5 then w:put(h, crate) elseif crate then w:unpack(crate, rnd() < 0.5) end
          elseif #w.inv > 0 then w:throw() end
        end
      end
    end
    s:run(60000, act)
    -- one player empties their pockets and leaves in the middle of it
    local q = s.copies[4]
    while #q.w.inv > 0 do q.w:throw() end
    s:run(1500)
    if #q.w.inv > 0 then while #q.w.inv > 0 do q.w:throw() end s:run(1500) end
    s:leave(4)
    s:join(6)
    s:run(60000, act)
    for _, c in pairs(s.copies) do c.w.pl, c.w.grab = nil, nil end
    s:run(12000)
    s:check()
    s:check_items(n)
  end
end)

test("messages that are cut short or scrambled never raise an error", function()
  local s = session({ objects = 10, players = 2 })
  local samples = { O.ids(O.NEED, { 1, 2 }), O.claim(1, 1, true, 5), O.release(1, 5, true, { 1, 2, 3, 4, 5, 6 }), O.states(2, 5, { { id = 1, epoch = 1, pose = { 1, 2, 3, 4, 5, 6 } } }),
    O.remove_req(99, 5), O.bucket_req(200), O.spawn_req({ tmp = 1, sim = true, pose = { 0 / 0, 0, 0, 0, 0, 0 }, class = "bucket", data = "x" }) }
  for _, m in ipairs(samples) do
    for cut = 1, #m do s.copies[1].core:receive(2, m:sub(1, cut), s.now) end
    for _ = 1, 100 do local i = rnd(2, #m); s.copies[1].core:receive(2, m:sub(1, i - 1) .. string.char(rnd(0, 255)) .. m:sub(i + 1), s.now) end
  end
end)

test("a lift: the copy that runs it carries everything on it, for everybody", function()
  local loaded = 0
  for run = 1, 6 do
    local runner = run % 3 + 1
    local s = session({ objects = 40, players = 3, loss = 0.05 })
    local count, up = s:check(), 0
    for id, c in pairs(s.copies) do c.core.lifts = { { h = -1, moving = true, mine = id == runner, at = { 0, 0, 0 }, wide = 170, low = -50, high = 900 } } end
    local mine = s.copies[runner]
    local load = {}
    for id, o in pairs(mine.core.by_id) do local p = mine.w.o[o.h].p; if math.abs(p[1]) < 170 and math.abs(p[2]) < 170 then load[id] = p[3] end end
    if next(load) then loaded = loaded + 1 end
    s:run(600)                                    -- it takes over what lies there before anything moves (the one word about that can get lost: "rest")
    for id in pairs(load) do for n, c in pairs(s.copies) do local m = c.core.by_id[id].mode; if m ~= (n == runner and "mine" or "follow") and not (n ~= runner and m == "rest") then local o = c.core.by_id[id]; error("object " .. id .. " was not taken over when the lift started (copy " .. n .. ": " .. m .. ", runner " .. runner .. ", sim " .. tostring(o.sim) .. ", at " .. table.concat(o.pose, " ", 1, 3) .. ", others " .. s.copies[1].core.by_id[id].mode .. s.copies[1].core.by_id[id].owner .. ")") end end end
    s:run(4000, function()
      up = up + 1.5
      for id, z in pairs(load) do local a = mine.w.o[mine.core.by_id[id].h]; a.p[3], a.v, a.awake = z + up, { 0, 0, 0 }, true end
      for _, c in pairs(s.copies) do c.core.lifts[1].at[3] = up end
    end)
    for id in pairs(load) do for n, c in pairs(s.copies) do
      local o = c.core.by_id[id]
      if n ~= runner and o.mode ~= "follow" then error("copy " .. n .. " moves object " .. id .. " on the lift by itself (" .. o.mode .. ")") end
      if math.abs(c.w.o[o.h].p[3] - mine.w.o[mine.core.by_id[id].h].p[3]) > 40 then error("object " .. id .. " did not come along on copy " .. n) end
    end end
    for _, c in pairs(s.copies) do c.core.lifts = {} end
    s:run(9000)
    if s:check() ~= count then error("the lift lost something") end
  end
  assert(loaded >= 3, "hardly anything lay on the lift, the test is worth nothing")
end)

test("quiet world: almost nothing is sent", function()
  local s = session({ objects = 500, players = 2, warm = 4000 })
  s:check()
  s.bytes = 0
  s:run(10000)
  if s.bytes > 10 * 1000 then error("a world where nothing happens costs " .. s.bytes / 10 .. " bytes a second") end
end)

print(string.format("\n%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
