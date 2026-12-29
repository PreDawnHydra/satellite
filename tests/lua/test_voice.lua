-- Voice chat: packets, who hears whom, how much one may send, volumes in the settings file.
package.path = "src/lua/VotVMP/Scripts/?.lua;" .. package.path
local V = require("voice_core")
local n = 0
local function is(what, got, want) n = n + 1; assert(got == want, what .. ": " .. tostring(got) .. " instead of " .. tostring(want)) end

local sound = "\0\1\2" .. string.rep("x", 60) .. "\0"
local number, flags, s = V.read_up(V.up(65535, 3, sound)); is("number", number, 65535); is("flags", flags, 3); is("sound", s, sound)
local id; id, number, flags, s = V.read_down(V.down(8, 0, 1, sound)); is("who", id, 8); is("number", number, 0); is("flags", flags, 1); is("sound", s, sound)
is("nothing in it", V.read_up(V.up(1, 1, "")), nil); is("too much", V.read_up(V.up(1, 1, string.rep("x", V.LARGEST + 1))), nil)
is("largest", select(3, V.read_up(V.up(1, 1, string.rep("x", V.LARGEST)))), string.rep("x", V.LARGEST))
is("unknown flags are dropped", select(2, V.read_up(V.up(1, 255, "x"))), 3)
math.randomseed(tonumber(os.getenv("SEED") or 7))
for _ = 1, 20000 do                                            -- anything at all may arrive
  local t = {}; for i = 1, math.random(0, 12) do t[i] = string.char(math.random(0, 255)) end
  V.read_up(table.concat(t)); V.read_down(table.concat(t))
end

local function at(x, dead, map) return { x = x, y = 0, z = 0, dead = dead, map = map or "a" } end
is("near", V.may_hear(at(0), at(1000)), true); is("at the end", V.may_hear(at(0), at(15000)), true); is("too far", V.may_hear(at(0), at(18000)), false)
is("up counts too", V.may_hear(at(0), { x = 0, y = 0, z = 18000, map = "a" }), false)
is("another map", V.may_hear(at(0), at(0, nil, "b")), false); is("loading", V.may_hear(at(0, nil, ""), at(0, nil, "")), false)
is("dead to living", V.may_hear(at(0, true), at(0)), false); is("living to dead", V.may_hear(at(0), at(90000, true)), true)
is("dead to dead, anywhere", V.may_hear(at(0, true), at(90000, true, "b")), true); is("living to dead on another map", V.may_hear(at(0), at(0, true, "b")), false)
is("place not known yet", V.may_hear(at(0), { map = "a" }), false)

local function let_through(per_second, seconds) local line, got = {}, 0; for i = 0, per_second * seconds - 1 do if V.allow(line, i * 1000 / per_second) then got = got + 1 end end return got end
is("talking for an hour", let_through(50, 3600), 180000)
n = n + 1; assert(let_through(2000, 10) < 670, "a flood gets through")
local line, got = {}, 0; for t = 0, 60 do for _ = 1, 50 do if V.allow(line, t * 1000) then got = got + 1 end end end; is("a second at once, again and again", got, 61 * 50)
is("a clock that jumps back", V.allow({ at = 1000, left = 5 }, 0), true)

local vols = { Bob = 50, ["J, K:=%1"] = 0, ["Zoë"] = 200, Usual = 100 }
local back = V.read_volumes(V.write_volumes(vols)); is("Bob", back.Bob, 50); is("odd name", back["J, K:=%1"], 0); is("other letters", back["Zoë"], 200); is("usual is not written", back.Usual, nil)
is("nothing", next(V.read_volumes("")), nil); is("damaged", next(V.read_volumes("::,%%,=:")), nil); is("too loud", V.read_volumes("a:99999").a, 200)
-- the device list: whole names, equal ones told apart, the system's own choice first
for _, m in ipairs({ "util", "config", "session" }) do package.loaded[m] = package.loaded[m] or {} end
local d = require("voice_page").named("a\tUSB Audio\nb\tA very long name of a headset (Some Maker High Definition Audio Device)\nc\tUSB Audio\n")
is("devices", #d, 4); is("default", d[1][1] .. d[1][2], "System default"); is("first of two", d[2][2], "USB Audio (1)"); is("second of two", d[4][2], "USB Audio (2)")
is("whole name", d[3][2], "A very long name of a headset (Some Maker High Definition Audio Device)"); is("its id", d[4][1], "c")
print("voice: " .. n .. " checks fine")
