-- Offline tests for reading skin packs: made-up ones, tampered ones, and the real ones in tools/skins_test if present.
local ROOT = arg[1]
package.path = ROOT .. "/src/lua/VotVMP/Scripts/?.lua;" .. package.path
local I = require("pak_index")
local failed, passed = 0, 0
local function test(name, fn) local ok, e = xpcall(fn, debug.traceback); if ok then passed = passed + 1; print("ok    " .. name) else failed = failed + 1; print("FAIL  " .. name .. "\n" .. e) end end
local function fs(s) return string.pack("<i4", #s + 1) .. s .. "\0" end
local SK = "VotV/Content/Mods/VOTVCoop/"
-- o: mount, dirs = { {dir, {names}} }, hide = path only in the hash table, seed
local function pack(o)
  local seed, entry, listing, hashes, n = o.seed or 77, 0, {}, {}, 0
  for _, d in ipairs(o.dirs) do
    listing[#listing + 1] = fs(d[1]) .. string.pack("<i4", #d[2])
    for _, f in ipairs(d[2]) do
      listing[#listing + 1] = fs(f) .. string.pack("<i4", entry)
      local path = d[1] .. f; if o.swap == f then path = o.hide end
      hashes[#hashes + 1] = string.pack("<i8i4", I.path_hash(path, seed), entry); entry = entry + 12; n = n + 1
    end
  end
  if o.hide and not o.swap then hashes[#hashes + 1] = string.pack("<i8i4", I.path_hash(o.hide, seed), entry) end
  local body = ("x"):rep(400)
  local h = string.pack("<i4", #hashes) .. table.concat(hashes)
  local l = string.pack("<i4", #o.dirs) .. table.concat(listing)
  local ha, la = #body, #body + #h
  local index = fs(o.mount or "../../../") .. string.pack("<i4i8", o.count or n, seed) .. string.pack("<i4I8I8", 1, ha, #h) .. ("\0"):rep(20) .. string.pack("<i4I8I8", 1, la, #l) .. ("\0"):rep(20) .. string.pack("<i4i4", 0, 0)
  local at = la + #l
  local tail = ("\0"):rep(16) .. "\0" .. string.pack("<I4I4I8I8", 0x5A6F12E1, 11, at, #index); tail = tail .. ("\0"):rep(221 - #tail)
  return body .. h .. l .. index .. tail
end
local function open(d) return I.read(function(o, n) return d:sub(o + 1, o + n) end, #d) end
local good = { dirs = { { SK, { "fox.uasset", "fox.uexp", "tex_fox.uasset", "tex_fox.uexp" } } } }

test("a proper skin pack", function() local s = assert(I.skins_only(assert(open(pack(good))))); assert(#s == 1 and s[1] == "fox") end)
test("a model with parts is one skin, two models are two", function()
  local s = I.skins_only(open(pack({ dirs = { { SK, { "fox.uasset", "fox_body.uasset", "fox_face_blink_1.uasset", "fox_red.uasset", "tex_fox_red.uasset", "hen.uasset" } } } })))
  assert(table.concat(s, ",") == "fox,fox_red,hen", table.concat(s or {}, ","))
end)
local function refused(o, why) local i = open(pack(o)); local s = i and I.skins_only(i); assert(not s, why) end
test("packs that carry anything else are refused", function()
  refused({ dirs = { { SK, { "fox.uasset" } }, { "VotV/Content/main/", { "mainPlayer.uasset" } } } }, "a game file")
  refused({ dirs = { { SK, { "fox.uasset", "evil.dll" } } } }, "another kind of file")
  refused({ dirs = { { SK .. "sub/", { "fox.uasset" } } } }, "another folder"); refused({ dirs = { { SK .. "../", { "fox.uasset" } } } }, "climbing out")
  refused({ mount = "../../../VotV/", dirs = good.dirs }, "another mount point"); refused({ dirs = { { SK, { "readme.uexp" } } } }, "no skin")
end)
test("a file hidden from the listing is noticed", function()
  refused({ dirs = good.dirs, hide = "VotV/Content/main/mainPlayer.uasset" }, "one more in the lookup table")
  refused({ dirs = good.dirs, hide = "VotV/Content/main/mainPlayer.uasset", swap = "fox.uexp" }, "one listed under a false name"); refused({ dirs = good.dirs, count = 9 }, "count")
end)
test("damaged packs give an error, never a crash", function()
  local d = pack(good)
  for i = 0, #d - 1, 3 do local x = open(d:sub(1, i)); assert(not x or not I.skins_only(x)) end
  math.randomseed(5); for _ = 1, 3000 do local p = math.random(#d); local x = open(d:sub(1, p - 1) .. string.char(math.random(0, 255)) .. d:sub(p + 1)); if x then I.skins_only(x) end end
end)
local p = io.popen('ls "' .. ROOT .. '"/tools/skins_test/*.pak 2>/dev/null'); local real = {}; for l in p:lines() do real[#real + 1] = l end p:close()
for _, f in ipairs(real) do test("real: " .. f:match("[^/]+$"), function()
  local h = io.open(f, "rb"); local size = h:seek("end"); local i, e = I.read(function(o, n) h:seek("set", o); return h:read(n) end, size); assert(i, e)
  local s, why = I.skins_only(i); assert(s, why); print("      " .. table.concat(s, ", ")); h:close()
end) end
print(string.format("\n%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
