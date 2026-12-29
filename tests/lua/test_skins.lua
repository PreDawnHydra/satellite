-- Offline tests for handing skin packs around: host to player, player to player through the host, trouble on the way.
package.path = arg[1] .. "/src/lua/VotVMP/Scripts/?.lua;" .. package.path
local T = require("skin_transfer")
local SEED = tonumber(os.getenv("SEED") or "") or 1
math.randomseed(SEED)
local failed, passed = 0, 0
local function test(name, fn) local ok, e = xpcall(fn, debug.traceback); if ok then passed = passed + 1; print("ok    " .. name) else failed = failed + 1; print("FAIL  " .. name .. "\n" .. e) end end
local function bytes(n) local t = {}; for i = 1, n // 64 + 1 do t[i] = string.pack("<I8", math.random(0, 1 << 60)):rep(8) end return table.concat(t):sub(1, n) end
-- 1 = host; others talk only to the host (peer nil)
local function world(n, packs)
  local w = { now = 0, wire = {}, seq = {}, core = {}, got = {}, most = 0, flying = {} }
  local function post(from, to, d) local k = from .. ">" .. to; local at = math.max(w.now + math.random(20, 80), w.seq[k] or 0); w.seq[k] = at; w.k = (w.k or 0) + 1; w.wire[#w.wire + 1] = { at = at, from = from, to = to, d = d, n = w.k }
    if d:byte(1) == T.DATA then w.flying[k] = (w.flying[k] or 0) + #d; w.most = math.max(w.most, w.flying[k]) end end
  for i = 1, n do
    w.got[i] = {}
    w.core[i] = T.new({ send = function(to, d) post(i, i == 1 and to or 1, d) end, file = function(name) local b = packs[i] and packs[i][name]; return b and { size = #b, read = function(o, k) if w.unreadable then return nil end return b:sub(o + 1, o + k) end } end,
      owner = i == 1 and function(name) for j = 2, n do if w.core[j] and packs[j] and packs[j][name] then return j end end end or nil, done = function(name, b, why) w.got[i][name] = { b, why } end })
  end
  function w.run(ms) for _ = 1, ms // 10 do w.now = w.now + 10; local due, keep = {}, {}
    for _, m in ipairs(w.wire) do if m.at <= w.now then due[#due + 1] = m else keep[#keep + 1] = m end end w.wire = keep; table.sort(due, function(a, b) if a.at ~= b.at then return a.at < b.at end return a.n < b.n end)
    for _, m in ipairs(due) do local k = m.from .. ">" .. m.to; if m.d:byte(1) == T.DATA then w.flying[k] = w.flying[k] - #m.d end
      if w.drop and w.drop(m) then m = nil end
      if m and w.core[m.to] and w.core[m.from] then w.core[m.to]:receive(m.to == 1 and m.from or nil, m.d, w.now) end end
    for _, c in pairs(w.core) do c:update(w.now) end end end
  return w
end
local fox, hen = bytes(3000000), bytes(70001)
test("from the host", function() local w = world(2, { { fox = fox } }); w.core[2]:fetch(nil, { name = "fox", size = #fox }, 0); w.run(5000); assert(w.got[2].fox[1] == fox); assert(w.most < 600000, "too much under way at once: " .. w.most); assert(not next(w.core[1].out) and not w.core[2]:busy()) end)
test("from another player through the host, who keeps nothing", function() local w = world(3, { {}, { fox = fox } }); w.core[3]:fetch(nil, { name = "fox", size = #fox }, 0); w.run(9000); assert(w.got[3].fox[1] == fox); assert(not w.got[1].fox); w.run(60000); assert(not next(w.core[1].relay)) end)
test("the host gets one from a player", function() local w = world(2, { {}, { hen = hen } }); w.core[1]:fetch(2, { name = "hen", size = #hen }, 0); w.run(3000); assert(w.got[1].hen[1] == hen) end)
test("several at once, both ways", function() local w = world(3, { { fox = fox }, { hen = hen } }); w.core[3]:fetch(nil, { name = "fox", size = #fox }, 0); w.core[3]:fetch(nil, { name = "hen", size = #hen }, 0); w.core[1]:fetch(2, { name = "hen", size = #hen }, 0); w.core[2]:fetch(nil, { name = "fox", size = #fox }, 0); w.run(9000); assert(w.got[3].fox[1] == fox and w.got[3].hen[1] == hen and w.got[1].hen[1] == hen and w.got[2].fox[1] == fox) end)
test("nobody has it", function() local w = world(2, {}); w.core[2]:fetch(nil, { name = "fox", size = 5 }, 0); w.run(500); assert(w.got[2].fox[2]:find("unavailable")) end)
test("more or other bytes than promised", function() local w = world(2, { { fox = fox } }); w.core[2]:fetch(nil, { name = "fox", size = 1000 }, 0); w.run(3000); assert(not w.got[2].fox[1] and w.got[2].fox[2]:find("corrupted")); assert(not next(w.core[1].out)) end)
test("the player who has it leaves in the middle", function() local w = world(3, { {}, { fox = fox } }); w.core[3]:fetch(nil, { name = "fox", size = #fox }, 0); w.run(600); w.core[2] = nil; w.core[1]:gone(2); w.run(2000); assert(w.got[3].fox and not w.got[3].fox[1], "should have been told") end)
test("a line that goes dead gives up", function() local w = world(2, { { fox = fox } }); w.core[2]:fetch(nil, { name = "fox", size = #fox }, 0); w.run(300); w.drop = function() return true end; w.run(30000); assert(w.got[2].fox and w.got[2].fox[2]:find("while")); assert(not next(w.core[1].out)) end)
test("saying no in the middle stops it", function() local w = world(2, { { fox = fox } }); w.core[2]:fetch(nil, { name = "fox", size = #fox }, 0); w.run(300); w.core[2]:cancel(); w.run(1000); assert(not w.got[2].fox and not next(w.core[1].out)) end)
test("a file that cannot be read", function() local w = world(2, { { fox = fox } }); w.unreadable = true; w.core[2]:fetch(nil, { name = "fox", size = #fox }, 0); w.run(1000); assert(w.got[2].fox[2]:find("read")) end)
test("names that are paths, and rubbish, are ignored", function()
  local asked = false; local c = T.new({ send = function() end, file = function() asked = true end, owner = function() asked = true end, done = function() end })
  for _, n in ipairs({ "../x", "a/b", "C:x", "", ("a"):rep(49), "a.b" }) do c:receive(2, string.pack("<BI4s1", T.GET, 1, n), 0) end assert(not asked)
  for k = 80, 85 do for n = 0, 30 do c:receive(2, string.char(k) .. ("\255"):rep(n), 0) end end
end)
test("the list of who wears what", function()
  local l = { { id = 1, name = "fox", hash = ("a"):rep(64), size = 5 }, { id = 2, name = "", hash = "", size = 0 } }; local m = T.have(l); local r = T.read_have(m); assert(#r == 2 and r[1].name == "fox" and r[2].name == "")
  for i = 0, #m - 1 do assert(not T.read_have(m:sub(1, i))) end
  assert(not T.read_have(T.have({ { id = 1, name = "../x", hash = "", size = 0 } }))); assert(not T.read_have(T.have({ { id = 1, name = "x", hash = "zz", size = 0 } }))); assert(not T.read_have(T.have({ { id = 1, name = "x", hash = "", size = 4000000000 } })))
end)
print(string.format("\n%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
