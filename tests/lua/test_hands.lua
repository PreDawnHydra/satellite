-- Offline tests for the message about what a player holds.
package.path = arg[1] .. "/src/lua/VotVMP/Scripts/?.lua;" .. package.path
local H = require("hands_proto")
local n = 0
local function ok(c, m) assert(c, m); n = n + 1 end
local h = { mesh = "/Game/meshes/hammer/newhammer.newhammer", sub = "", scale = { 1, 2, 0.5 }, turn = { -10, 179, 58 }, light = { 0.2, 50, 5000, 255, 200, 10 } }
local d = H.write(5, h)
local id, r = H.read(d)
ok(id == 5 and r.mesh == h.mesh and r.sub == "" and r.scale[2] == 2 and r.light[3] == 5000 and r.light[5] == 200 and r.turn[2] == 179)
local Pose = require("pose")
for _, t in ipairs({ { 10, 20, 30 }, { -10, -179, 58 }, { 0, 90, 0 } }) do
  local back = Pose.turn_on({ 5, 140, 0 }, Pose.turn_from({ 5, 140, 0 }, t)); ok(Pose.angle({ 0, 0, 0, back[1], back[2], back[3] }, { 0, 0, 0, t[1], t[2], t[3] }) < 0.01)
end
h.light = nil; local _, q = H.read(H.write(1, h)); ok(q and q.light == nil)
for i = 0, #d - 1 do ok(not H.read(d:sub(1, i)), "cut at " .. i) end
h.mesh = "C:/evil"; ok(not H.read(H.write(1, h))); h.mesh = "/Game/a b"; ok(not H.read(H.write(1, h)))
h.mesh = ""; h.scale = { 1e9, 1, 1 }; ok(not H.read(H.write(1, h))); h.scale = { 0 / 0, 1, 1 }; ok(not H.read(H.write(1, h)))
-- long things point ahead and a little up, whichever way they are modelled and however their holder sees them
for _, t in ipairs({ { -11, -179, 58 }, { 10, -4, 2 }, { 0, 0, 0 }, { 0, 180, 0 }, { -65, 0, 0 }, { 80, 33, -120 }, { 25, 188, 0 } }) do
  for k = 1, 3 do for _, s in ipairs({ 1, -1 }) do
    local lo, hi = { -3, -3, -3 }, { 3, 3, 3 }
    if s > 0 then lo[k], hi[k] = -31, 83 else lo[k], hi[k] = -83, 31 end
    local e = { 0, 0, 0 }; e[k] = s
    local v = Pose.point(Pose.hold_long(t, lo, hi, 40), e)
    ok(v[1] > 0.85 and v[3] > 0.35 and v[3] < 0.5 and v[2] > 0 and v[2] < 0.2)
  end end
end
ok(Pose.hold_long({ 0, 0, 0 }, { -10, -9, -8 }, { 10, 9, 8 }) == nil)                      -- not long
local e = Pose.point(Pose.hold_long({ 0, 180, 0 }, { -40, -2, -2 }, { 40, 2, 2 }), { -1, 0, 0 }); ok(e[1] > 0.85)   -- both ends alike: the end its holder sees ahead
print(string.format("\n%d passed, 0 failed", n))
