-- Offline tests for blows between players. Run with scripts/test-lua.sh.
local ROOT = arg[1]
package.path = ROOT .. "/src/lua/VotVMP/Scripts/?.lua;" .. package.path
local H = require("hurt_core")
local failed, passed = 0, 0
local function test(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if ok then passed = passed + 1; print("ok    " .. name) else failed = failed + 1; print("FAIL  " .. name .. "\n" .. err) end
end
math.randomseed(tonumber(os.getenv("SEED") or 1))
local rnd = math.random
local function unit(x, y, z) local l = math.sqrt(x * x + y * y + z * z); return { x / l, y / l, z / l } end

test("straight ahead, too far, beside, behind", function()
  local eye = { 0, 0, 70 }
  assert(math.abs(H.touches(eye, { 1, 0, 0 }, 200, { 100, 0, 0 }, 85) - 70) < 0.01)
  assert(not H.touches(eye, { 1, 0, 0 }, 60, { 100, 0, 0 }, 85))
  assert(not H.touches(eye, { 1, 0, 0 }, 200, { 100, 40, 0 }, 85))
  assert(not H.touches(eye, { -1, 0, 0 }, 200, { 100, 0, 0 }, 85))
end)
test("over the head of somebody crouching, and down onto them", function()
  local eye, low = { 0, 0, 70 }, { 100, 0, -55 }
  assert(not H.touches(eye, { 1, 0, 0 }, 200, low, 30))
  assert(H.touches(eye, unit(100, 0, -100), 200, low, 30))
  assert(H.touches({ 0, 0, 300 }, { 0, 0, -1 }, 250, { 5, 0, 0 }, 85) == 215)
  assert(not H.touches({ 0, 0, 300 }, { 0, 0, 1 }, 250, { 5, 0, 0 }, 85))
end)
test("agrees with small steps along the blow", function()
  for _ = 1, 20000 do
    local from = { rnd(-150, 150), rnd(-150, 150), rnd(-150, 150) }
    local dir, reach = unit(rnd() - 0.5, rnd() - 0.5, rnd() - 0.5), rnd(50, 250)
    local first
    for t = 0, reach, 0.5 do
      local x, y, z = from[1] + dir[1] * t, from[2] + dir[2] * t, from[3] + dir[3] * t
      if x * x + y * y < H.WIDE ^ 2 and math.abs(z) < 60 then first = t; break end
    end
    local got = H.touches(from, dir, reach, { 0, 0, 0 }, 60)
    if first then assert(got and math.abs(got - first) < 1.01, string.format("%s, not %.1f", got, first)) end
    if got and not first then                                                 -- only a graze shorter than a step may be missed
      local t, x, y, z = got + 1
      x, y, z = from[1] + dir[1] * t, from[2] + dir[2] * t, from[3] + dir[3] * t
      assert(t > reach or x * x + y * y > (H.WIDE - 1.5) ^ 2 or math.abs(z) > 58.5)
    end
  end
end)
test("the nearest of several", function()
  local hit = H.first({ 0, 0, 0 }, { 1, 0, 0 }, 500, { { id = 3, at = { 300, 0, 0 }, half = 85 }, { id = 2, at = { 150, 10, 0 }, half = 85 }, { id = 4, at = { -100, 0, 0 }, half = 85 } })
  assert(hit.id == 2); assert(not H.first({ 0, 0, 0 }, { 0, 1, 0 }, 500, {}))
end)
test("messages, damaged ones and absurd ones", function()
  local d = H.pack(7, 25, { 1, -2, 3 })
  local id, damage, push = H.unpack(d); assert(id == 7 and damage == 25 and push[2] == -2)
  for i = 0, #d - 1 do assert(not H.unpack(d:sub(1, i))) end
  assert(not H.unpack(d .. "x"))
  for _, v in ipairs({ 0, -5, 1e6, 0 / 0, math.huge }) do assert(not H.unpack(H.pack(7, v, { 0, 0, 0 })), v) end
  assert(not H.unpack(H.pack(7, 5, { 0 / 0, 0, 0 })))
end)
print(string.format("%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
