-- Offline tests for the headings of the character menu. Run with scripts/test-lua.sh.
package.path = arg[1] .. "/src/lua/VotVMP/Scripts/?.lua;" .. package.path
local S = require("skin_sections")
local failed, passed = 0, 0
local function test(name, fn) local ok, e = xpcall(fn, debug.traceback); if ok then passed = passed + 1; print("ok    " .. name) else failed = failed + 1; print("FAIL  " .. name .. "\n" .. e) end end
local function list(root, files, downloaded) local l = {}; for path, names in pairs(files) do for _, n in ipairs(names) do l[n] = { path = root .. "/" .. path, root = root, title = n:gsub("_", " "), downloaded = downloaded or false } end end return l end
test("as in a mod manager: a big mod, and two packs of different mods in one folder", function()
  for _, root in ipairs({ "Z:/home/x/profile/shimloader/pak", "C:/game/Content/Paks" }) do for _, between in ipairs({ "", "LogicMods/", "~mods/" }) do
    local o = S.of(list(root, { [between .. "The_Epic_Gamers-Halo_CE_Spartans/halo_ce_red.pak"] = { "halo_ce_red" }, [between .. "The_Epic_Gamers-Halo_CE_Spartans/halo_ce_blue.pak"] = { "halo_ce_blue" },
      [between .. "KeptModels-Multivoid/new_jersey_bunny.pak"] = { "new_jersey_bunny" }, [between .. "KeptModels-Multivoid/scientists.pak"] = { "luther", "walter" } }))
    assert(o.halo_ce_red == "Halo CE Spartans" and o.halo_ce_blue == o.halo_ce_red, o.halo_ce_red)
    assert(o.new_jersey_bunny == "new jersey bunny", o.new_jersey_bunny); assert(o.luther == "Scientists" and o.walter == "Scientists", o.luther)
  end end
end)
test("packs just dropped into the game's folder", function()
  local o = S.of(list("C:/g/Paks", { ["halo_ce_red.pak"] = { "halo_ce_red" }, ["halo_ce_blue.pak"] = { "halo_ce_blue" }, ["fox.pak"] = { "fox" } }))
  assert(o.halo_ce_red == "Halo Ce" and o.halo_ce_blue == "Halo Ce" and o.fox == "fox", o.halo_ce_red)
end)
test("a mod with one pack, and a version in the folder's name", function()
  local o = S.of(list("C:/p", { ["Someone-Red_Fox-1.2.0/fox.pak"] = { "fox" } })); assert(o.fox == "Red Fox", o.fox)
end)
test("downloaded ones say so", function() local o = S.of(list("C:/d", { ["fox.pak"] = { "fox" } }, true)); assert(o.fox == "fox (downloaded)", o.fox) end)
test("odd names do no harm", function() local o = S.of({ a = { path = "x", root = "", title = "A" }, b = { path = "/_.pak", root = "/zzz", title = "B" }, c = { path = "C:/r/-/-.PAK", root = "C:/r", title = "C" } }); assert(o.a and o.b and o.c) end)
print(string.format("\n%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
