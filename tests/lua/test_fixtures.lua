-- Offline tests for shared doors, switches and lamps on a bad connection. Run with scripts/test-lua.sh.
local ROOT = arg[1]
package.path = ROOT .. "/src/lua/VotVMP/Scripts/?.lua;" .. package.path
local F = require("fixture_core")
local failed, passed = 0, 0
local function test(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if ok then passed = passed + 1; print("ok    " .. name) else failed = failed + 1; print("FAIL  " .. name .. "\n" .. err) end
end
local rnd = math.random
math.randomseed(tonumber(os.getenv("SEED") or 1))

-- A copy of a level: switches that turn on the lamp with the same number, doors that close by themselves.
local function level(n)
  local w = { s = {}, pos = {}, name = {}, close_at = {}, now = 0, pl = nil, applied = 0 }
  for i = 1, n do
    w.name[i] = (i % 3 == 0 and "door" or i % 3 == 1 and "switch" or "lamp") .. i
    w.pos[i] = { i * 1000, 0, 0 }; w.s[i] = "off"
  end
  function w.set(i, v)
    w.s[i] = v
    if i % 3 == 1 and w.s[i + 1] then w.s[i + 1] = v end                     -- the lamp follows its switch
    if i % 3 == 0 then w.close_at[i] = v == "on" and w.now + 3000 or nil end
  end
  function w.toggle(i) w.set(i, w.s[i] == "on" and "off" or "on") end
  function w.step(now) w.now = now; for i, t in pairs(w.close_at) do if now >= t then w.set(i, "off") end end
    if w.flicker then w.s[w.flicker] = rnd() < 0.5 and "on" or "off" end end
  w.api = { count = function() return n end, info = function(i) return w.name[i], w.pos[i] end, read = function(i) return w.s[i] end,
    apply = function(i, v) w.applied = w.applied + 1; if w.s[i] ~= v then w.set(i, v) end end, player = function() return w.pl end }
  return w
end
local function session(players, n, net)
  local s = { now = 100000, q = {}, last = {}, c = {}, net = net or {}, sent = 0 }
  function s.push(from, to, d)
    s.sent = s.sent + 1
    local at = s.now + (s.net.lag or 40) + rnd() * (s.net.jitter or 30) + (rnd() < (s.net.loss or 0) and 200 or 0)
    local k = from .. ">" .. to
    at = math.max(at, s.last[k] or 0); s.last[k] = at
    s.seq = (s.seq or 0) + 1
    s.q[#s.q + 1] = { at = at, seq = s.seq, from = from, to = to, d = d }
  end
  function s.add(id, copy_of)
    local w = level(n)
    if copy_of then for i = 1, n do w.s[i] = copy_of.s[i] end end
    local c = { id = id, w = w }
    s.c[id] = c
    c.core = F.new({ host = id == 1, me = id, world = w.api, send = function(to, d) s.push(id, id == 1 and to or 1, d) end })
    return c
  end
  function s.run(ms, each)
    local stop = s.now + ms
    while s.now < stop do
      s.now = s.now + 16
      if each then each() end
      local rest, due = {}, {}
      for _, m in ipairs(s.q) do if m.at <= s.now then due[#due + 1] = m else rest[#rest + 1] = m end end
      table.sort(due, function(a, b) if a.at ~= b.at then return a.at < b.at end return a.seq < b.seq end)
      s.q = rest
      for _, m in ipairs(due) do local c = s.c[m.to]; if c and s.c[m.from] then c.core:receive(m.from, m.d, s.now) end end
      for _, c in pairs(s.c) do c.w.step(s.now); c.core:update(s.now) end
    end
  end
  function s.check()
    for id, c in pairs(s.c) do for i = 1, n do
      if c.w.s[i] ~= s.c[1].w.s[i] then error(c.w.name[i] .. " is " .. c.w.s[i]:sub(-20) .. " on copy " .. id .. ", " .. s.c[1].w.s[i]:sub(-20) .. " on the host", 2) end
    end end
  end
  s.add(1); for id = 2, players do s.add(id) end
  s.run(1000)
  return s
end
local BAD = { lag = 80, jitter = 90, loss = 0.15 }

test("a switch used by one player switches the lamp for all", function()
  local s = session(4, 30)
  s.c[2].w.pl = { 7000, 0, 0 }; s.c[2].w.toggle(7)
  s.run(1500)
  for _, c in pairs(s.c) do assert(c.w.s[7] == "on" and c.w.s[8] == "on") end
  s.c[1].w.pl = { 7000, 0, 0 }; s.c[1].w.toggle(7); s.run(1500)
  for _, c in pairs(s.c) do assert(c.w.s[7] == "off" and c.w.s[8] == "off") end
end)
test("somebody who joins later finds everything as it is", function()
  local s = session(2, 30)
  s.c[2].w.pl = { 7000, 0, 0 }; s.c[2].w.toggle(7); s.run(1000)
  s.add(3); s.run(1000); s.check(); assert(s.c[3].w.s[8] == "on")
end)
test("a door that closes by itself does not flap", function()
  local s = session(4, 30, BAD)
  s.c[2].w.pl, s.c[3].w.pl = { 9000, 0, 0 }, { 9100, 0, 0 }
  s.c[2].w.toggle(9); s.run(2000)
  for _, c in pairs(s.c) do assert(c.w.s[9] == "on"); c.w.applied = 0 end
  s.run(8000); s.check()
  for _, c in pairs(s.c) do assert(c.w.s[9] == "off"); assert(c.w.applied <= 2, "flapped " .. c.w.applied) end
end)
test("two players work the same switch at the same moment", function()
  for _ = 1, 200 do
    local s = session(3, 12, BAD)
    s.c[2].w.pl, s.c[3].w.pl = { 7000, 0, 0 }, { 7000, 0, 0 }
    s.c[2].w.toggle(7); s.run(rnd(0, 300)); s.c[3].w.toggle(7); s.run(rnd(0, 300)); if rnd() < 0.5 then s.c[2].w.toggle(7) end
    s.run(6000); s.check()
  end
end)
test("chaos: four players on a bad connection use everything in reach for two minutes", function()
  for _ = 1, tonumber(os.getenv("CHAOS") or 5) do
    local s = session(5, 45, BAD)
    s.run(120000, function()
      for _, c in pairs(s.c) do
        c.w.pl = c.w.pl or { rnd(1, 45) * 1000, 0, 0 }
        c.w.pl[1] = math.max(0, math.min(46000, c.w.pl[1] + rnd(-60, 60)))
        if rnd() < 0.01 then local i = math.floor(c.w.pl[1] / 1000 + 0.5); if i >= 1 and i <= 45 and i % 3 ~= 2 then c.w.toggle(i) end end
      end
    end)
    s.run(9000); s.check()
  end
end)
test("what changes on a joined copy far from its player is put back", function()
  local s = session(3, 30)
  s.c[2].w.pl = { 100000, 0, 0 }; s.c[2].w.toggle(7); s.run(3000); s.check(); assert(s.c[1].w.s[7] == "off")
end)
test("a flickering lamp does not flood the connection", function()
  local s = session(3, 30)
  s.c[2].w.pl = { 5000, 0, 0 }; s.c[2].w.flicker = 5; s.run(5000); s.sent = 0; s.run(20000)
  assert(s.sent < 60, "sent " .. s.sent)
end)
test("something that appears in a different state on a joined copy is put into the host's state", function()
  local s = session(3, 9)
  for id, c in pairs(s.c) do c.core:remove("door9"); c.w.s[9] = id == 2 and "on" or "off"; c.w.close_at[9] = nil end
  for _, c in pairs(s.c) do c.core:add(9, "door9", c.w.pos[9]); c.core:refresh("door9") end
  s.run(1500); s.check(); assert(s.c[2].w.s[9] == "off")
end)
test("what a player uses is told at once, however much there is around", function()
  local s = session(3, 30)
  local w = s.c[2].w; for i = 1, 30 do w.pos[i] = { 5000 + i, 0, 0 } end
  w.pl = { 5000, 0, 0 }; s.run(3000); w.looked_at = function() return "switch7" end; s.run(200); w.toggle(7); s.run(400)
  assert(s.c[1].w.s[7] == w.s[7], "host has not heard")
end)
test("a state with a picture in it, far longer than any other, reaches everybody from a joined copy and from the host", function()
  local s = session(3, 30)
  s.c[2].w.pl = { 4000, 0, 0 }
  local picture = string.rep("137,80,", 40000)                    -- 280 KB
  s.c[2].w.s[4] = picture .. "a"
  s.run(1500); s.check()
  assert(s.c[3].w.s[4] == picture .. "a")
  s.c[1].w.s[7] = picture .. "b"
  s.run(1500); s.check()
  assert(s.c[3].w.s[7] == picture .. "b")
end)
test("an undisturbed level sends nothing", function()
  local s = session(4, 500); s.sent = 0; s.run(20000); assert(s.sent == 0)
end)
test("damaged messages raise no error and change nothing", function()
  local s = session(2, 10)
  local m = string.pack("<BI4s2s4", F.REPORT, 1, "switch7", "on")
  for cut = 1, #m - 1 do s.c[1].core:receive(2, m:sub(1, cut), s.now) end
  s.c[1].core:receive(2, string.pack("<BI4s2s4", F.REPORT, 1, "nothing", "on"), s.now)
  s.run(500); s.check(); assert(s.c[1].w.s[7] == "off")
end)
print(string.format("\n%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
