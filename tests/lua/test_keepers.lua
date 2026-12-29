-- Offline tests for who keeps which level.
local ROOT = arg[1]
package.path = ROOT .. "/src/lua/VotVMP/Scripts/?.lua;" .. package.path
local Keepers = require("keepers")
local failed, passed = 0, 0
local function test(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if ok then passed = passed + 1; print("ok    " .. name) else failed = failed + 1; print("FAIL  " .. name .. "\n" .. err) end
end
local function ignore(m) return m == "menu" end
local function world(maps) local p = {}; for id, m in pairs(maps) do p[id] = { id = id, map = m } end return p end
local function is(k, map, id) local h = k.of[map]; assert((h and h.id) == id, map .. " kept by " .. tostring(h and h.id) .. ", not " .. tostring(id)) end

test("the first one there keeps it, whoever comes later", function()
  local k, p = Keepers.new(), world({ [1] = "main" })
  k:look(p, ignore); is(k, "main", 1)
  p[2] = { map = "main" }; assert(#k:look(p, ignore) == 0); is(k, "main", 1)
end)
test("when the host goes elsewhere the next takes over, and keeps it when the host is back", function()
  local k, p = Keepers.new(), world({ [1] = "main" }); k:look(p, ignore)
  p[3] = { map = "main" }; k:look(p, ignore); p[2] = { map = "main" }; k:look(p, ignore)
  p[1].map = "area"; local n = k:look(p, ignore)
  is(k, "main", 3); is(k, "area", 1); assert(#n == 2)
  for _, x in ipairs(n) do if x.map == "main" then assert(x.before == 1 and x.id == 3) end end
  p[1].map = "main"; k:look(p, ignore); is(k, "main", 3); is(k, "area", nil)
  p[3] = nil; k:look(p, ignore); is(k, "main", 2)
end)
test("every change has its own number", function()
  local k, p, seen = Keepers.new(), world({ [1] = "a", [2] = "a" }), {}
  for i = 1, 200 do
    p[1 + i % 2].map = p[1 + i % 2].map == "a" and "b" or "a"
    for _, n in ipairs(k:look(p, ignore)) do assert(not seen[n.turn]); seen[n.turn] = true end
  end
end)
test("a level left empty: who has the only copy, until somebody is there again", function()
  local k, p = Keepers.new(), world({ [1] = "main", [2] = "main" }); k:look(p, ignore)
  p[1].map = "area"; k:look(p, ignore); p[2].map = "area"; local n = k:look(p, ignore)
  assert(k.held.main == 2 and #n == 1 and n[1].id == 0 and n[1].before == 2)
  p[1].map = "main"; k:look(p, ignore); assert(k.held.main == nil); is(k, "main", 1)
end)
test("a save loaded from the main menu takes the level over; the menu itself is nobody's", function()
  local k, p = Keepers.new(), world({ [1] = "main", [2] = "main" }); k:look(p, ignore)
  p[1].map = "menu"; k:look(p, ignore); is(k, "main", 2); is(k, "menu", nil)
  p[1].map = "main"; k:look(p, ignore, 1); is(k, "main", 1)
  assert(#k:look(p, ignore) == 0)
end)
test("somebody gone and back under the same number is new", function()
  local k, p = Keepers.new(), world({ [1] = "a", [2] = "main" }); k:look(p, ignore)
  p[3] = { map = "main" }; k:look(p, ignore); p[2] = nil; k:look(p, ignore)
  p[2] = { map = "main" }; k:look(p, ignore); is(k, "main", 3)
end)
print(("\n%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
