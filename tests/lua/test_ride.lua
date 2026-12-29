-- Offline tests for the messages about seats and vehicles.
package.path = arg[1] .. "/src/lua/VotVMP/Scripts/?.lua;" .. package.path
local R = require("ride_proto")
local n = 0
local function ok(c, m) assert(c, m); n = n + 1 end
local s = R.seat(3, { kind = 1, object = 77, x = -25, y = 1, z = 90, yaw = 12 })
local who, t = R.read_seat(s); ok(who == 3 and t.kind == 1 and t.object == 77 and t.z == 90)
for i = 0, #s - 1 do ok(not R.read_seat(s:sub(1, i))) end
ok(not R.read_seat(R.seat(3, { kind = 1, object = 1, x = 1e9, y = 0, z = 0, yaw = 0 }))); ok(not R.read_seat(R.seat(3, { kind = 9, object = 1, x = 0, y = 0, z = 0, yaw = 0 })))
-- a chair stands at any height of the world: its floor is told as a world height (refused until 0.7.0, seated players stood crouched on their chairs)
_, t = R.read_seat(R.seat(3, { kind = 2, object = 0, x = 0, y = 0, z = 12351, yaw = 90 })); ok(t and t.kind == 2 and t.z == 12351)
ok(not R.read_seat(R.seat(3, { kind = 1, object = 1, x = 0, y = 0, z = 12351, yaw = 0 }))); ok(not R.read_seat(R.seat(3, { kind = 2, object = 0, x = 0, y = 0, z = 0/0, yaw = 0 })))
local allowed = { fuel = true, lights = true }
local d = R.rig(5, { fuel = "99.5", lights = "True" })
local id, f = R.read_rig(d, allowed); ok(id == 5 and f.fuel == "99.5" and f.lights == "True")
for i = 0, #d - 1 do ok(not R.read_rig(d:sub(1, i), allowed)) end
ok(not R.read_rig(R.rig(5, { Key = "x" }), allowed), "a field that is nobody's business")
ok(R.news("True", "False")); ok(not R.news("99.9", "99.4", 1)); ok(R.news("99.9", "98.8", 1)); ok(R.news(nil, "1", 1)); ok(not R.news("(1.0,2.0)", "(1.2,2.0)", 1)); ok(R.news("(1.0,2.0)", "(1.0,4.0)", 1)); ok(R.news("(1.0)", "(1.0,4.0)", 1))
print(string.format("\n%d passed, 0 failed", n))
