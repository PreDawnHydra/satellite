-- Offline tests for what TVs and radios play, on a slow connection. Run with scripts/test-lua.sh.
local ROOT = arg[1]
package.path = ROOT .. "/src/lua/VotVMP/Scripts/?.lua;" .. package.path
local Mc = require("media_core")
local failed, passed = 0, 0
local function test(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if ok then passed = passed + 1; print("ok    " .. name) else failed = failed + 1; print("FAIL  " .. name .. "\n" .. err) end
end
math.randomseed(tonumber(os.getenv("SEED") or 1))
local rnd = math.random
local LENGTH = { a = 20, b = 40, c = 60 }

-- One copy of the game with one TV: opening takes a moment, and after the end the game picks the next at random.
local function copy(s, id, files)
  local c = { tv = { file = "", play = false, t = 0, mode = 2, vol = 1 }, files = files or { "a", "b", "c" }, there = true, opened = 0, sought = 0 }
  local tv = c.tv
  function c.open(f, play) tv.file, tv.t, tv.play, tv.want, tv.ready = f, 0, false, play, s.now + 200 + rnd(500); c.opened = c.opened + 1; tv.frozen = false end
  function c.has(f) for _, x in ipairs(c.files) do if x == f then return true end end end
  function c.tick(ms)
    if tv.ready then if s.now >= tv.ready then tv.ready = nil; tv.play = tv.want end return end
    if tv.play and c.mute then tv.play = false end
    if tv.play and not tv.frozen then
      tv.t = tv.t + ms / 1000
      if c.linux and tv.t >= LENGTH[tv.file] then tv.t = LENGTH[tv.file]; tv.frozen = true
      elseif tv.t >= LENGTH[tv.file] then
        tv.play, tv.t = false, 0
        if tv.mode == 2 then c.open(c.files[rnd(#c.files)], true) end
      end
    end
  end
  local w = {}
  function w.list() return c.there and { "ch0" } or {} end
  function w.own() return (c.page or 0) > s.now end
  function w.read() if tv.ready or not c.there then return nil end
    return { file = tv.file, url = false, play = tv.play, t = tv.t, dur = LENGTH[tv.file] or 0, who = "7", mode = tv.mode, vol = tv.vol } end
  function w.apply(_, st, what)
    if what == "open" then if not c.has(st.file) then return false end c.open(st.file, st.play)
    elseif what == "play" then tv.play = st.play
    elseif what == "seek" and c.linux then tv.frozen = true; c.sought = c.sought + 1
    elseif what == "seek" then tv.t = st.t + (st.play and (s.now - st.at) / 1000 or 0); c.sought = c.sought + 1
    else tv.mode, tv.vol = st.mode, st.vol end
    return true
  end
  c.core = Mc.new({ world = w, keeps = function() return s.keeper == id end, send = function(d) s.send(id, d) end })
  return c
end
local function session(n)
  local s = { now = 0, q = {}, c = {}, keeper = 1, sent = 0 }
  function s.send(from, d)
    s.sent = s.sent + 1
    for id in pairs(s.c) do if id ~= from and (from == s.keeper or id == s.keeper) then s.q[#s.q + 1] = { at = s.now + 40 + rnd(60), to = id, from = from, d = d } end end
  end
  function s.run(ms) local stop = s.now + ms
    while s.now < stop do s.now = s.now + 16
      for i = #s.q, 1, -1 do local m = s.q[i]; if m.at <= s.now then table.remove(s.q, i); if s.c[m.to] then s.c[m.to].core:receive(m.from, m.d, s.now) end end end
      for _, c in pairs(s.c) do c.tick(16); c.core:update(s.now) end end end
  function s.same(why)
    local a = s.c[s.keeper].tv
    for id, c in pairs(s.c) do local b = c.tv
      assert(a.file == b.file and a.play == b.play and math.abs(a.t - b.t) < 2.5,
        string.format("%s: %s %s %.1f, copy %d %s %s %.1f", why, a.file, a.play, a.t, id, b.file, b.play, b.t)) end end
  for id = 1, n do s.c[id] = copy(s, id) end
  s.run(1000)
  return s
end
local function use(s, id, fn) s.c[id].page = s.now + 3000; fn(s.c[id]) end

test("a video started by any player plays for all", function()
  for id = 1, 3 do local s = session(3); use(s, id, function(c) c.open("c", true) end); s.run(9000); s.same("started by " .. id); assert(s.c[1].tv.file == "c" and s.c[1].tv.play) end
end)
test("pause, going on and jumping", function()
  local s = session(3); use(s, 2, function(c) c.open("c", true) end); s.run(8000)
  use(s, 3, function(c) c.tv.play = false end); s.run(3000); s.same("paused"); assert(not s.c[1].tv.play)
  use(s, 1, function(c) c.tv.play = true end); s.run(3000); s.same("goes on"); assert(s.c[2].tv.play)
  use(s, 2, function(c) c.tv.t = 40 end); s.run(7000); s.same("jumped"); assert(s.c[1].tv.t > 40)
end)
test("what comes next is the same for all, for an hour", function()
  local s = session(4); use(s, 2, function(c) c.open("a", true) end)
  local together, looks = 0, 0
  for _ = 1, 360 do s.run(10000); looks = looks + 1; if pcall(s.same, "") then together = together + 1 end end
  assert(together / looks > 0.8, together .. " of " .. looks)
  assert(s.sent < 3600 * 2, "too much is sent: " .. s.sent)
end)
test("nothing jumps while it plays quietly", function()
  local s = session(3); use(s, 1, function(c) c.open("c", true) end); s.run(9000)
  local o, j = s.c[2].opened, s.c[2].sought; s.run(35000); s.same("quiet"); assert(s.c[2].opened == o and s.c[2].sought == j)
end)
test("a player who joins hears what plays, at the right place", function()
  local s = session(2); use(s, 2, function(c) c.open("c", true) end); s.run(15000)
  s.c[3] = copy(s, 3); s.run(12000); s.same("joined"); assert(s.c[3].tv.t > 20)
end)
test("a player without the file spoils nothing, keeper or not", function()
  for lacks = 1, 2 do
    local s = session(1); s.c[1].files = lacks == 1 and { "a" } or { "a", "b", "c" }
    s.c[2] = copy(s, 2, lacks == 2 and { "a" } or nil); s.c[3] = copy(s, 3); s.run(1000)
    use(s, 3, function(c) c.open("c", true) end); s.run(20000)
    assert(s.c[3].tv.file == "c" and s.c[3].tv.play and s.c[3].tv.t > 15 and s.c[lacks].tv.file == "")
  end
end)
test("the volume and what comes next", function()
  local s = session(2); use(s, 2, function(c) c.open("c", true) end); s.run(8000)
  use(s, 2, function(c) c.tv.mode, c.tv.vol = 1, 0.3 end); s.run(2000); assert(s.c[1].tv.mode == 1 and math.abs(s.c[1].tv.vol - 0.3) < 0.01)
end)
test("the TV may be tuned in a moment after the video is told", function()
  local s = session(2); s.c[1].there = false; s.run(1000); use(s, 2, function(c) c.open("c", true) end); s.run(5000); s.c[1].there = true; s.run(12000); s.same("late")
end)
test("a TV taken off its channel is forgotten", function()
  local s = session(2); use(s, 2, function(c) c.open("c", true) end); s.run(8000)
  for _, c in pairs(s.c) do c.there = false; c.tv.file, c.tv.play, c.tv.t = "", false, 0 end
  s.run(30000); for _, c in pairs(s.c) do c.there = true; assert(not next(c.core.state)) end
  s.run(8000); assert(s.c[1].tv.file == "" and s.c[2].tv.file == "")
end)
test("another keeper takes over", function()
  local s = session(3); use(s, 3, function(c) c.open("c", true) end); s.run(8000); s.c[1] = nil; s.keeper = 2; s.run(10000); s.same("new keeper"); assert(s.c[2].tv.file == "c")
end)
test("a copy on Linux, where jumping freezes the video, holds up nobody", function()
  for linux = 1, 2 do
    local s = session(3); s.c[linux].linux = true
    use(s, 3, function(c) c.open("c", true) end); s.run(8000)
    use(s, 3, function(c) c.tv.t = 30 end); s.run(9000)
    assert(s.c[3].tv.play and s.c[3].tv.t > (linux == 2 and 38 or 5), "3 is at " .. s.c[3].tv.t)
    local x = s.c[linux]; assert(x.tv.play and not x.tv.frozen and x.sought >= 1 and x.sought <= 2, string.format("copy %d: play %s frozen %s sought %d at %.1f", linux, x.tv.play, x.tv.frozen, x.sought, x.tv.t))
    local n = x.sought
    local o = s.c[linux].opened; s.run(15000); assert(x.opened == o and x.sought == n)
  end
end)
test("the keeper's own jump on Linux, and a keeper that cannot play the file at all", function()
  local s = session(2); s.c[1].linux = true
  use(s, 1, function(c) c.open("c", true) end); s.run(8000); use(s, 1, function(c) c.tv.frozen = true end); s.run(20000)
  assert(s.c[2].tv.t > 20 and s.c[2].sought == 0, "pulled back")
  s = session(3); s.c[1].mute = true; use(s, 2, function(c) c.open("c", true) end); s.run(20000)
  for id = 2, 3 do assert(s.c[id].tv.play and s.c[id].tv.t > 15, id .. " stopped") end
end)
test("damaged messages do nothing", function()
  local s = session(2)
  local good = Mc.pack("ch0", { file = "c", play = true, t = 3, dur = 60, who = "7" })
  assert(Mc.unpack(good))
  for i = 0, #good - 1 do assert(not Mc.unpack(good:sub(1, i))) end
  for _ = 1, 3000 do local d = good:sub(1, 1); for _ = 2, 2 + rnd(40) do d = d .. string.char(rnd(256) - 1) end; s.c[1].core:receive(2, d, s.now); s.c[2].core:receive(1, d, s.now) end
  s.run(3000)
  assert(not Mc.unpack(Mc.pack("ch0", { file = "c", play = true, t = 0 / 0, dur = 60 })))
end)
print(string.format("%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
