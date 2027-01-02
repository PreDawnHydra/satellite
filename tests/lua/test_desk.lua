-- The shared signal desk (desk_core.lua): several copies, slow and uneven connections, everybody at the controls.
package.path = arg[1] .. "/src/lua/VotVMP/Scripts/?.lua;" .. package.path
local D = require("desk_core")
math.randomseed(tonumber(os.getenv("SEED")) or 1)
local passed, failed = 0, 0
local function test(name, f)
  local ok, err = xpcall(f, debug.traceback)
  if ok then passed = passed + 1; print("ok    " .. name) else failed = failed + 1; print("FAIL  " .. name .. "\n" .. err) end
end

-- One copy's desk: a view, a job that runs (its end must happen once), a number only the keeper's copy decides, a log.
local function desk(c)
  local d = { x = 0, on = 0, progress = 0, ended = 0, wear = 100, log = "" }
  local target
  d.lanes = {
    { name = "view", fmt = "<d", pace = 80, keys = { 0.05 }, read = function() return { d.x } end,
      apply = function(v, old) target = v[1]; return old end,
      follow = function(k) if target then k[1] = k[1] + (target - k[1]) * 0.5; if math.abs(target - k[1]) < 0.01 then k[1] = target; target = nil end d.x = k[1] end end },
    { name = "job", fmt = "<Bd", pace = 200, keys = { 0.5 }, read = function() return { d.on, d.progress } end, runs = function(v) return v[1] == 1 end,
      apply = function(v) d.on, d.progress = v[1], v[1] == 1 and math.min(v[2], 90) or v[2] end,
      follow = function(k) if k[1] == 1 and d.progress > 90 then d.progress = 90 end end },
    { name = "wear", fmt = "<d", pace = 500, keys = { 1 }, keeper_only = true, read = function() return { d.wear } end,
      up = function(v, old) return v[1] > old[1] + 1 end, apply = function(v) d.wear = v[1] end },
    { name = "log", fmt = "<s2", pace = 250, keys = { 0 }, read = function() return { d.log } end, apply = function(v) d.log = v[1] end },
  }
  function d.tick(dt)
    if d.on == 1 then d.progress = d.progress + dt * 20 * c.speed; if d.progress >= 100 then d.on, d.progress, d.ended = 0, 100, d.ended + 1 end end
    d.wear = d.wear - dt * c.speed
  end
  return d
end

local function session(n, lag, jitter)
  local s = { now = 0, wire = {}, copies = {} }
  local last = {}
  local function post(from, to, data)
    local at = math.max(s.now + lag + math.random() * jitter, last[from .. ">" .. to] or 0)
    last[from .. ">" .. to] = at
    s.wire[#s.wire + 1] = { at = at, from = from, to = to, data = data }
  end
  function s.join(i)
    local c = { id = i, speed = 0.9 + 0.2 * math.random() }
    c.d = desk(c)
    c.core = D.new({ me = i, keeper = i == 1, world = c.d, send = function(to, data, except)
      if i ~= 1 then return post(i, 1, data) end
      if to ~= "all" then return post(1, to, data) end
      for k in pairs(s.copies) do if k ~= 1 and k ~= except then post(1, k, data) end end
    end })
    s.copies[i] = c
  end
  function s.leave(i) s.copies[i] = nil; for _, c in pairs(s.copies) do if c.id == 1 then c.core:player_gone(i) end end end
  function s.run(ms, each)
    for _ = 1, ms // 20 do
      s.now = s.now + 20
      for k = #s.wire, 1, -1 do if s.wire[k].at <= s.now then s.wire[k].due = true end end
      local rest = {}
      for _, m in ipairs(s.wire) do
        local c = s.copies[m.to]
        if not m.due then rest[#rest + 1] = m
        elseif c and (m.from == 1 or s.copies[m.from]) then
          if m.data:byte() == D.ASK and m.to ~= 1 then c.core:answered() else c.core:receive(m.from, m.data, s.now) end
        end
      end
      s.wire = rest
      for _, c in pairs(s.copies) do c.d.tick(0.02) end
      if each then each(s.now) end
      for _, c in pairs(s.copies) do c.core:update(s.now) end
    end
  end
  function s.same()
    local a = s.copies[1].d
    for i, c in pairs(s.copies) do
      assert(math.abs(c.d.x - a.x) < 0.1, ("view: copy %d at %.2f, host at %.2f"):format(i, c.d.x, a.x))
      assert(c.d.on == a.on, "job differs on copy " .. i)
      assert(c.d.log == a.log, "log differs on copy " .. i .. ": " .. c.d.log .. " / " .. a.log)
      assert(math.abs(c.d.wear - a.wear) < 3, ("wear: copy %d %.1f, host %.1f"):format(i, c.d.wear, a.wear))
    end
  end
  for i = 1, n do s.join(i) end
  s.run(1000)
  return s
end

test("the view moves on every copy while one player moves it, without jumping back", function()
  for _, who in ipairs({ 1, 2, 3 }) do
    local s = session(4, 60, 40)
    local before, back, behind = {}, 0, 0
    s.run(4000, function()
      s.copies[who].d.x = s.copies[who].d.x + 3
      for i, c in pairs(s.copies) do
        if before[i] and c.d.x < before[i] - 0.01 then back = back + 1 end
        before[i] = c.d.x
        behind = math.max(behind, s.copies[who].d.x - c.d.x)
      end
    end)
    assert(back == 0, back .. " jumps back")
    assert(behind < 90, "the others are behind by " .. behind)
    s.run(1500); s.same()
    assert(s.copies[1].d.x == s.copies[who].d.x and s.copies[who].d.x == 600, "ended at " .. s.copies[1].d.x)
  end
end)

test("everybody at the controls at once: all end up with the same", function()
  for _ = 1, 20 do
    local s = session(5, 80, 60)
    s.run(3000, function() for _, c in pairs(s.copies) do if math.random() < 0.1 then c.d.x = c.d.x + math.random(-50, 50) end end end)
    for i, c in pairs(s.copies) do if math.random() < 0.7 then c.d.x = i * 100; c.d.log = "line " .. i end end
    s.run(5000); s.same()
  end
end)

test("what runs ends once, on the copy it was started on, and is stopped by anybody", function()
  for _, who in ipairs({ 1, 2, 3 }) do
    local s = session(3, 60, 30)
    s.copies[who].d.on, s.copies[who].d.progress = 1, 0
    s.run(2500)
    for i, c in pairs(s.copies) do assert(c.d.on == 1 and c.d.progress > 30, "does not run on copy " .. i) end
    s.run(4000); s.same()
    for i, c in pairs(s.copies) do assert(c.d.ended == (i == who and 1 or 0), ("ended %d times on copy %d"):format(c.d.ended, i)) end
    s.copies[who].d.on, s.copies[who].d.progress = 1, 0
    s.run(1500)
    s.copies[who % 3 + 1].d.on = 0
    s.run(1000); s.same()
    assert(s.copies[who].d.on == 0 and s.copies[who].d.ended == 1, ("was not stopped: %d, ended %d, by %d"):format(s.copies[who].d.on, s.copies[who].d.ended, who))
  end
end)

test("whoever started it leaves: it goes on and still ends once", function()
  local s = session(3, 60, 30)
  s.copies[3].d.on = 1
  s.run(2000); s.leave(3); s.run(6000); s.same()
  assert(s.copies[1].d.ended == 1 and s.copies[2].d.ended == 0)
end)

test("what gets worse by itself does so as on the keeper's copy; who sets it right is heard", function()
  local s = session(3, 60, 30)
  s.copies[2].speed = 3
  s.run(8000); s.same()
  s.copies[2].d.wear = 200
  s.run(1500); s.same()
  assert(s.copies[1].d.wear > 190, "what a player did was lost")
end)

test("who joins later is shown how it stands, and does not change it", function()
  local s = session(2, 60, 30)
  s.copies[2].d.x, s.copies[1].d.log = 77, "old lines"
  s.run(1000); s.join(3); s.copies[3].d.x = 5
  s.run(1500); s.same()
  assert(s.copies[1].d.x == 77 and s.copies[3].d.log == "old lines")
end)

test("nothing is sent over and over while nobody does anything", function()
  local s = session(4, 60, 30)
  s.run(2000)
  local n, send = 0, s.copies[2].core.send
  s.copies[2].core.send = function(...) n = n + 1; return send(...) end
  s.run(10000)
  assert(n == 0, n .. " messages from a copy nobody does anything on")
end)

test("rubbish from the network changes nothing", function()
  local s = session(2, 10, 0)
  s.copies[1].d.x = 50; s.run(1000)
  for _ = 1, 5000 do
    local t = { string.char(D.LANE, math.random(0, 9), 1) }
    for i = 2, math.random(1, 20) do t[i] = string.char(math.random(0, 255)) end
    s.copies[1].core:receive(2, table.concat(t), s.now)
    assert(s.copies[1].d.x == s.copies[1].d.x and math.abs(s.copies[1].d.x) ~= math.huge)
  end
  s.copies[1].core:receive(2, string.pack("<BBBI4d", D.LANE, 1, 1, 2, 0 / 0), s.now)
  s.run(100)
  assert(s.copies[1].d.x == s.copies[1].d.x)
end)

print(("\n%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0)
