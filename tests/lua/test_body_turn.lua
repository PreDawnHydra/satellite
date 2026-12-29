-- Offline tests for how a body turns after its look. Run with scripts/test-lua.sh.
package.path = arg[1] .. "/src/lua/VotVMP/Scripts/?.lua;" .. package.path
local T = require("body_turn")
local failed, passed = 0, 0
local function test(name, fn) local ok, e = xpcall(fn, debug.traceback); if ok then passed = passed + 1; print("ok    " .. name) else failed = failed + 1; print("FAIL  " .. name .. "\n" .. e) end end
local function off(a, b) return math.abs(T.wrap(a - b)) end
local function run(s, look, vx, vy, seconds, fps, each) for _ = 1, seconds * fps do T.update(s, type(look) == "function" and look() or look, vx, vy, 1000 / fps); if each then each() end end end
for _, fps in ipairs({ 20, 60, 144 }) do
  test("a glance leaves the body where it is, " .. fps .. " pictures a second", function() local s = T.new(0); run(s, 45, 0, 0, 1, fps); assert(s.yaw == 0, s.yaw); run(s, 0, 0, 0, 3, fps); assert(s.yaw == 0) end)
  test("looking further takes the hips along, softly and without swinging over", function()
    local s = T.new(0); local last, most, past = 0, 0, 0; run(s, 80, 0, 0, 3, fps, function() most = math.max(most, math.abs(s.yaw - last) * fps); last = s.yaw; past = math.max(past, s.yaw) end)
    assert(off(s.yaw, 80) < 4 and past < 81 and most <= 171, s.yaw .. " " .. past .. " " .. most) end)
  test("a small angle is given up after a while", function() local s = T.new(0); run(s, 30, 0, 0, 1.2, fps); assert(s.yaw == 0); run(s, 30, 0, 0, 3, fps); assert(off(s.yaw, 30) < 4) end)
  test("never further round than a neck allows, also across the back", function()
    local s, look = T.new(170), 170; run(s, function() look = T.wrap(look + 900 / fps); return look end, 0, 0, 3, fps, function() assert(off(look, s.yaw) <= 95.01, off(look, s.yaw)) end) end)
  test("walking: ahead, to the side, slanting, back", function()
    for _, c in ipairs({ { 0, 0 }, { 90, 55 }, { -90, -55 }, { 45, 30 }, { 180, 0 }, { 135, -28 }, { -135, 28 } }) do local s = T.new(10); local a = math.rad(c[1] + 10)
      run(s, 10, 200 * math.cos(a), 200 * math.sin(a), 3, fps); assert(off(s.yaw, 10 + c[2]) < 2, c[1] .. ": " .. s.yaw) end end)
  test("changing keys every quarter second never throws the hips around, " .. fps, function()
    local s = T.new(0); local last, fast, jolt, was = 0, 0, 0, 0; for i = 0, 40 do local a = math.rad(({ 0, 90, 180, -90, 135, -135, 45 })[i % 7 + 1])
      run(s, 0, 400 * math.cos(a), 400 * math.sin(a), 0.25, fps, function() local v = T.wrap(s.yaw - last) * fps; last = s.yaw; fast = math.max(fast, math.abs(v)); jolt = math.max(jolt, math.abs(v - was)); was = v end) end
    assert(fast < 171 and math.abs(s.yaw) < 45, fast) end)
end
test("no way makes the hips leap", function() local last = T.hips(-180); for w = -180, 180 do local h = T.hips(w); assert(math.abs(h - last) < 2.5, w); last = h end assert(math.abs(T.hips(180)) < 0.01) end)
test("a long halt of the game does no harm", function() local s = T.new(0); T.update(s, 120, 0, 0, 100000); assert(off(120, s.yaw) <= 95.01 and s.yaw == s.yaw) end)
print(string.format("\n%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
