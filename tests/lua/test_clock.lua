-- Offline tests for the clock follower and its packet. Run with scripts/test-lua.sh.
local ROOT = arg[1]
package.path = ROOT .. "/src/lua/VotVMP/Scripts/?.lua;" .. package.path
local F = require("clock_follow")
local P = require("proto")
local failed, passed = 0, 0
local function test(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if ok then passed = passed + 1; print("ok    " .. name) else failed = failed + 1; print("FAIL  " .. name .. "\n" .. err) end
end
local function near(a, b, tol, what) if math.abs(a - b) > tol then error((what or "value") .. ": expected " .. b .. ", got " .. a, 2) end end
local function msg(seq, host_ms, abs, scale, max)
  max = max or 4500
  return { seq = seq, host_ms = host_ms, day = abs % max, day_number = abs // max, total = abs, scale = scale or 1, max = max }
end

test("the packet survives packing", function()
  local m = P.read_clock(P.clock(msg(7, 123456, 4500 * 3 + 1234.5, 2)))
  assert(m.seq == 7 and m.host_ms == 123456 and m.day_number == 3 and m.scale == 2 and m.max == 4500)
  near(m.day, 1234.5, 0.001)
  assert(P.read_clock("\17short") == nil)
end)

test("between reports the follower runs at the reported speed", function()
  local f = F.new()
  assert(F.accept(f, msg(1, 1000, 100), 50000))
  local day, n = F.at(f, 50500)
  near(day, 100.5, 0.001); assert(n == 0)
end)

test("a simulated hour with jittery, lossy delivery stays within a quarter second", function()
  math.randomseed(7)
  local f = F.new()
  local worst = 0
  local seq = 0
  for ms = 0, 3600000, 16 do                       -- one frame every 16 ms
    local truth = 4000 + ms / 1000                 -- host clock, crosses midnight at 500 s
    if ms % 1000 == 0 then
      seq = seq + 1
      if math.random() > 0.2 then                  -- 20 % of reports are lost
        local delay = math.random(10, 120)         -- and the rest arrive late by a varying amount
        F.accept(f, msg(seq, ms, truth), ms + delay)
      end
    end
    local day, n = F.at(f, ms)
    if day then
      local err = math.abs((n * 4500 + day) - truth)
      if ms > 5000 and err > worst then worst = err end
    end
  end
  print(string.format("      (worst error %.3f s of game time)", worst))
  if worst > 0.25 then error("worst error " .. worst) end
end)

test("midnight rolls the day number over", function()
  local f = F.new()
  F.accept(f, msg(1, 0, 4499.5), 0)
  local day, n = F.at(f, 1000)
  near(day, 0.5, 0.001); assert(n == 1)
end)

test("faster time (sleeping) is followed from the measured rate, not the nominal speed", function()
  local f = F.new()
  F.accept(f, msg(1, 0, 100, 1), 0)
  F.accept(f, msg(2, 1000, 130, 1), 1000)          -- 30 game seconds passed in one real second
  local day = F.at(f, 1500)
  near(day, 145, 0.01)
end)

test("a paused host holds the follower still", function()
  local f = F.new()
  F.accept(f, msg(1, 0, 100, 1), 0); F.accept(f, msg(2, 1000, 100, 1), 1000)
  near(F.at(f, 1900), 100, 0.001)
end)

test("a jump (time set, sleep ended) is taken at once without a wild rate", function()
  local f = F.new()
  F.accept(f, msg(1, 0, 100), 0); F.accept(f, msg(2, 1000, 101), 1000)
  F.accept(f, msg(3, 1100, 3000), 1100)            -- jumped ahead 2900 s in 0.1 s
  local day = F.at(f, 1200)
  near(day, 3000.1, 0.01, "after a forward jump")
  F.accept(f, msg(4, 1200, 50), 1200)              -- and back
  near(F.at(f, 1300), 50.1, 0.01, "after a backward jump")
end)

test("when reports stop the follower runs on briefly, then holds", function()
  local f = F.new()
  F.accept(f, msg(1, 0, 100), 0)
  local d1, _, _, h1 = F.at(f, 2000); near(d1, 102, 0.001); assert(h1 == false)
  local d2, _, _, h2 = F.at(f, 60000); near(d2, 110, 0.001); assert(h2 == true)
end)

test("old, repeated and impossible reports are refused", function()
  local f = F.new()
  assert(F.accept(f, msg(10, 0, 100), 0))
  assert(not F.accept(f, msg(9, 1000, 999), 1000), "older report accepted")
  assert(not F.accept(f, msg(10, 1000, 999), 1000), "repeated report accepted")
  local nan = 0 / 0
  for _, bad in ipairs({
    { day = nan }, { day = -1 }, { day = 99999 }, { total = math.huge }, { total = -5 }, { scale = -1 }, { scale = 1e9 },
    { max = 0 }, { max = nan }, { day_number = -1 }, { day_number = 1e12 },
  }) do
    local m = msg(11, 1000, 200)
    for k, v in pairs(bad) do m[k] = v end
    assert(not F.accept(f, m, 1000), "accepted a report with bad " .. next(bad))
  end
  near(F.at(f, 500), 100.5, 0.001, "state after refused reports")
  assert(F.accept(f, msg(11, 1000, 101), 1000))
end)

test("the sequence number may wrap around", function()
  local f = F.new()
  assert(F.accept(f, msg(0xFFFFFFFF, 0, 100), 0))
  assert(F.accept(f, msg(0, 1000, 101), 1000))
end)

print(string.format("\n%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
