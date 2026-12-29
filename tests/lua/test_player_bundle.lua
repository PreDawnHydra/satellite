-- Offline tests for the save-file library and the player bundle logic. Run with scripts/test-lua.sh.
-- Fixtures are real saves written by the game in the test map:
--   host_world.sav       host with one broom in the inventory, 3 container stack entries
--   joiner_backpack.sav  player with a shovel in the inventory, a worn backpack holding a hammer (stack entry 4),
--                        and a cardboard box on the ground holding a shovel (stack entry 3, world state)
-- Extra saves named in the environment variable VOTVMP_REAL_SAVES (separated by ';') get the generic checks.
local ROOT = arg[1]
package.path = ROOT .. "/src/lua/VotVMP/Scripts/?.lua;" .. package.path
local Gv = require("gvas")

local function read(path) local f = assert(io.open(path, "rb")); local d = f:read("a"); f:close(); return d end
local containers = {}
for line in io.lines(ROOT .. "/tests/fixtures/container_classes.txt") do containers[line] = true end
local NAMES = {}
for _, n in ipairs({ "playerTransform", "subLevelPlayerPositions", "inventoryData", "equipment", "hold", "beginEquipment", "health", "p_health",
  "maxHealth", "food", "sleep", "coffeePower", "Strength", "agility", "food_consumed", "food_tolerance", "battery",
  "flashlightBattery" }) do NAMES[n] = true end
local function make(extra)
  local cfg = { names = NAMES, aligned = { subLevelPlayerPositions = true }, stack = "GObjStack", save_struct = "struct_save",
    player_index = 0, is_container = function(path) return containers[path:match("([^%.]+)$")] == true end }
  for k, v in pairs(extra or {}) do cfg[k] = v end
  return require("player_bundle")(cfg)
end
local B = make()

local failed, passed = 0, 0
local function test(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if ok then passed = passed + 1; print("ok    " .. name) else failed = failed + 1; print("FAIL  " .. name .. "\n" .. err) end
end
local function eq(a, b, what) if a ~= b then error((what or "values") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end
local function has(list, v) for _, x in ipairs(list) do if x == v then return true end end return false end
local function props_of(bytes) local t = {}; for _, p in ipairs(assert(Gv.split(bytes)).props) do t[p.name] = p end; return t end
local function stack_of(bytes) local p = props_of(bytes).GObjStack; return p and Gv.open_struct_array(p).elements or {} end

local HOST = read(ROOT .. "/tests/fixtures/host_world.sav")
local JOINER = read(ROOT .. "/tests/fixtures/joiner_backpack.sav")

local function generic(label, bytes, small)
  test(label .. ": split and join give back the same bytes", function()
    eq(Gv.join(assert(Gv.split(bytes))), bytes)
  end)
  test(label .. ": every array of structs survives open and close unchanged", function()
    local n = 0
    for _, p in ipairs(Gv.split(bytes).props) do
      if p.type == "ArrayProperty" and Gv.array_count(p) and p.bytes:find("StructProperty", 1, true) then
        local ok, arr = pcall(Gv.open_struct_array, p)
        if ok then eq(Gv.close_struct_array(arr).bytes, p.bytes, p.name); n = n + 1 end
      end
    end
    if n == 0 and not small then error("no struct arrays were checked") end
  end)
  test(label .. ": putting a save's own bundle back into it changes nothing the game reads", function()
    local bundle = assert(B.extract(bytes))
    assert(B.check(bundle))
    local again = assert(B.apply(bytes, bundle))
    local a, b = props_of(bytes), props_of(again)
    for name, p in pairs(a) do
      if name ~= "GObjStack" and not NAMES[name] then eq(b[name] and b[name].bytes, p.bytes, name) end
    end
    eq(assert(B.extract(again)), bundle, "bundle after a round trip")
    -- the entries of the original stack are still where they were
    local s1, s2 = stack_of(bytes), stack_of(again)
    for i = 2, #s1 do eq(s2[i], s1[i], "stack entry " .. (i - 1)) end
  end)
  test(label .. ": a new player gets none of this save's character", function()
    local fresh = assert(B.apply(bytes, nil))
    local p = props_of(fresh)
    for name in pairs(NAMES) do if p[name] then error("personal property left in: " .. name) end end
    local d = B.describe(fresh)
    if d.entries[1] then eq(#d.entries[1], 0, "items in the new player's inventory") end
    local a = props_of(bytes)
    for name, q in pairs(a) do if name ~= "GObjStack" and not NAMES[name] then eq(p[name] and p[name].bytes, q.bytes, name) end end
    eq(Gv.join(assert(Gv.split(fresh))), fresh)
  end)
end
generic("host fixture", HOST)
generic("joiner fixture", JOINER)
for path in (os.getenv("VOTVMP_REAL_SAVES") or ""):gmatch("[^;]+") do
  local bytes = read(path)
  generic("real save " .. path:match("([^/]+)$"), bytes, #bytes < 10000)
end

test("the fixtures are what the tests assume", function()
  local h, j = B.describe(HOST), B.describe(JOINER)
  eq(#h.entries, 3, "host stack entries"); eq(table.concat(h.entries[1], ","), "prop_broom_C")
  eq(#j.entries, 5, "joiner stack entries"); eq(table.concat(j.entries[1], ","), "prop_shovel_C")
  eq(table.concat(j.entries[5], ","), "prop_hammer_C")
  if not has(j.refs, "equipment:4") then error("the worn backpack's reference was not found: " .. table.concat(j.refs, " ")) end
end)

test("a bundle holds only the player's things, renumbered", function()
  local bundle = assert(B.extract(JOINER))
  local d = B.describe(bundle)
  for name in pairs(d.props) do if not NAMES[name] and name ~= "GObjStack" then error("world property in bundle: " .. name) end end
  eq(#d.entries, 2, "bundle entries")                 -- inventory + backpack; the box on the ground is world state
  eq(table.concat(d.entries[1], ","), "prop_shovel_C")
  eq(table.concat(d.entries[2], ","), "prop_hammer_C")
  eq(table.concat(d.refs, " "), "equipment:1")
end)

test("a returning player gets their own things inside the host's world", function()
  local bundle = assert(B.extract(JOINER))
  local world = assert(B.apply(HOST, bundle))
  local d = B.describe(world)
  eq(#d.entries, 4, "stack entries")                   -- the host's 3 + the backpack
  eq(table.concat(d.entries[1], ","), "prop_shovel_C", "inventory")
  eq(table.concat(d.entries[4], ","), "prop_hammer_C", "backpack contents")
  eq(table.concat(d.refs, " "), "equipment:3", "backpack reference")
  local w, h, b = props_of(world), props_of(HOST), props_of(bundle)
  for name, p in pairs(h) do if name ~= "GObjStack" and not NAMES[name] then eq(w[name].bytes, p.bytes, "world property " .. name) end end
  eq(#w.equipment.bytes, #b.equipment.bytes, "equipment size")
  eq(w.inventoryData.bytes, b.inventoryData.bytes, "inventory mirror")
  if w.inventoryData.bytes == h.inventoryData.bytes then error("the host's inventory was sent to the joiner") end
  local hs, ws = stack_of(HOST), stack_of(world)
  eq(ws[2], hs[2]); eq(ws[3], hs[3])
  if world:find("prop_broom_C", 1, true) and B.describe(world).entries[1][1] == "prop_broom_C" then error("host's broom in the joiner's inventory") end
end)

test("containers inside carried containers travel too, two levels deep", function()
  -- Build the case from game-written pieces: the worn backpack's own saved object (it refers to entry 4) is
  -- copied into the backpack's contents and pointed at entry 3, the box that holds a shovel.
  local parts = Gv.split(JOINER)
  local equipment = Gv.find(parts, "equipment")
  local d = equipment.bytes .. Gv.NONE
  local item
  Gv.find_structs(d, 1, "struct_save", function(pos)
    local stop = Gv.scan_list(d, pos)
    local bytes = d:sub(pos, stop - 1)
    if not item and #B.describe(Gv.join({ header = parts.header, tail = parts.tail,
        props = { { name = "equipment", type = equipment.type, bytes = equipment.bytes, value_offset = equipment.value_offset } } })).refs > 0
        and bytes:find("prop_backpack", 1, true) then item = bytes end
  end)
  assert(item, "no backpack object found in the fixture")
  local stack = Gv.open_struct_array(Gv.find(parts, "GObjStack"))
  -- the backpack's contents entry: open its item array and add the copied container, pointing at entry 3
  local entry = stack.elements[5]
  local new_entry
  Gv.scan_list(entry, 1, function(name, type_name, value, size, start)
    local prop = { name = name, type = type_name, bytes = entry:sub(start, value + size - 1), value_offset = value - start + 1 }
    local arr = Gv.open_struct_array(prop)
    -- find the integer 4 in the copied item that the library reports as its reference
    local pos
    for off = 1, #item - 3 do
      if string.unpack("<i4", item, off) == 4 then
        local trial = Gv.patch_ints(item, { { off, 3 } })
        arr.elements[2] = trial
        local probe = entry:sub(1, start - 1) .. Gv.close_struct_array(arr).bytes .. entry:sub(value + size)
        stack.elements[5] = probe
        local p2 = { header = parts.header, tail = parts.tail, props = { Gv.close_struct_array(stack) } }
        local refs = B.describe(Gv.join(p2)).refs
        if has(refs, "entry4:3") then pos = off; new_entry = probe; break end
      end
    end
    assert(pos, "could not build the nested case")
  end)
  stack.elements[5] = new_entry
  for i, p in ipairs(parts.props) do if p.name == "GObjStack" then parts.props[i] = Gv.close_struct_array(stack) end end
  local nested = Gv.join(parts)

  local bundle = assert(B.extract(nested))
  assert(B.check(bundle))
  local bd = B.describe(bundle)
  eq(#bd.entries, 3, "bundle entries")
  eq(table.concat(bd.refs, " "), "equipment:1 entry1:2")
  eq(table.concat(bd.entries[3], ","), "prop_shovel_C")
  local wd = B.describe(assert(B.apply(HOST, bundle)))
  eq(#wd.entries, 5)
  eq(table.concat(wd.refs, " "), "equipment:3 entry3:4")
  eq(table.concat(wd.entries[5], ","), "prop_shovel_C")
  eq(table.concat(wd.entries[1], ","), "prop_shovel_C")
end)

test("two players' bundles never mix", function()
  local a = assert(B.extract(JOINER))                  -- shovel + backpack(hammer)
  local b = assert(B.extract(HOST))                    -- broom
  local wa, wb = B.describe(assert(B.apply(HOST, a))), B.describe(assert(B.apply(JOINER, b)))
  eq(table.concat(wa.entries[1], ","), "prop_shovel_C")
  eq(table.concat(wb.entries[1], ","), "prop_broom_C")
  eq(#wb.entries, 5); eq(table.concat(wb.entries[4], ","), "prop_shovel_C", "box on the ground keeps its contents")
  eq(#wb.refs, 0, "broom player wears no backpack")    -- the joiner's own equipment must be gone
end)

test("a world without any container stack still takes a bundle", function()
  local parts = Gv.split(HOST)
  local kept = {}
  for _, p in ipairs(parts.props) do if p.name ~= "GObjStack" then kept[#kept + 1] = p end end
  parts.props = kept
  local bare = Gv.join(parts)
  local d = B.describe(assert(B.apply(bare, assert(B.extract(JOINER)))))
  eq(#d.entries, 2); eq(table.concat(d.entries[1], ","), "prop_shovel_C"); eq(table.concat(d.refs, " "), "equipment:1")
  eq(#B.describe(assert(B.apply(bare, nil))).entries, 0)
end)

-- Taking over a level somebody else kept (world_keep.lua)
local function world_refs(bytes, name)                -- container class or key -> number, for one property
  local t = B.study(bytes); return t.refs[name] or {}
end
local function entry_at(bytes, i) return stack_of(bytes)[i + 1] end
test("their level comes with the contents of its containers, my own things stay mine", function()
  local study = assert(B.study(JOINER))
  local out = assert(B.merge(study, HOST, {}))
  local a, b = world_refs(JOINER, "subLevelData_objects"), world_refs(out, "subLevelData_objects")
  assert(#a > 0, "no containers in the fixture"); eq(#a, #b)
  for i = 1, #a do eq(entry_at(out, b[i][2]), entry_at(JOINER, a[i][2]), "contents " .. i) end
  eq(entry_at(out, 0), entry_at(HOST, 0), "my inventory")
  for name in pairs(NAMES) do assert(not props_of(out)[name], name .. " must not travel") end
end)
test("a number in use here is not overwritten: their container gets a new one", function()
  local study = assert(B.study(JOINER))
  local a = world_refs(JOINER, "subLevelData_objects")
  local mine = assert(B.apply(HOST, assert(B.extract(JOINER))))           -- somebody with things of their own
  local live = {}
  for i = 0, #stack_of(mine) - 1 do live[#live + 1] = i end                -- everything is in use
  local out = assert(B.merge(study, mine, live))
  for i, e in ipairs(stack_of(mine)) do eq(stack_of(out)[i], e, "entry " .. i) end
  local b = world_refs(out, "subLevelData_objects")
  for i = 1, #a do
    assert(b[i][2] >= #stack_of(mine), "took number " .. b[i][2])
    eq(entry_at(out, b[i][2]), entry_at(JOINER, a[i][2]), "contents " .. i)
  end
end)
test("doing it again and again does not make the save grow", function()
  local w = HOST
  local n
  for k = 1, 5 do
    w = assert(B.merge(assert(B.study(JOINER)), w, {}))
    if k == 1 then n = #stack_of(w) else eq(#stack_of(w), n) end
  end
end)
test("only the separate areas: everything else in the list stays as it is here", function()
  local out = assert(B.merge(assert(B.study(JOINER)), HOST, {}, { subLevelData_objects = true }))
  for i, e in ipairs(stack_of(HOST)) do eq(stack_of(out)[i], e, "entry " .. i) end
  for name in pairs(props_of(out)) do assert(name == "subLevelData_objects" or name == "GObjStack", name) end
end)
test("only the areas, with their containers' numbers in use here", function()
  local name, live = "subLevelData_objects", {}
  for i = 0, 50 do live[i + 1] = i end
  local out = assert(B.merge(assert(B.study(JOINER)), JOINER, live, { [name] = true }))
  local r, was = world_refs(out, name), world_refs(JOINER, name)
  assert(#r == 1 and r[1][2] >= #stack_of(JOINER)); eq(entry_at(out, r[1][2]), entry_at(JOINER, was[1][2]))
end)

test("a reference to a missing entry is cut, not redirected", function()
  local parts = Gv.split(JOINER)
  local stack = Gv.open_struct_array(Gv.find(parts, "GObjStack"))
  stack.elements[5] = nil                              -- the backpack's entry disappears
  for i, p in ipairs(parts.props) do if p.name == "GObjStack" then parts.props[i] = Gv.close_struct_array(stack) end end
  local bundle = assert(B.extract(Gv.join(parts)))
  local d = B.describe(bundle)
  eq(#d.entries, 1); eq(table.concat(d.refs, " "), "equipment:-1")
  assert(B.check(bundle))
end)

test("the host refuses bundles that are not bundles", function()
  local bundle = assert(B.extract(JOINER))
  eq(B.check(""), nil); eq(B.check("GVAS"), nil); eq(B.check(string.rep("\255", 5000)), nil)
  eq(B.check(JOINER), nil, "a whole world save offered as a bundle")
  eq(B.apply(HOST, JOINER), nil, "apply with a whole world save")
  -- cut off at many lengths: never an error, never accepted
  for cut = 1, #bundle - 1, 53 do
    local ok, res = pcall(B.check, bundle:sub(1, cut))
    if not ok then error("check threw at length " .. cut .. ": " .. tostring(res)) end
    if res then error("a bundle cut at " .. cut .. " of " .. #bundle .. " was accepted") end
    local ok2, res2 = pcall(B.apply, HOST, bundle:sub(1, cut))
    if not ok2 or res2 then error("apply accepted or threw on a cut bundle at " .. cut) end
  end
end)

test("the host refuses references that point outside the bundle", function()
  local bundle = assert(B.extract(JOINER))
  local at
  local parts = Gv.split(bundle)
  for _, bad in ipairs({ 0, 2, 999, 2147483647 }) do
    local changed = { header = parts.header, tail = parts.tail, props = {} }
    for i, p in ipairs(parts.props) do
      changed.props[i] = p
      if p.name == "equipment" then
        -- find the backpack's stored index (value 1) by asking the library where the references are
        local pos
        local probe = make({ is_container = function() return true end })
        local d = p.bytes .. Gv.NONE
        Gv.find_structs(d, 1, "struct_save", function() end)
        for off = p.value_offset, #p.bytes - 3 do
          if string.unpack("<i4", p.bytes, off) == 1 then
            local trial = Gv.patch_ints(p.bytes, { { off, 77 } })
            local tp = { header = parts.header, tail = parts.tail, props = { { name = p.name, type = p.type, bytes = trial, value_offset = p.value_offset } } }
            local okd, dd = pcall(B.describe, Gv.join(tp))
            if okd and dd.refs[1] == "equipment:77" then pos = off; break end
          end
        end
        assert(pos, "could not locate the reference to tamper with")
        at = pos
        changed.props[i] = { name = p.name, type = p.type, value_offset = p.value_offset, bytes = Gv.patch_ints(p.bytes, { { pos, bad } }) }
      end
    end
    eq(B.check(Gv.join(changed)), nil, "bundle with reference " .. bad)
    eq(B.apply(HOST, Gv.join(changed)), nil, "apply with reference " .. bad)
  end
  assert(at)
end)

test("random damage inside a bundle never crashes the host", function()
  local bundle = assert(B.extract(JOINER))
  math.randomseed(12345)
  local accepted = 0
  for _ = 1, 400 do
    local pos = math.random(1, #bundle)
    local damaged = bundle:sub(1, pos - 1) .. string.char(math.random(0, 255)) .. bundle:sub(pos + 1)
    local ok, res = pcall(B.apply, HOST, damaged)
    if not ok then error("apply threw: " .. tostring(res)) end
    if res then
      accepted = accepted + 1
      -- whatever was accepted must still be a readable save with the host's world untouched
      local w, h = props_of(res), props_of(HOST)
      for name, p in pairs(h) do if name ~= "GObjStack" and not NAMES[name] then eq(w[name].bytes, p.bytes, name) end end
      local hs, ws = stack_of(HOST), stack_of(res)
      eq(ws[2], hs[2]); eq(ws[3], hs[3])
    end
  end
  print("      (" .. accepted .. " of 400 damaged bundles were still well-formed)")
end)

test("a per-level position list of the wrong length is dropped", function()
  local bundle = assert(B.extract(JOINER))
  local parts = Gv.split(HOST)
  for i, p in ipairs(parts.props) do
    if p.name == "subLevelPlayerPositions" then
      local arr = Gv.open_struct_array(p)
      arr.elements[#arr.elements + 1] = arr.elements[1]
      parts.props[i] = Gv.close_struct_array(arr)
    end
  end
  local world = assert(B.apply(Gv.join(parts), bundle))
  if props_of(world).subLevelPlayerPositions then error("a misaligned position list was used") end
  if not props_of(assert(B.apply(HOST, bundle))).subLevelPlayerPositions then error("an aligned position list was dropped") end
end)

print(string.format("\n%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
