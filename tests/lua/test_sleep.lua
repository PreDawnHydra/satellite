-- Offline tests for sleeping together.
package.path = arg[1] .. "/src/lua/VotVMP/Scripts/?.lua;" .. package.path
local C = require("sleep_core")
local n = 0
local function ok(c, m) assert(c, m); n = n + 1 end
local t = C.read(C.pack({ [1] = C.ASLEEP, [2] = C.AWAKE, [7] = C.RESTED }))
ok(t[1] == C.ASLEEP and t[2] == nil and t[7] == C.RESTED)
ok(next(C.read(C.pack({}))) == nil)
for _, bad in ipairs({ "", "\93", "\93\2\1\1", "\93\1\1\9", "\93\1\1\0", "\93\0\1" }) do ok(not C.read(bad)) end
ok(C.read_mine(C.pack_mine(2)) == 2 and not C.read_mine("\93\3") and not C.read_mine("\93") and not C.read_mine("\93\1\1"))
local function is(living, states, a, all, enough) local x, y, z = C.count(living, states); ok(x == a and y == all and z == enough, a .. " of " .. #living) end
is({ 1, 2, 3 }, { [1] = 1 }, 1, false, false)
is({ 1, 2, 3 }, { 1, 2, 1 }, 3, true, false)
is({ 1, 2, 3 }, { 2, 2, 2 }, 3, true, true)
is({ 2, 3 }, { [2] = 1, [3] = 1 }, 2, true, false)          -- 1 is dead: does not hold the night up
is({}, { 1 }, 0, false, false)
-- a sleeper alone rests as fast as in the game alone, but is not woken by it
local v, frames = 40, 0
for _ = 1, 60 * 60 do local g = 0.0675 / 60; v = C.rest(v + g, g, 20, false, false, 98); frames = frames + 1; if v >= 98 then break end end
ok(v == 98 and math.abs(frames / 60 - 58 / 1.35) < 1, "rested after " .. frames / 60)
ok(C.rest(98.5, 0.5, 20, true, false, 98) == 98)            -- everybody sleeps, somebody still needs more
ok(C.rest(98.5, 0.5, 20, true, true, 98) == 98.5)           -- everybody has had enough: up
ok(C.rest(60, 20, 20, false, false, 98) == 60)              -- a jump (pills, food) is not multiplied
ok(C.rest(60, -0.1, 20, false, false, 98) == 60)
print("sleep: " .. n .. " checks ok")
