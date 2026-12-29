-- Feature: things that turn and sway by themselves (turbines). Every copy runs its own, smoothly, from the same wind;
-- every few seconds the keeper of the level (session.lua) says where they stand and the others are set to that. Far cheaper than sending every turn.
local U = require("util")
local G = require("game")
local T = G.tables

return function(S)
  if not VotVMPValue_Get then return nil end
  local NUDGE, EVERY_MS = 76, 3000
  local next_at, turn, list, map_of_list = 0, 0, nil, nil
  local function things(map)
    if list and map_of_list == map then return list end
    list, map_of_list = {}, map
    local by_name = {}
    for _, kind in ipairs(T.nudged) do
      for _, a in ipairs(FindAllOf(kind.class) or {}) do
        if U.valid(a) then local n = a:GetFName():ToString(); by_name[n] = { name = n, actor = a, fields = kind.fields } end
      end
    end
    for _, t in pairs(by_name) do list[#list + 1] = t; list[t.name] = t end
    return list
  end
  local function forget() list, map_of_list = nil, nil end

  S.add_feature({
    name = "nudge",
    messages = { [NUDGE] = { world = true, client = function(data)
      local map = G.map_name()
      if not S.keeper(map) or not G.local_player() then return end
      local ok, _, name, pos = pcall(string.unpack, "<Bs1", data)
      local t = ok and things(map)[name]
      if not t or not U.valid(t.actor) then return end
      local at = t.actor:GetAddress()
      for _, f in ipairs(t.fields) do
        local good, v, after = pcall(string.unpack, "<s1", data, pos)
        if not good or not v:match("^%-?%d+%.?%d*$") then return end
        VotVMPValue_Set(at, f, v, #v); pos = after
      end
    end } },
    on_reset = forget, on_leaving = forget,
    on_update = function(now, map)
      if now < next_at or not S.keeps(map) or S.player_count() < 2 then return end
      if map == "" or map == T.menu_map or not G.local_player() then return end
      local l = things(map)
      if #l == 0 then next_at = now + EVERY_MS; return end
      next_at, turn = now + EVERY_MS // #l, turn % #l + 1            -- one at a time
      local t = l[turn]
      if not U.valid(t.actor) then return forget() end
      local parts = { string.pack("<Bs1", NUDGE, t.name) }
      for _, f in ipairs(t.fields) do local _, v = VotVMPValue_Get(t.actor:GetAddress(), f); parts[#parts + 1] = string.pack("<s1", v or "") end
      S.to_level(table.concat(parts), nil, 1, false)
    end,
  })
end
