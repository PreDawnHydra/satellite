-- Feature: things built into the level that can be used but that the game never saves: lockers, consoles, lifts, holes
-- to be raked shut. Uses the same logic as doors and switches (fixture_core.lua). What there is, which of its values
-- count and how a new value is shown is listed in the sync table (T.fittings).
local U = require("util")
local F = require("fixture_core")
local G = require("game")
local T = G.tables
local FIRST = 86                         -- six message numbers

return function(S)
  if not VotVMPValue_Get then return nil end
  local M = { core = nil }
  local things, by_address = {}, {}      -- { a = actor, name =, kind = entry of T.fittings }

  local function alive(e) return e and U.valid(e.a) and not e.a.bActorIsBeingDestroyed end       -- a destroyed one stays around for a while
  local function value(e, field)
    local kind, text = VotVMPValue_Get(e.a:GetAddress(), field)
    return kind == "one" and text or nil
  end
  local function set(e, field, text) VotVMPValue_Set(e.a:GetAddress(), field, text, #text) end
  local function call(e, what)           -- "function", "part:function" or either with "|name=value"
    local fn, params = what:match("^([^|]*)|?(.*)$")
    local part, inner = fn:match("^(.-):(.*)$")
    local target = e.a
    if part then target, fn = e.a[part], inner end
    if U.valid(target) then VotVMPValue_Call(target:GetAddress(), fn, params ~= "" and params .. "\31" or "") end
  end

  local W = {}
  function W.count() return #things end
  function W.info(i)
    if not alive(things[i]) then return nil end        -- left over from the world before this one
    local l = things[i].a:K2_GetActorLocation()
    return things[i].name, { l.X, l.Y, l.Z }
  end
  function W.read(i)
    local e = things[i]
    if not alive(e) then return e.kind.vanishes and "gone" or nil end
    if e.kind.vanishes then return "there" end
    local t = {}
    for n, f in ipairs(e.kind.fields) do t[n] = f .. "=" .. (value(e, f) or "") end
    return table.concat(t, ",")
  end
  function W.apply(i, state)
    local e = things[i]
    if not alive(e) then return end
    local k = e.kind
    if k.vanishes then if state == "gone" then e.a:K2_DestroyActor() end return end
    for _, f in ipairs(k.fields) do
      local want = ("," .. state .. ","):match("," .. f .. "=([^,]*),")
      if want and want ~= value(e, f) then
        if k.start and not e.a[k.start.unless] then call(e, k.start.call)            -- sets out by itself
        else
          set(e, f, want)
          local show = k.show and k.show[f]
          if show then for _, c in ipairs(want == "True" and show.on or show.off or {}) do call(e, c) end end
        end
      end
    end
  end
  function W.player() return G.my_place() end
  function W.looked_at()
    local p = G.local_player()
    local a = p and p.lookAtActor
    return U.valid(a) and by_address[a:GetAddress()] or nil
  end

  local map_of_core, asked_at, looking
  local kept, keeping
  local function stop() kept, M.core, map_of_core, looking, things, by_address = nil, nil, nil, nil, {}, {} end
  local function send(to, data)
    if keeping then S.to_player(to, data) else S.to_keeper(data) end
  end
  -- one kind per frame: looking for things is slow
  local function collect()
    looking = (looking or 0) + 1
    local kind = T.fittings[looking]
    if not kind then return true end
    for _, a in ipairs(FindAllOf(kind.class) or {}) do
      if U.valid(a) then
        local name = a:GetFName():ToString()
        if not name:find("_21474%d+$") then            -- only what the level brings has the same name everywhere
          things[#things + 1] = { a = a, name = name, kind = kind }
          by_address[a:GetAddress()] = name
        end
      end
    end
  end

  local messages = {}
  for kind = FIRST, FIRST + 5 do
    messages[kind] = {
      world = true,
      host = function(_, player, data) if M.core then M.core:receive(player.id, data, U.now_ms()) end end,
      client = function(data) if M.core then M.core:receive(nil, data, U.now_ms()) end end,
    }
  end
  S.add_feature({
    name = "fittings",
    messages = messages,
    on_keeper = function(map) if map == map_of_core then stop() end end,
    on_player_removed = function(p) if M.core then M.core:player_gone(p.id) end end,
    on_player_map = function(p) if M.core and p.map ~= map_of_core then M.core:player_gone(p.id) end end,
    on_leaving = stop,
    on_reset = stop,
    on_update = function(now, map)
      if map_of_core and (S.keeper(map) ~= kept or not G.gamemode()) then stop() end
      if not G.local_player() or map == T.menu_map or map == "" or not S.keeper(map) then return end
      map_of_core, kept = map, S.keeper(map)
      keeping = kept.id == S.my_id
      if not M.core then
        if not collect() then return end
        asked_at = now
        M.core = F.new({ host = keeping, me = S.my_id, world = W, send = send, log = U.log, base = FIRST, what = "fittings" })
        if keeping then U.log("fittings: sharing %d", #M.core.list) end
        return
      end
      if not keeping and not M.core.shared and now - asked_at > 4000 then asked_at = now; send(nil, string.pack("<B", FIRST)) end
      M.core:update(now)
    end,
  })
  return M
end
