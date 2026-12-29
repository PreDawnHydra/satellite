-- Offline tests for dying and coming back. Run with scripts/test-lua.sh.
local ROOT = arg[1]
package.path = ROOT .. "/src/lua/VotVMP/Scripts/?.lua;" .. package.path
local L = require("life_core")
local failed, passed = 0, 0
local function test(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if ok then passed = passed + 1; print("ok    " .. name) else failed = failed + 1; print("FAIL  " .. name .. "\n" .. err) end
end
local DAY = 4500
local function set(...) local t = {}; for _, p in ipairs({ ... }) do t[p] = true end return t end
local function at(day, hour) return day * DAY + hour / 24 * DAY end
local A, B, C = string.rep("a", 32), string.rep("b", 32), string.rep("c", 32)

test("sun-up is the next six o'clock, today or tomorrow", function()
  assert(L.next_sunrise(at(3, 14), DAY) == at(4, 6)); assert(L.next_sunrise(at(3, 2), DAY) == at(3, 6)); assert(L.next_sunrise(at(3, 6), DAY) == at(4, 6))
end)
test("a dead player is back at sun-up and not before", function()
  local c = L.new(); assert(not c:died(A, at(3, 14), DAY, set(A, B))); assert(c:is_dead(A))
  assert(#c:tick(at(4, 5.99), DAY, set(A, B)) == 0); local r = c:tick(at(4, 6), DAY, set(A, B)); assert(#r == 1 and r[1] == A and not c:is_dead(A)); assert(#c:tick(at(5, 6), DAY, set(A, B)) == 0)
end)
test("time that jumps past the sun-up (sleeping) still brings them back", function()
  local c = L.new(); c:died(A, at(3, 22), DAY, set(A, B)); assert(#c:tick(at(4, 9), DAY, set(A, B)) == 1)
end)
test("over only when nobody present is alive, host or not", function()
  local c = L.new(); assert(not c:died(A, 0, DAY, set(A, B, C))); assert(not c:died(B, 0, DAY, set(A, B, C))); assert(c:died(C, 0, DAY, set(A, B, C)))
  assert(#c:tick(at(9, 9), DAY, set(A, B, C)) == 0, "nobody comes back after the end")
end)
test("alone, dying ends the game as always", function() assert(L.new():died(A, 0, DAY, set(A))) end)
test("a player who left dead does not keep the others from losing, one who left alive is not counted", function()
  local c = L.new(); c:died(A, 0, DAY, set(A, B, C)); assert(c:died(B, 0, DAY, set(B)))
end)
test("dying twice counts once", function() local c = L.new(); c:died(A, at(1, 1), DAY, set(A, B)); assert(not c:died(A, at(1, 9), DAY, set(A, B))); assert(#c:tick(at(1, 6), DAY, set(A, B)) == 1) end)
test("quitting dead and returning: still dead, unless the sun came up", function()
  local c = L.new(); c:died(A, at(3, 14), DAY, set(A, B)); local d = L.load(c:save()); assert(d:is_dead(A))
  assert(#d:tick(at(3, 20), DAY, set(A, B)) == 0 and d:is_dead(A), "same evening: still dead")
  assert(#d:tick(at(4, 7), DAY, set(B)) == 0, "not here: nobody to bring back yet"); local r = d:tick(at(6, 13), DAY, set(A, B)); assert(#r == 1 and r[1] == A)
  assert(next(L.load("rubbish\n12 x").due) == nil); assert(next(L.load(nil).due) == nil)
end)
test("an older save loaded: the wait is never longer than to the next sun-up", function()
  local c = L.new(); c:died(A, at(20, 14), DAY, set(A, B)); c:tick(at(3, 14), DAY, set(A, B)); assert(c:is_dead(A)); assert(#c:tick(at(4, 6), DAY, set(A, B)) == 1)
end)
test("things dropped by the dead keep their distance from each other", function()
  local p = {}
  for i = 1, 60 do local x, y = L.drop_spot(i); for _, q in ipairs(p) do assert((q[1] - x) ^ 2 + (q[2] - y) ^ 2 > 45 ^ 2, i) end; p[i] = { x, y } end
end)
test("the list of the dead survives the trip, cut ones are refused", function()
  local m = L.dead_list({ 3, 7 }); local r = L.read_dead_list(m); assert(#r == 2 and r[1] == 3 and r[2] == 7); assert(#L.read_dead_list(L.dead_list({})) == 0)
  assert(L.read_dead_list(m:sub(1, 3)) == nil and L.read_dead_list("\62") == nil)
end)
print(string.format("\n%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
