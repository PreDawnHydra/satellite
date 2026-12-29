-- Offline tests for the shared weather message and the matching logic. Run with scripts/test-lua.sh.
local ROOT = arg[1]
package.path = ROOT .. "/src/lua/VotVMP/Scripts/?.lua;" .. package.path
local W = require("weather_core")
local failed, passed = 0, 0
local function test(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if ok then passed = passed + 1; print("ok    " .. name) else failed = failed + 1; print("FAIL  " .. name .. "\n" .. err) end
end
local function clear() return { raining = false, rain = 0, strength = 0, lightning = 120, stop = 120, wind_speed = 0, snow = false, thick = 0,
  target = { 1, 2, 3 }, offset = { 4, 5, 6 }, fogs = {} } end
local function fog(a) return { time = 10, alpha = a, duration = 600, phase = 3, strength = 1.5, permanent = false, permafog = false } end
local function close(a, b) return math.abs(a - b) < 1e-3 end

test("the message survives packing, with fog", function()
  local w = clear(); w.raining, w.snow, w.rain, w.strength, w.thick = true, true, 0.4, 0.8, 0.25
  w.fogs = { fog(0.5), fog(0.1) }; w.fogs[2].permanent = true
  local seq, r = W.read(W.write(77, w))
  assert(seq == 77 and r.raining and r.snow and close(r.rain, 0.4) and close(r.strength, 0.8) and close(r.thick, 0.25))
  for i = 1, 3 do assert(close(r.target[i], w.target[i]) and close(r.offset[i], w.offset[i])) end
  assert(#r.fogs == 2 and close(r.fogs[1].alpha, 0.5) and r.fogs[2].permanent and not r.fogs[1].permanent and close(r.fogs[2].duration, 600))
end)
test("damaged messages are refused without an error", function()
  local w = clear(); w.fogs = { fog(0.5) }
  local m = W.write(1, w)
  for cut = 1, #m - 1 do assert(W.read(m:sub(1, cut)) == nil, "accepted " .. cut) end
  w.rain = 0 / 0; assert(W.read(W.write(1, w)) == nil)
  assert(W.read_strike("\54\1ab") == nil)
end)
test("nothing to do when both are the same, also after the trip", function()
  local w = clear(); w.raining, w.rain, w.strength, w.fogs = true, 0.33, 0.77, { fog(0.123) }
  local _, r = W.read(W.write(1, w))
  assert(next(W.plan(r, w)) == nil)
end)
test("every kind of difference is noticed", function()
  local h = clear(); h.raining = true; h.strength = 0.5; assert(W.plan(h, clear()).rain)
  local m = clear(); m.raining = true; m.strength = 0.9; assert(W.plan(clear(), m).rain, "rain that has to stop")
  h = clear(); h.snow = true; assert(W.plan(h, clear()).snow)
  h = clear(); h.rain = 0.5; assert(W.plan(h, clear()).level == 0.5)
  h = clear(); h.target[2] = 30; assert(W.plan(h, clear()).wind)
  h = clear(); h.fogs = { fog(0.2) }; local p = W.plan(h, clear()); assert(p.add_fog == 1 and p.fog)
  m = clear(); m.fogs = { fog(0.2), fog(0.3) }; assert(W.plan(clear(), m).drop_fog == 2)
  m.fogs = { fog(0.9) }; h.fogs = { fog(0.2) }; p = W.plan(h, m); assert(p.fog and not p.add_fog)
end)
test("starting and stopping is news, slow ramps are not", function()
  local a, b = clear(), clear(); assert(W.changed(nil, a)); assert(not W.changed(a, b))
  b.rain = 0.05; assert(not W.changed(a, b)); b.raining = true; assert(W.changed(a, b))
  b = clear(); b.fogs = { fog(0) }; assert(W.changed(a, b)); b = clear(); b.snow = true; assert(W.changed(a, b))
end)
print(string.format("\n%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
