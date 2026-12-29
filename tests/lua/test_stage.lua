-- Offline tests for creatures and event actors: several simulated games, messages delayed at random.
local ROOT = arg[1]
package.path = ROOT .. "/src/lua/VotVMP/Scripts/?.lua;" .. package.path
local St = require("stage_core")
local SEED = tonumber(os.getenv("SEED") or "") or 1
local failed, passed = 0, 0
local function test(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if ok then passed = passed + 1; print("ok    " .. name) else failed = failed + 1; print("FAIL  " .. name .. "\n" .. err) end
end

-- One simulated game: actors are tables; a "real" one walks by itself, a husk must not.
local function game()
  local g = { actors = {}, n = 0, calls = {} }
  local w = {}
  function g.make(class, husk, pose, name) g.n = g.n + 1; g.actors[g.n] = { class = class, husk = husk, pose = { table.unpack(pose) }, state = "", name = name or "", dirty = true }; return g.n end
  function w.spawn(class, husk, pose, bytes) local h = g.make(class, husk, pose); g.actors[h].state = bytes; return h end
  function w.find(class, name) for h, a in pairs(g.actors) do if a.class == class and a.name == name then return h end end end
  function w.husk(h, on) g.actors[h].husk = on end
  function w.destroy(h) g.actors[h] = nil end
  function w.pose(h) local a = g.actors[h]; return a and { table.unpack(a.pose) } end
  function w.set_pose(h, p) local a = g.actors[h]; assert(a.husk, "a real one is never moved from outside"); a.pose = { table.unpack(p) } end
  function w.export(h, full) local a = g.actors[h]; if full or a.dirty then a.dirty = false; return a.state end return "" end
  function w.apply(h, bytes) local a = g.actors[h]; a.state = bytes end
  function w.call(h, fn, params, visitor) g.calls[#g.calls + 1] = { h = h, fn = fn, params = params, real = not g.actors[h].husk, visitor = visitor } end
  function w.set_flag(h, name, on) g.actors[h][name] = on end
  g.w = w
  return g
end

local function session(n, max_delay, loss)
  local s = { host = 1, now = 1000, games = {}, cores = {}, wire = {}, dead = {}, seq = {}, places = {} }
  local rnd = SEED * 7919
  function s.random(k) rnd = (rnd * 1103515245 + 12345) & 0x7FFFFFFF; return (rnd >> 8) % k + 1 end
  local function post(from, to, d, reliable)
    if not reliable and s.random(100) <= (loss or 0) then return end
    local at = s.now + s.random(max_delay or 1)
    if reliable then local k = from .. ">" .. to; at = math.max(at, s.seq[k] or 0); s.seq[k] = at end      -- in order
    s.wire[#s.wire + 1] = { at = at, from = from, to = to, d = d, n = #s.wire }
    s.order = (s.order or 0) + 1; s.wire[#s.wire].n = s.order
  end
  function s.join(i)
    s.games[i] = s.games[i] or game()
    s.cores[i] = St.new({ host = i == 1, me = i, world = s.games[i].w, random = s.random,
      place = function(j) return s.places[j] end, loyal = function(c) return c:find("helper") ~= nil end, device = function(c) return c:find("puzzle") ~= nil end,
      living = function() local t = {}; for j in pairs(s.cores) do if not s.dead[j] then t[#t + 1] = j end end table.sort(t); return t end,
      send = function(to, d, reliable, except)
        if i ~= s.host then return post(i, s.host, d, reliable) end
        if to == "all" then for j in pairs(s.cores) do if j ~= i and j ~= except then post(i, j, d, reliable) end end else post(i, to, d, reliable) end
      end })
  end
  function s.run(ms)
    for _ = 1, ms // 10 do
      s.now = s.now + 10
      local due, keep = {}, {}
      for _, m in ipairs(s.wire) do if m.at <= s.now then due[#due + 1] = m else keep[#keep + 1] = m end end
      s.wire = keep
      table.sort(due, function(a, b) if a.at ~= b.at then return a.at < b.at end return a.n < b.n end)
      for _, m in ipairs(due) do if s.cores[m.to] and (m.from == s.host or s.cores[m.from]) then s.cores[m.to]:receive(m.to == s.host and m.from or nil, m.d, s.now) end end
      for _, g in pairs(s.games) do for _, a in pairs(g.actors) do if not a.husk and a.walks then a.pose[1] = a.pose[1] + 1 end end end
      for _, c in pairs(s.cores) do c:update(s.now) end
    end
  end
  for i = 1, n do s.join(i) end
  -- everywhere the same actors, exactly one of each real, at the same place once things are quiet
  function s.check(expect)
    for _, g in pairs(s.games) do for _, a in pairs(g.actors) do a.walks = false end end
    for i = 1, 9 do s.places[i] = nil end               -- nobody to turn to any more: ownership settles
    s.run(6000)
    local ref = {}
    for id, o in pairs(s.cores[1].items) do ref[id] = o end
    local count = 0 for _ in pairs(ref) do count = count + 1 end
    if expect then assert(count == expect, "expected " .. expect .. ", host has " .. count) end
    for i, c in pairs(s.cores) do
      local k = 0
      for id, o in pairs(c.items) do
        k = k + 1
        assert(ref[id], "player " .. i .. " has one the host does not")
        assert(o.owner == ref[id].owner, "different owners"); assert(s.cores[o.owner].items[id], "its owner does not have it")
        local a = s.games[i].actors[o.h]
        assert(a, "no actor for it at player " .. i)
        assert(a.husk == (o.owner ~= i), "player " .. i .. ": husk where it should be real, or the reverse")
        local b = s.games[1].actors[ref[id].h]
        assert(math.abs(a.pose[1] - b.pose[1]) < 0.03, ("different places: id %d owner %d, player %d sees %.2f (epoch %d) host %.2f (epoch %d), owner has %.2f"):format(id, o.owner, i, a.pose[1], o.epoch, b.pose[1], ref[id].epoch, s.games[o.owner].actors[s.cores[o.owner].items[id].h].pose[1]))
        assert(a.state == b.state, "different states")
      end
      assert(k == count, "player " .. i .. " has " .. k .. " of " .. count)
      local real = 0 for _ in pairs(s.games[i].actors) do real = real + 1 end
      if not s.extra then assert(real == count, "player " .. i .. ": leftovers, " .. real .. " actors for " .. count) end
    end
  end
  function s.appear(i, class, pawn, world, parent)
    local h = s.games[i].make(class, false, { s.random(500), 0, 0, 0, 0, 0, 0, 0, 0 }); s.games[i].actors[h].walks = true; s.games[i].actors[h].state = "s" .. h
    return s.cores[i]:appeared(h, class, "", St.MADE, pawn, world, s.now, parent)
  end
  return s
end
local BEAST = "/Game/objects/beast.beast_C"

test("what one player's game starts, everybody sees once, with one owner", function()
  local s = session(4, 80, 5); s.appear(3, BEAST, true, false); s.appear(1, BEAST, true, false); s.run(3000); s.check(2)
end)
test("what the world starts goes to any living player, and not always the host", function()
  local s, who = session(4, 80), {}
  for _ = 1, 40 do local o = s.appear(1, BEAST, true, true); s.run(200); who[o.owner] = (who[o.owner] or 0) + 1 end
  for i = 1, 4 do assert((who[i] or 0) >= 3, "player " .. i .. " was picked " .. (who[i] or 0) .. " times of 40") end
  s.check(40)
end)
test("something that turns up right beside a player is after that one", function()
  local s = session(4, 40); s.places = { { 90000, 0, 0 }, { 80000, 0, 0 }, { 1500, 0, 0 }, { 70000, 0, 0 } }
  for _ = 1, 10 do assert(s.appear(1, BEAST, true, true).owner == 3) end
end)
test("a dead player is never picked, and hands creatures on", function()
  local s = session(3, 60); s.dead[2] = true
  for _ = 1, 20 do assert(s.appear(1, BEAST, true, true).owner ~= 2) end
  local o = s.appear(3, BEAST, true, false); s.run(500); s.dead[3] = true; s.cores[1]:player_out(3, false); s.run(500)
  for _, q in pairs(s.cores[1].items) do assert(q.owner == 1) end
  s.check(21); assert(o)
end)
test("a body and its mind stay together and go together", function()
  local s = session(3, 60); local body = s.appear(3, "/Game/objects/body.body_C", false, false); local mind = s.appear(3, BEAST, true, false, body); s.run(500)
  s.dead[3] = true; s.cores[1]:player_out(3, false); s.run(500)
  local now = s.cores[1].items[body.id]; assert(now and now.owner ~= 3, "handed on"); assert(not s.cores[1].items[mind.id], "its mind is made anew by the next owner"); s.check(1)
end)
local HELPER = "/Game/objects/helper.helper_C"
local function hunt(places)
  local s = session(3, 40); s.places = places
  local o = s.appear(1, BEAST, true, false); s.games[1].actors[o.h].walks = false; s.games[1].actors[o.h].pose = { 0, 0, 0, 0, 0, 0, 0, 0, 0 }
  s.run(300); return s, o
end
test("a creature turns to somebody clearly nearer, after a moment, not at once", function()
  local s, o = hunt({ { 3000, 0, 0 }, { 9000, 0, 0 }, { 9000, 0, 0 } }); s.run(6000); assert(o.owner == 1)
  s.places[2] = { 800, 0, 0 }; s.run(1500); assert(o.owner == 1, "too hasty"); s.run(2500); assert(o.owner == 2, "should have turned"); s.check(1)
end)
test("somebody running past does not distract it", function()
  local s, o = hunt({ { 3000, 0, 0 }, { 9000, 0, 0 }, { 9000, 0, 0 } }); s.places[2] = { 800, 0, 0 }; s.run(1500); s.places[2] = { 9000, 0, 0 }; s.run(4000); assert(o.owner == 1)
end)
test("two players dancing around it do not make it flip back and forth", function()
  local s, o = hunt({ { 1000, 0, 0 }, { 1100, 0, 0 }, { 9000, 0, 0 } }); local turns, was = 0, o.owner
  for i = 1, 60 do local a, b = s.random(1500) + 450, s.random(1500) + 450; s.places[1], s.places[2] = { a, 0, 0 }, { b, 0, 0 }; s.run(500); if o.owner ~= was then turns, was = turns + 1, o.owner end end
  assert(turns <= 3, turns .. " turns in 30 seconds"); s.check(1)
end)
test("it does not let go of somebody it has reached", function()
  local s, o = hunt({ { 380, 0, 0 }, { 40, 0, 0 }, { 9000, 0, 0 } }); s.run(10000); assert(o.owner == 1)
end)
test("whoever hurts it gets its attention, and keeps it for a while; the blow lands first", function()
  local s, o = hunt({ { 1000, 0, 0 }, { 9000, 0, 0 }, { 2500, 0, 0 } })
  s.cores[3]:touched(s.cores[3].items[o.id].h, "addDamage", "damage=5", s.now); s.run(400); assert(o.owner == 1 and #s.games[1].calls == 1 and s.games[1].calls[1].real)
  assert(s.games[1].calls[1].visitor, "the owner's copy must know that somebody else did it: no screen may open there")
  s.cores[3]:touched(s.cores[3].items[o.id].h, "set leaveSoon", "1", s.now); s.run(400)
  assert(s.games[1].actors[o.h].leaveSoon == true and #s.games[1].calls == 1, "a switch turned by somebody else does not reach the owner")
  s.run(1500); assert(o.owner == 3, "should be angry"); s.run(5000); assert(o.owner == 3, "forgot too soon"); s.run(20000); assert(o.owner == 1, "back to the nearer one in the end"); s.check(1)
end)
test("the host hurting a joined player's creature works the same way", function()
  local s, o = hunt({ { 2500, 0, 0 }, { 1000, 0, 0 }, { 9000, 0, 0 } }); s.run(5000); assert(o.owner == 2)
  s.run(5000); s.cores[1]:touched(o.h, "damageByPlayer", "", s.now); s.run(1500); assert(o.owner == 1 and #s.games[2].calls == 1); s.check(1)
end)
test("only looking at or using it is no attack", function()
  local s, o = hunt({ { 1000, 0, 0 }, { 9000, 0, 0 }, { 2500, 0, 0 } }); s.cores[3]:touched(s.cores[3].items[o.id].h, "player_use", "", s.now); s.run(3000); assert(o.owner == 1)
end)
test("a target that dies or goes to another place is given up at once", function()
  local s, o = hunt({ { 1000, 0, 0 }, { 20000, 0, 0 }, { 30000, 0, 0 } }); s.dead[1] = true; s.run(1000); assert(o.owner == 2, "nearest of the living"); s.places[2] = nil; s.run(1000); assert(o.owner == 3); s.check(1)
end)
test("helpers follow whoever told them something last, never the nearest", function()
  local s = session(3, 40); s.places = { { 3000, 0, 0 }, { 10, 0, 0 }, { 9000, 0, 0 } }; local o = s.appear(1, HELPER, true, false); s.games[1].actors[o.h].walks = false
  s.run(15000); assert(o.owner == 1); s.cores[3]:touched(s.cores[3].items[o.id].h, "actionOptionIndex", "index=2", s.now); s.run(500)
  assert(o.owner == 3); assert(#s.games[3].calls == 1 and s.games[3].calls[1].real, "carried out by the one who asked"); assert(not s.games[3].calls[1].visitor, "their own doing: screens open here"); assert(#s.games[1].calls == 0); s.check(1)
end)
test("a device in the level belongs to whoever used it last, and is never made anew", function()
  local s = session(3); s.extra = true; local PUZZLE = "/Game/objects/puzzle.puzzle_C"
  for i = 1, 3 do s.games[i].make(PUZZLE, false, { 5, 0, 0, 0, 0, 0, 0, 0, 0 }, "puzzle_1"); s.games[i].actors[1].state = "layout" .. i end
  local o = s.cores[1]:appeared(1, PUZZLE, "puzzle_1", St.STANDING, false, false, s.now); s.run(500)
  s.cores[3]:touched(s.cores[3].items[o.id].h, "player_use", "", s.now); s.run(500)
  assert(o.owner == 3 and #s.games[3].calls == 1 and s.games[3].calls[1].real and s.games[3].actors[1].state == "layout1", "same puzzle, now run by its user"); s.check(1)
end)
test("creatures the level itself placed stay with the host", function()
  local s = session(2); s.places = { { 9000, 0, 0 }, { 500, 0, 0 } }; s.extra = true
  for i = 1, 2 do s.games[i].make(BEAST, false, { 5, 0, 0, 0, 0, 0, 0, 0, 0 }, "beast_7") end
  local o = s.cores[1]:appeared(1, BEAST, "beast_7", St.STANDING, true, false, s.now); s.run(9000); assert(o.owner == 1); s.dead[1] = true; s.cores[1]:player_out(1, false); s.run(3000); assert(o.owner == 1); assert(s.games[2].actors[1], "never destroyed")
end)
test("everybody dead: creatures stay where they are", function()
  local s = session(2, 60); s.appear(2, BEAST, true, false); s.run(300); s.dead[1], s.dead[2] = true, true; s.cores[1]:player_out(2, false); s.run(300); s.check(1)
end)
test("a player who leaves: creatures go to others, their other things end", function()
  local s = session(3, 60); s.appear(3, BEAST, true, false); s.appear(3, "/Game/objects/light.light_C", false, false); s.run(500)
  s.cores[3], s.games[3] = nil, nil; s.cores[1]:player_out(3, true); s.run(500); s.check(1)
end)
test("somebody who joins late gets everything there is", function()
  local s = session(2, 60); for _ = 1, 5 do s.appear(1, BEAST, true, true) end s.appear(2, BEAST, true, false); s.run(1000)
  s.join(3); s.cores[3].send(nil, string.char(St.READY), true); s.run(1000); s.check(6)
end)
test("touching a husk reaches the owner's real one, not the husk", function()
  local s = session(3, 60); local o = s.appear(2, BEAST, true, false); s.run(500)
  s.cores[3]:touched(s.cores[3].items[o.id].h, "addDamage", "damage=5", s.now); s.run(500)
  assert(#s.games[2].calls == 1 and s.games[2].calls[1].real and s.games[2].calls[1].params == "damage=5"); assert(#s.games[1].calls == 0 and #s.games[3].calls == 0)
end)
test("nobody can report on, move or remove what is not theirs", function()
  local s = session(3); local o = s.appear(1, BEAST, true, false); s.run(300)
  s.cores[1]:receive(3, string.pack("<BI4", St.GONE, o.id), s.now); s.cores[1]:receive(3, string.pack("<BI4", St.STATE, o.id) .. "bad", s.now)
  s.cores[1]:receive(3, string.pack("<BI4BB", St.OWNER, o.id, 3, 1) .. ("\0"):rep(36), s.now)
  local fake = { id = 2 << 24 | 9, owner = 2, kind = 1, pawn = true, class = BEAST, name = "", last = { 0, 0, 0, 0, 0, 0, 0, 0, 0 } }
  s.cores[1]:receive(3, St.new_message(fake, ""), s.now); s.run(300); s.check(1); assert(o.owner == 1)
end)
test("damaged messages are refused without harm", function()
  local s = session(2); local o = s.appear(1, BEAST, true, false); s.run(300)
  local good = St.new_message({ id = 2 << 24 | 9, owner = 2, kind = 1, pawn = true, class = BEAST, name = "x", last = { 0, 0, 0, 0, 0, 0, 0, 0, 0 } }, "abc")
  for i = 1, #good - 4 do s.cores[1]:receive(2, good:sub(1, i), s.now) end
  for k = 64, 72 do for n = 0, 12 do s.cores[1]:receive(2, string.char(k) .. ("\255"):rep(n), s.now); s.cores[2]:receive(nil, string.char(k) .. ("\255"):rep(n), s.now) end end
  assert(not St.read_new(St.new_message({ id = 1, owner = 2, kind = 1, class = "/Script/Engine.Actor", name = "", last = { 0, 0, 0, 0, 0, 0, 0, 0, 0 } }, "")))
  s.run(300); s.check(1); assert(o)
end)
test("a level actor performs for one player and belongs to everybody again afterwards", function()
  local s = session(2); s.extra = true
  for i = 1, 2 do s.games[i].make("/Game/objects/gate.gate_C", false, { 5, 0, 0, 0, 0, 0, 0, 0, 0 }, "gate_7") end
  local o = s.cores[2]:appeared(1, "/Game/objects/gate.gate_C", "gate_7", St.STANDING, false, false, s.now); o.release = true
  s.run(500); assert(s.games[1].actors[1].husk and not s.games[2].actors[1].husk); s.run(62000)
  assert(not s.games[1].actors[1].husk and not s.games[2].actors[1].husk); assert(next(s.cores[1].items) == nil and next(s.cores[2].items) == nil)
end)
local function own(s, i)
  local t = {}; for id, o in pairs(s.cores[i].items) do if o.owner == i then t[#t + 1] = id end end
  table.sort(t); return #t > 0 and s.cores[i].items[t[s.random(#t)]] or nil
end
test("long random run: appearing, vanishing, dying, leaving, joining under loss and delay", function()
  for round = 1, 15 do
    SEED = SEED + 1
    local s, free = session(5, 150, 10), {}
    for i = 1, 5 do s.places[i] = { 0, 0, 0 } end
    for _ = 1, 120 do
      s.places[s.random(5)] = { s.random(8000), s.random(3000), 0 }
      local i = s.random(5); local r = s.random(100)
      if not s.cores[i] then if r < 40 then s.games[i] = nil; s.dead[i] = nil; s.join(i); s.cores[i].serial = s.random(0xFFFFF); s.cores[i].send(nil, string.char(St.READY), true) end
      elseif r <= 40 then s.appear(i, BEAST, s.random(3) > 1, i == 1 and s.random(2) == 1, s.random(3) == 1 and own(s, i) or nil)
      elseif r <= 65 then for h, a in pairs(s.games[i].actors) do if not a.husk and a.walks then s.games[i].actors[h] = nil; s.cores[i]:gone(h); break end end
      elseif r <= 75 then s.dead[i] = not s.dead[i] or nil; if s.dead[i] then s.cores[1]:player_out(i, false) end
      elseif r <= 80 and i ~= 1 then s.cores[i], s.games[i] = nil, nil; local keep = {}; for _, m in ipairs(s.wire) do if m.from ~= i and m.to ~= i then keep[#keep + 1] = m end end s.wire = keep; s.cores[1]:player_out(i, true) end
      s.run(s.random(20) * 10)
    end
    local ok, err = pcall(s.check); assert(ok, "round " .. round .. " seed " .. SEED .. ": " .. tostring(err)); assert(free)
  end
end)
test("the keeper leaves the level: what is on the stage goes on at the next one, and new things too", function()
  for round = 1, 20 do
    local s = session(4, 60, 5)
    for _ = 1, 8 do s.appear(1, BEAST, true, true) end
    s.appear(3, BEAST, true, false); s.run(800)
    local before = s.cores[1].count
    s.cores[1], s.games[1] = nil, nil
    local rest = {}; for _, m in ipairs(s.wire) do if m.from ~= 1 and m.to ~= 1 then rest[#rest + 1] = m end end s.wire = rest
    s.host = 2; s.cores[2].host = true; s.cores[2]:player_out(1, true); s.run(800)
    assert(s.cores[2].count == before, "round " .. round .. ": " .. s.cores[2].count .. " of " .. before)
    s.appear(2, BEAST, true, true); s.appear(4, BEAST, true, false); s.run(800)
    s.cores[1], s.games[1] = s.cores[2], s.games[2]            -- check() compares with number 1
    s.cores[2], s.games[2] = nil, nil
    local a, b = s.cores[1], 0
    for i, c in pairs(s.cores) do
      local n = 0
      for id, o in pairs(c.items) do n = n + 1; assert(a.items[id] and a.items[id].owner == o.owner and o.owner ~= 1); assert(s.games[i].actors[o.h].husk == (o.owner ~= c.me)) end
      assert(n == before + 2, n .. " of " .. before + 2); b = b + 1
    end
    assert(b == 3)
  end
end)
print(string.format("\n%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
