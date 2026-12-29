-- Feature: doors, switches, lamps, locks. Connects fixture_core.lua to the game (VotVMPFix_*) and the session.
-- A fixture's state is the game's own record of it, minus what identifies it (kind, place, key) and minus the keys
-- of other things it is wired to, which never change in play and can be written differently on every copy.
local U = require("util")
local P = require("proto")
local F = require("fixture_core")
local G = require("game")
local T = G.tables

return function(S)
  if not VotVMPFix_Track then return nil end
  local M = { core = nil }

  local IDENTITY = { "class_34_%x+=%w+'\"[^\"]*\"'", "transform_33_%x+=%b()", 'key_44_%x+="[^"]*"', "key_44_%x+=[^,%)]+", "object_keys_45_%x+=%b()", "names_57_%x+=%b()" }
  local function split(text)                       -- identity part, state part
    local id = {}
    local class = text:match("class_34_%x+=%w+'\"[^\"]*%.([%w_]+)\"'")
    for _, pat in ipairs(T.fixture_own_fields[class] or IDENTITY) do
      local part = text:match(pat)
      if part then
        id[#id + 1] = part
        local a, b = text:find(part, 1, true)
        if text:sub(b + 1, b + 1) == "," then b = b + 1 end
        text = text:sub(1, a - 1) .. text:sub(b + 1)
      end
    end
    return table.concat(id, ","), text:match("^%((.*)%)$") or ""
  end
  for _, list in pairs(T.fixture_own_fields) do for _, pat in ipairs(IDENTITY) do list[#list + 1] = pat end end
  local function key_of(text) return text:match('key_44_%x+="([^"]*)"') end
  local OPENED = "(bools_11_%x+=%()(%a+)"          -- a door's first flag

  local W = {}
  function W.count() return VotVMPFix_Track(true) end
  function W.info(i)
    local class, name, x, y, z = VotVMPFix_Info(i)
    if not class or T.fixtures_not_shared[class] then return nil end
    -- What the level contains has the same name everywhere. Things made while playing do not; those have a key.
    if name:find("_21474%d+$") then
      local key = key_of(VotVMPFix_Get(i) or "")
      if not key or key == "" or key == "None" then return nil end
      name = class .. ":" .. key:lower()
    end
    return name, { x, y, z }
  end
  function W.read(i)
    local text = VotVMPFix_Get(i)
    if not text then return nil end
    local _, state = split(text)
    return state
  end
  function W.apply(i, state)
    local id, now_state = split(VotVMPFix_Get(i) or "()")
    local function load_state(s) VotVMPFix_Load(i, "(" .. id .. (id ~= "" and s ~= "" and "," or "") .. s .. ")") end
    local opened = VotVMPFix_Flag(i, "isOpened")
    if opened ~= nil and state:find(OPENED) then
      -- A door has to swing or slide, so opening and closing go through the door's own functions and only the
      -- rest of its state is set directly.
      local _, want = state:match(OPENED)
      local others = state:gsub(OPENED, "%1" .. (opened and "True" or "False"), 1)
      if others ~= now_state then load_state(others) end
      if (want == "True") ~= opened then VotVMPFix_Call(i, want == "True" and "doorOpen" or "doorClose", true) end
      return
    end
    load_state(state)
    -- the kinds that keep a loaded state aside until told to use it, or that have something to show
    if not VotVMPFix_Call(i, "loadAft", true) then VotVMPFix_Call(i, "upd", true) end
  end
  function W.player() return G.my_place() end
  function W.looked_at()
    local p = G.local_player()
    local a = p and p.lookAtActor
    if not U.valid(a) then return nil end
    local name = a:GetFName():ToString()
    if not name:find("_21474%d+$") then return name end
    local ok, key = pcall(function() return a.Key:ToString():lower() end)            -- not everything has one
    return ok and a:GetClass():GetFName():ToString() .. ":" .. key or nil
  end

  local map_of_core, started_at, kept, keeping
  local function stop()
    if M.core then VotVMPFix_Track(false) end
    M.core, map_of_core, kept = nil, nil, nil
  end
  local function send(to, data)
    if keeping then S.to_player(to, data) else S.to_keeper(data) end
  end

  local messages = {}
  for _, kind in ipairs({ F.HELLO, F.SUMS, F.GET, F.SET, F.REPORT, F.ACK }) do
    messages[kind] = {
      world = true,
      host = function(_, player, data)
        if M.core then M.core:receive(player.id, data, U.now_ms()) end
      end,
      client = function(data) if M.core then M.core:receive(nil, data, U.now_ms()) end end,
    }
  end

  S.add_feature({
    name = "fixtures",
    messages = messages,
    on_keeper = function(map) if map == map_of_core then stop() end end,
    on_player_removed = function(p) if M.core then M.core:player_gone(p.id) end end,
    on_player_map = function(p) if M.core and p.map ~= map_of_core then M.core:player_gone(p.id) end end,
    on_leaving = stop,
    on_reset = stop,
    on_update = function(now, map)
      if M.core and S.keeper(map) ~= kept then stop() end
      if not G.local_player() or map == T.menu_map or map == "" then return end
      if not M.core then
        kept = S.keeper(map)
        if not kept then return end
        keeping = kept.id == S.my_id
        map_of_core, started_at = map, now
        M.core = F.new({ host = keeping, me = S.my_id, world = W, send = send, log = U.log })
        if keeping then U.log("fixtures: sharing %d", #M.core.list) end
        return
      end
      if not keeping and not M.core.shared and now - started_at > 4000 then started_at = now; send(nil, string.pack("<B", F.HELLO)) end
      M.core:update(now)
    end,
  })
  return M
end
