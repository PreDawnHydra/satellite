-- Offline tests for shared values: several games changing them at the same time over a slow line.
local ROOT = arg[1]
package.path = ROOT .. "/src/lua/VotVMP/Scripts/?.lua;" .. package.path
local Sh = require("share_core")
local SEED = tonumber(os.getenv("SEED") or "") or 1
local failed, passed = 0, 0
local function test(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if ok then passed = passed + 1; print("ok    " .. name) else failed = failed + 1; print("FAIL  " .. name .. "\n" .. err) end
end
local FIELDS = { { name = "money", kind = "sum" }, { name = "mail", kind = "list" }, { name = "upgrades", kind = "sum" }, { name = "task", kind = "value" }, { name = "loan", kind = "host" }, { name = "orders", kind = "list", twice = true } }
local function start() return { money = { "100" }, mail = { "a", "b" }, upgrades = { "speed=1", "size=0", "name=x" }, task = { "done=False", "goal=3" }, loan = { "5" }, orders = {} } end
local function session(n, delay)
  local s = { now = 0, v = {}, cores = {}, wire = {}, seq = {}, k = 0 }
  local rnd = SEED * 104729
  function s.random(k) rnd = (rnd * 1103515245 + 12345) & 0x7FFFFFFF; return (rnd >> 8) % k + 1 end
  local function post(from, to, d) local k = from .. ">" .. to; local at = math.max(s.now + s.random(delay or 100), s.seq[k] or 0); s.seq[k] = at; s.k = s.k + 1; s.wire[#s.wire + 1] = { at = at, k = s.k, from = from, to = to, d = d } end
  function s.join(i, values)
    s.v[i] = values or start()
    local w = { get = function(f) return table.move(s.v[i][f], 1, #s.v[i][f], 1, {}) end,
      -- the game normalizes what it is given (upper case marks stand for that)
      set = function(f, e) local t = {}; for j, x in ipairs(e) do t[j] = x:gsub("~raw$", "") end s.v[i][f] = t; return table.move(t, 1, #t, 1, {}) end }
    s.cores[i] = Sh.new({ host = i == 1, me = i, world = w, fields = FIELDS, send = function(to, d) if i ~= 1 then post(i, 1, d) elseif to == "all" then for j in pairs(s.cores) do if j ~= 1 then post(1, j, d) end end else post(1, to, d) end end })
    if i ~= 1 then s.cores[i].send(nil, string.char(Sh.ASK)) end
  end
  function s.run(ms)
    for _ = 1, ms // 10 do
      s.now = s.now + 10
      local due, keep = {}, {}
      for _, m in ipairs(s.wire) do if m.at <= s.now then due[#due + 1] = m else keep[#keep + 1] = m end end
      s.wire = keep; table.sort(due, function(a, b) if a.at ~= b.at then return a.at < b.at end return a.k < b.k end)
      for _, m in ipairs(due) do if s.cores[m.to] then s.cores[m.to]:receive(m.to == 1 and m.from or nil, m.d, s.now) end end
      for _, c in pairs(s.cores) do c:update(s.now) end
    end
  end
  function s.check()
    s.run(3000)
    for i in pairs(s.cores) do for _, f in ipairs(FIELDS) do local a, b = table.concat(s.v[1][f.name], "|"), table.concat(s.v[i][f.name], "|"); assert(a == b, f.name .. ": host " .. a .. " player " .. i .. " " .. b) end end
  end
  for i = 1, n do s.join(i) end
  s.run(1000)
  return s
end
local function add(s, i, n) s.v[i].money[1] = string.format("%d", tonumber(s.v[i].money[1]) + n) end

test("everybody earning and spending at once: every coin counts", function()
  local s = session(4, 200); local total = 100
  for _ = 1, 200 do local i, n = s.random(4), s.random(50) - 20; add(s, i, n); total = total + n; s.run(s.random(8) * 10) end
  s.check(); assert(s.v[1].money[1] == tostring(total), s.v[1].money[1] .. " instead of " .. total)
end)
test("different upgrades bought at once, and the same one twice", function()
  local s = session(3, 200); s.v[2].upgrades[1] = "speed=2"; s.v[3].upgrades[2] = "size=1"; s.v[1].upgrades[1] = "speed=2"; s.check()
  assert(table.concat(s.v[2].upgrades, "|") == "speed=3|size=1|name=x")
end)
test("mail: arriving, deleting, marking read, at once", function()
  local s = session(3, 200); table.insert(s.v[2].mail, "c"); table.remove(s.v[3].mail, 1); s.v[1].mail[2] = "b read"; s.check()
  local t = table.concat(s.v[1].mail, "|"); assert(t:find("c") and t:find("b read") and not t:find("^a"), t)
end)
test("the same mail written by two copies at the same minute is one mail", function()
  local s = session(3, 200); for i = 1, 3 do table.insert(s.v[i].mail, "news") end s.check(); assert(table.concat(s.v[1].mail, "|") == "a|b|news", table.concat(s.v[1].mail, "|"))
  s.run(15000); table.insert(s.v[2].mail, "news"); s.check(); assert(#s.v[1].mail == 4, "much later it is a second one")
end)
test("two identical orders are two orders", function() local s = session(3, 200); table.insert(s.v[2].orders, "bread"); table.insert(s.v[3].orders, "bread"); s.check(); assert(#s.v[1].orders == 2) end)
test("one player adding the same thing twice means two", function() local s = session(2, 200); table.insert(s.v[2].mail, "x"); s.run(300); table.insert(s.v[2].mail, "x"); s.check(); assert(#s.v[1].mail == 4) end)
test("what only the host decides cannot be changed by others", function() local s = session(2); s.v[2].loan[1] = "0"; s.check(); assert(s.v[2].loan[1] == "5"); s.v[1].loan[1] = "7"; s.check(); assert(s.v[2].loan[1] == "7") end)
test("a list emptied and refilled", function() local s = session(2); s.v[1].mail = {}; s.check(); assert(#s.v[2].mail == 0); s.v[2].mail = { "n" }; s.check() end)
test("something the game writes in another form is still found when removed", function()
  local s = session(2); table.insert(s.v[2].mail, "letter~raw"); s.check(); table.remove(s.v[1].mail, 3); s.check(); assert(#s.v[2].mail == 2)
end)
test("joining late with an older world", function()
  local s = session(2); add(s, 1, 50); table.insert(s.v[1].mail, "late"); s.run(500); s.join(3, start()); s.check(); assert(s.v[3].money[1] == "150")
end)
test("damaged messages change nothing", function()
  local s = session(2); local good = Sh.op_message(1, 2, 1, { { "#", 0, "=5.000000" } })
  for n = 1, #good - 1 do s.cores[1]:receive(2, good:sub(1, n), s.now) end
  s.cores[1]:receive(2, Sh.op_message(99, 2, 1, { { "#", 0, "=5" } }), s.now); s.cores[1]:receive(2, Sh.op_message(1, 2, 1, { { "#", 0, "=nan" } }), s.now); s.cores[1]:receive(2, Sh.op_message(5, 2, 1, { { "=", 0, "=9" } }), s.now)
  s.cores[1]:receive(2, Sh.full_message(1, { "9999" }), s.now); s.check(); assert(s.v[1].money[1] == "100")
end)
test("long random run", function()
  for round = 1, 20 do
    SEED = SEED + 1
    local s = session(5, 300)
    for step = 1, 150 do
      local i = s.random(5)
      if s.cores[i] then
        local v, r = s.v[i], s.random(9)
        if r <= 2 then add(s, i, s.random(99) - 50) elseif r <= 4 then table.insert(v.mail, s.random(#v.mail + 1), "m" .. step) elseif r == 5 and #v.mail > 0 then table.remove(v.mail, s.random(#v.mail))
        elseif r == 6 and #v.mail > 0 then v.mail[s.random(#v.mail)] = "e" .. step elseif r == 7 then v.upgrades[1] = "speed=" .. (tonumber(v.upgrades[1]:match("%d+")) + 1) elseif r == 8 then v.task[2] = "goal=" .. step
        elseif i ~= 1 and s.random(4) == 1 then s.cores[i] = nil; local keep = {}; for _, m in ipairs(s.wire) do if m.to ~= i then keep[#keep + 1] = m end end s.wire = keep end
      else s.join(i) end
      s.run(s.random(20) * 10)
    end
    local ok, err = pcall(s.check); assert(ok, "seed " .. SEED .. ": " .. tostring(err))
  end
end)
print(string.format("\n%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
