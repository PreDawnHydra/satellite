-- Offline tests: numbers that run by themselves against numbers somebody changed. Run with scripts/test-lua.sh.
local ROOT = arg[1]
package.path = ROOT .. "/src/lua/VotVMP/Scripts/?.lua;" .. package.path
local D = require("drift")
local failed, passed = 0, 0
local function test(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if ok then passed = passed + 1; print("ok    " .. name) else failed = failed + 1; print("FAIL  " .. name .. "\n" .. err) end
end
local function text(on, ...) local v = {}; for i, x in ipairs({ ... }) do v[i] = string.format("%.6f", x) end
  return string.format("bools_12_1E=((bools_2_89=(%s))),floats_31_D6=((floats_7_89=(%s))),names_63_D0=(x)", on, table.concat(v, ",")) end
-- polls at uneven moments; f(seconds) -> text. Returns how often the reported text changed.
local function run(f, seconds, step)
  math.randomseed(3)
  local m, n, last = D.new(f(0), 0), 0, f(0)
  local t = 0
  while t < seconds do
    t = t + (step or 0.3) * (0.5 + math.random())
    local r = D.look(m, f(t), t * 1000)
    if r ~= last then n = n + 1; last = r end
  end
  return n, last
end
test("splitting keeps everything but the running numbers", function()
  local rest, v = D.split(text("True", 1.5, -2.25)); assert(#v == 2 and v[1] == 1.5 and v[2] == -2.25 and not rest:find("1.5") and rest:find("names_63"))
  assert(D.split("ints_30_A=(1)") == "ints_30_A=(1)")
end)
test("a timer, ripening, cooling and a fast counter are never reported", function()
  assert(run(function(t) return text("True", 600, 600 - t) end, 500) == 0)
  assert(run(function(t) return text("True", 0, 293.4 + t * 0.0001, 145645.8 - 0.4 * t) end, 500) == 0)
  assert(run(function(t) return text("True", 1772870 + 58 * t) end, 300) == 0)
end)
test("something eaten, drained or refilled is reported within two looks", function()
  local n, last = run(function(t) return text("True", t < 20 and 80 or 55, 600 - t) end, 21.5)
  assert(n >= 1 and last:find("55.0"), "not noticed")
  n, last = run(function(t) return text("True", t < 20 and 0.8 or 0.5) end, 21.5); assert(n >= 1 and last:find("0.5"))
end)
test("and it is quiet again afterwards", function()
  local n = run(function(t) return text("True", t < 20 and 80 or 55, 600 - t) end, 400); assert(n <= 2, "reported " .. n .. " times")
end)
test("a plant: growing, drying and light rain are its own doing; watering, feeding and picking are not", function()
  local own = { [2] = 0.01, [3] = 10, [4] = -0.3 }
  local function count(f, seconds)
    local m, n, last = D.new(f(0), 0), 0, f(0)
    for t = 0, seconds, 0.4 do local r = D.look(m, f(t), t * 1000, own); if r ~= last then n, last = n + 1, r end end
    return n, last
  end
  local function plant(grow, food, water, fruit) return text("True", grow, food, water, fruit, 500, 0) end
  assert(count(function(t) t = t // 5 * 5; return plant(t / 900, 5 - t / 200, 800 - t, t / 300) end, 600) == 0)
  local n, last = count(function(t) return plant(0.5, 0, (t < 200 and 300 - t or 180) , 0) end, 210); assert(n == 1 and last:find("180.0"), "watered: " .. n)
  assert(count(function(t) return plant(0.5, t < 50 and 0 or 1, 300, 0) end, 60) == 1)
  assert(count(function(t) return plant(0.5, 0, 300, t < 50 and 0.9 or 0) end, 60) == 1)
end)
test("a switch is reported at once, with the numbers of that moment", function()
  local m = D.new(text("False", 10), 0); D.look(m, text("False", 9.7), 300)
  assert(D.look(m, text("True", 9.4), 600) == text("True", 9.4))
end)
print(string.format("\n%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
