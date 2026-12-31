-- Offline tests for shared photos and drawings on a slow connection. Run with scripts/test-lua.sh.
local ROOT = arg[1]
package.path = ROOT .. "/src/lua/VotVMP/Scripts/?.lua;" .. package.path
local Pc = require("pictures_core")
local failed, passed = 0, 0
local function test(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if ok then passed = passed + 1; print("ok    " .. name) else failed = failed + 1; print("FAIL  " .. name .. "\n" .. err) end
end
local rnd = math.random
math.randomseed(tonumber(os.getenv("SEED") or 1))
local KINDS = { { name = "photos" }, { name = "printed", goes_with = 1 }, { name = "drawings" } }

local function save(from)
  local w = { l = { {}, {}, {} }, things = {}, open = {} }
  if from then for k = 1, 3 do for i, b in ipairs(from.l[k]) do w.l[k][i] = b end end end
  w.api = {
    count = function(k) return #w.l[k] end, get = function(k, i) return w.l[k][i + 1] end,
    sum = function(k, i) local b = w.l[k][i + 1]; if not b then return nil end
      local h = 0; for n = 1, #b do h = h * 31 + b:byte(n) end; return h end,
    set = function(k, i, b) for n = #w.l[k] + 1, i do w.l[k][n] = "" end; w.l[k][i + 1] = b end,
    users = function(k, i) local t = {}; for _, x in ipairs(w.things) do if x.i == i and (x.k == k or KINDS[x.k].goes_with == k) then t[#t + 1] = x end end return t end,
    move = function(l, i) for _, x in ipairs(l) do x.i = i end end,
    mine = function(k, i) return k ~= 3 or w.open[i] or false end,
  }
  return w
end
local function session(n)
  local s = { now = 0, q = {}, c = {} }
  local first = save(); first.l = { { "old1", "old2" }, { "", "old2" }, { "d0" } }
  local function push(from, to, d) local k = from .. ">" .. to; s.last = s.last or {}
    local at = math.max(s.now + 30 + rnd(120), s.last[k] or 0); s.last[k] = at
    s.seq = (s.seq or 0) + 1; s.q[#s.q + 1] = { at = at, seq = s.seq, from = from, to = to, d = d } end
  function s.add(id)
    local c = { w = save(id == 1 and first or s.c[1].w) }
    s.c[id] = c
    c.core = Pc.new({ host = id == 1, kinds = KINDS, world = c.w.api, send = function(to, d) push(id, to or 1, d) end,
      log = function(f, ...) error(string.format(f, ...)) end })
    return c
  end
  function s.run(ms) local stop = s.now + ms
    while s.now < stop do s.now = s.now + 16
      table.sort(s.q, function(a, b) if a.at ~= b.at then return a.at < b.at end return a.seq < b.seq end)
      while s.q[1] and s.q[1].at <= s.now do local m = table.remove(s.q, 1); if s.c[m.to] and s.c[m.from] then s.c[m.to].core:receive(m.to == 1 and m.from or nil, m.d, s.now) end end
      for _, c in pairs(s.c) do c.core:update(s.now) end end end
  function s.same() for id, c in pairs(s.c) do for k = 1, 3 do
    assert(#c.w.l[k] == #s.c[1].w.l[k], ("copy %d has %d %s, the host %d"):format(id, #c.w.l[k], KINDS[k].name, #s.c[1].w.l[k]))
    for i, b in ipairs(s.c[1].w.l[k]) do assert(c.w.l[k][i] == b, ("copy %d, %s %d: %s instead of %s"):format(id, KINDS[k].name, i - 1, c.w.l[k][i], b)) end end end end
  for i = 1, n do s.add(i) end
  s.run(1000)
  return s
end
local function photo(c, name) local l = c.w.l[1]; l[#l + 1] = name end
local function instant(c, name) photo(c, name); local i = #c.w.l[1] - 1; c.w.api.set(2, i, name); local x = { k = 2, i = i, name = name }; c.w.things[#c.w.things + 1] = x; return x end
local function paper(c) local l = c.w.l[3]; l[#l + 1] = ""; local x = { k = 3, i = #l - 1 }; c.w.things[#c.w.things + 1] = x; return x end

test("a photo taken by anybody is there for everybody", function()
  local s = session(3); photo(s.c[2], "a"); s.run(600); photo(s.c[1], "b"); s.run(600); photo(s.c[3], ("c"):rep(50000)); s.run(1000)
  s.same(); assert(#s.c[1].w.l[1] == 5)
end)
test("deleting a photo", function() local s = session(3); s.c[2].w.l[1][1] = ""; s.run(1000); s.same(); assert(s.c[3].w.l[1][1] == "") end)
test("photos taken at the same moment: none is lost, prints show the right one", function()
  for _ = 1, 40 do
    local s = session(5); local all = {}
    for round = 1, 4 do
      for id = 1, 5 do if rnd() < 0.8 then local n = ("p%d-%d"):format(id, round); all[#all + 1] = { id = id, name = n, print = rnd() < 0.6 and instant(s.c[id], n) or photo(s.c[id], n) } end end
      s.run(rnd(1, 200))
    end
    s.run(4000); s.same()
    assert(#s.c[1].w.l[1] == 2 + #all, #s.c[1].w.l[1] .. " photos, " .. #all .. " taken")
    for _, p in ipairs(all) do
      local n = 0; for _, b in ipairs(s.c[1].w.l[1]) do if b == p.name then n = n + 1 end end
      assert(n == 1, p.name .. " is there " .. n .. " times")
      if p.print then for _, c in pairs(s.c) do assert(c.w.l[2][p.print.i + 1] == p.name, p.name .. " shows " .. tostring(c.w.l[2][p.print.i + 1])) end end
    end
  end
end)
test("drawings: new sheets at the same moment, only the open one counts", function()
  local s = session(3)
  local a, b = paper(s.c[2]), paper(s.c[3]); s.c[2].w.open[a.i] = true
  s.run(1000); s.same(); assert(a.i ~= b.i)
  s.c[2].w.open = { [a.i] = true }; s.c[2].w.l[3][a.i + 1] = "cat"; s.run(1500); s.same(); assert(s.c[3].w.l[3][a.i + 1] == "cat")
  s.c[3].w.l[3][a.i + 1] = "cat, written again"; s.run(1500)
  assert(s.c[1].w.l[3][a.i + 1] == "cat" and s.c[2].w.l[3][a.i + 1] == "cat")
end)
test("the same photo changed by several at once ends the same everywhere", function()
  for _ = 1, 40 do
    local s = session(4)
    for _ = 1, 12 do local c = s.c[rnd(1, 4)]; c.w.l[1][rnd(1, 2)] = rnd() < 0.3 and "" or "v" .. rnd(1000); s.run(rnd(1, 300)) end
    s.run(3000); s.same()
  end
end)
test("somebody who joins gets what changed since", function()
  local s = session(2); local late = save(s.c[1].w); photo(s.c[2], "x"); s.c[1].w.l[1][1] = ""; s.run(800)
  s.add(3); s.c[3].w.l = late.l; s.c[3].core.base = s.c[3].core.base
  local c = s.c[3]; c.core = Pc.new({ host = false, kinds = KINDS, world = c.w.api, send = function(_, d) s.q[#s.q + 1] = { at = s.now + 50, seq = 1e9 + #s.q, from = 3, to = 1, d = d } end })
  s.run(1500); s.same()
end)
test("damaged and hostile messages", function()
  local s = session(2); local log = 0; s.c[1].core.log = function() log = log + 1 end
  local good = string.pack("<BBBI4I4", Pc.BEGIN, 1, 1, 2, 5)
  for _ = 1, 3000 do
    local d = good; if rnd() < 0.5 then d = d:sub(1, rnd(0, #d)) else local t = {}; for i = 1, rnd(1, 20) do t[i] = string.char(rnd(0, 255)) end; d = string.char(rnd(Pc.BEGIN, Pc.HELLO)) .. table.concat(t) end
    s.c[1].core:receive(2, d, s.now)
  end
  s.c[1].core:receive(2, string.pack("<BBBI4I4", Pc.BEGIN, 1, 2, 4000000000, 0), s.now)
  s.c[1].core:receive(2, string.pack("<BBBI4I4", Pc.BEGIN, 1, 1, 0, 0xFFFFFFFF), s.now)
  assert(#s.c[1].w.l[1] < 4000 + 512)
end)
print(("\n%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
