-- Offline test of the session core (session.lua): several copies, joined through a made-up network, each in its own Lua
-- environment. Who keeps which level, and what is said about a level's world reaches exactly those it should.
local ROOT = arg[1]
local SRC = ROOT .. "/src/lua/VotVMP/Scripts/"
local failed, passed = 0, 0
local function test(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if ok then passed = passed + 1; print("ok    " .. name) else failed = failed + 1; print("FAIL  " .. name .. "\n" .. err) end
end
local NEWS = 200                                      -- a made-up message about the world of a level

local function game(net, n, name)
  local c = { map = "main", got = {}, events = {}, inbox = {}, n = n }
  local env = setmetatable({}, { __index = _G })
  local loaded = {}
  local stubs = {
    util = { now_ms = function() return net.now end, log = function() end, valid = function(o) return o ~= nil end,
      try = function(what, fn, ...) local r = table.pack(pcall(fn, ...)); if not r[1] then error(what .. ": " .. tostring(r[2]), 0) end return table.unpack(r, 2, r.n) end },
    config = { get = function(k) return ({ name = name, skin = "", player_id = string.format("%032x", n) })[k] end, set = function() end, num = function(k) return ({ port = 1, max_players = 8 })[k] end },
    game = { map_name = function() return c.map end, local_player = function() return {} end, game_version = function() return "x" end, controller = function() end, toast = function() end, tables = { menu_map = "menu" } },
    chat = { add = function() end },
  }
  env.require = function(m)
    if stubs[m] then return stubs[m] end
    if not loaded[m] then loaded[m] = assert(loadfile(SRC .. m:gsub("%.", "/") .. ".lua", "t", env))() end
    return loaded[m]
  end
  env.VotVMPNet_Host = function() return true end
  env.VotVMPNet_Connect = function() net.connect(c) return true end
  env.VotVMPNet_Close = function() end
  env.VotVMPNet_Kick = function() end
  env.VotVMPNet_Poll = function() local e = table.remove(c.inbox, 1); if e then return table.unpack(e, 1, 4) end return 0 end
  env.VotVMPNet_Send = function(peer, channel, _, data) net.send(c, peer, channel, data) return true end
  c.S = env.require("session")
  c.S.add_feature({ name = "news",
    messages = { [NEWS] = { world = true,
      host = function(_, p, d) c.got[#c.got + 1] = "keeper<" .. p.id .. ":" .. d:sub(2) end,
      client = function(d) c.got[#c.got + 1] = "news:" .. d:sub(2) end } },
    on_level_empty = function(map, before) c.events[#c.events + 1] = "empty " .. map .. " " .. before end })
  return c
end
local function party(n)
  local net = { now = 0, copies = {} }
  function net.connect(c) net.copies[1].inbox[#net.copies[1].inbox + 1] = { 1, c.n }; c.inbox[#c.inbox + 1] = { 1, -1 } end
  function net.send(c, peer, channel, data)
    if c.n == 1 then local to = net.copies[peer]; to.inbox[#to.inbox + 1] = { 3, -1, channel, data }
    else local h = net.copies[1]; h.inbox[#h.inbox + 1] = { 3, c.n, channel, data } end
  end
  function net.run(k) for _ = 1, k or 6 do net.now = net.now + 16; for i = 1, n do if net.copies[i] then net.copies[i].S.update() end end end end
  function net.go(i, map) net.copies[i].map = map; net.run() end
  function net.said() local t = {}; for i = 1, n do t[i] = net.copies[i] and table.concat(net.copies[i].got, " ") or ""; if net.copies[i] then net.copies[i].got = {} end end return t end
  for i = 1, n do
    net.copies[i] = game(net, i, "p" .. i)
    if i == 1 then net.copies[1].S.host(1) else net.copies[i].S.join("x", 1) end
    net.run()
    assert(net.copies[i].S.my_id == i)
  end
  return net
end
local function msg(t) return string.char(NEWS) .. t end
local function expect(net, want) local got = net.said(); for i = 1, #want do assert(got[i] == want[i], ("copy %d got '%s', expected '%s'"):format(i, got[i], want[i])) end end

test("the host keeps the level it hosts; the others' news reach it, its news reach them", function()
  local n = party(3)
  n.copies[2].S.to_keeper(msg("a")); n.run(); expect(n, { "keeper<2:a", "", "" })
  n.copies[1].S.to_level(msg("b"), 3); n.run(); expect(n, { "", "news:b", "" })
  n.copies[1].S.to_player(3, msg("c")); n.run(); expect(n, { "", "", "news:c" })
  n.copies[2].S.to_level(msg("no")); n.run(); expect(n, { "", "", "" })           -- not the keeper
end)
test("the host in a separate area: the others go on among themselves", function()
  local n = party(4); n.go(1, "area")
  for i = 1, 4 do local k = n.copies[i].S.keepers; assert(k.main.id == 2 and k.area.id == 1, "copy " .. i) end
  n.copies[3].S.to_keeper(msg("a")); n.run(); expect(n, { "", "keeper<3:a", "", "" })
  n.copies[2].S.to_level(msg("b"), 3); n.run(); expect(n, { "", "", "", "news:b" })
  n.copies[2].S.to_player(3, msg("c")); n.run(); expect(n, { "", "", "news:c", "" })
  n.copies[2].S.to_player(1, msg("no")); n.run(); expect(n, { "", "", "", "" })    -- not in that level
  n.copies[1].S.to_level(msg("alone")); n.run(); expect(n, { "", "", "", "" })
end)
test("the host comes back and follows whoever kept the level meanwhile", function()
  local n = party(3); n.go(1, "area"); n.go(1, "main")
  assert(n.copies[1].S.keepers.main.id == 2)
  n.copies[1].S.to_keeper(msg("a")); n.run(); expect(n, { "", "keeper<1:a", "" })
  n.copies[2].S.to_level(msg("b")); n.run(); expect(n, { "news:b", "", "news:b" })
  n.copies[2].S.to_level(msg("c"), 1); n.run(); expect(n, { "", "", "news:c" })
  n.copies[2].S.to_player(1, msg("d")); n.run(); expect(n, { "news:d", "", "" })
end)
test("what was said before a change of keeper is dropped after it", function()
  local n = party(3)
  n.copies[3].S.to_keeper(msg("old"))
  n.copies[1].map = "area"; n.copies[1].S.update()                    -- reads it first: still the keeper
  n.said()
  n.copies[3].S.to_keeper(msg("late")); n.copies[2].S.to_keeper(msg("late"))   -- those two have not heard yet
  n.run(); expect(n, { "", "", "" })
end)
test("the last one leaves: the host hears whose copy is the newest; the keeper's connection breaks", function()
  local n = party(3); n.go(1, "area"); n.go(3, "area"); n.go(2, "cellar")
  assert(n.copies[1].events[1] == "empty main 2" and #n.copies[1].events == 1, table.concat(n.copies[1].events, ","))
  n.go(2, "main")
  n.copies[1].inbox[#n.copies[1].inbox + 1] = { 2, 2 }; n.copies[2] = nil; n.run()
  assert(n.copies[1].events[3] == "empty main 2" , table.concat(n.copies[1].events, ","))
end)
test("a save the host loads from the main menu is the world for everybody", function()
  local n = party(3); n.go(1, "menu"); assert(n.copies[3].S.keepers.main.id == 2)
  n.go(1, "main"); for i = 1, 3 do assert(n.copies[i].S.keepers.main.id == 1) end
end)
print(("\n%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
