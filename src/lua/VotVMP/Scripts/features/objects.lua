-- Feature: world objects. Connects the sync logic (object_core.lua) to the running game through the native object
-- functions (VotVMPObj_*), and to the session. The object lists cover the host's current map; a player who is in
-- another map takes no part until they come back.
local U = require("util")
local P = require("proto")
local O = require("object_proto")
local G = require("game")
local Core = require("object_core")
local Box = require("contents")
local T = G.tables

return function(S)
  if not VotVMPObj_Track then return nil end
  local M = { core = nil }
  local ASK_AGAIN_MS = 4000

  -------------------------------------------------------------------------------------------------------------
  -- The game, as the sync logic sees it

  local known = {}            -- handle -> { class, key, container }
  local loaded = {}           -- class path -> true once loaded
  local fill = {}             -- handle -> contents to put in once the game has made room for them
  local late = {}             -- handles of new containers whose contents have to be watched once there are any

  local function key_in(data)
    local key = data:match('key_64_%x+="([^"]*)"') or data:match("key_64_%x+=([^,%)]+)") or ""
    return key == "None" and "" or key
  end

  -- Doors, lids and flaps that swing freely are parts of other things. They are called after what they hang on, which every
  -- copy has, so they are never made or removed, only moved: { fixed = true }.
  local function hinge(h, class)
    local ok = false
    for _, kind in ipairs(T.hinges) do ok = ok or class:match("[^%.]+$"):find(kind) ~= nil end
    if not ok then return nil end
    local parent, key, part = VotVMPObj_Parent(h)
    if not parent then return nil end
    if parent:find("_21474%d+$") then parent = key end           -- made while playing: such names differ from copy to copy
    if parent == "" or parent == "None" then return nil end
    known[h] = { class = class, key = "hinge/" .. parent:lower() .. "/" .. part:lower(), container = false, fixed = true }
    return known[h]
  end
  local function info(h)
    local k = known[h]
    if k and k.key ~= "" then return k end
    local class, ignore, child = VotVMPObj_Info(h)
    if not class then known[h] = nil; return nil end
    for _, never in ipairs(T.objects_never) do if class:match("[^%.]+$"):find(never) then return nil end end
    if child then return hinge(h, class) end
    if ignore then return nil end                   -- tools, scenery the game never saves
    local key = key_in(VotVMPObj_GetData(h) or "")
    k = { class = class, key = key, container = VotVMPObj_GetContents(h) ~= nil }
    known[h] = k
    return k
  end

  local function save_slot()
    local gm = G.gamemode()
    return U.valid(gm) and U.valid(gm.saveSlot) and gm.saveSlot or nil, gm
  end
  local ITEMS, KEY = T.stack_items_field, T.saved_object_key_field
  local EQUIP_DATA = T.equipment_data_field

  -- Where in the local player's belongings is the item with this key? -> "inventory"|"hold"|"equipment", index
  local function find_item(key)
    local ss = save_slot()
    if not ss or key == "" then return nil end
    key = key:lower()
    local entry = ss.GObjStack[T.container_stack_player_index + 1]
    local items = entry and entry[ITEMS]
    if items then
      for i = 1, #items do if items[i][KEY]:ToString():lower() == key then return "inventory", i end end
    end
    for _, where in ipairs({ "hold", "equipment" }) do
      local list = ss[where]
      for i = 1, #list do if list[i][EQUIP_DATA][KEY]:ToString():lower() == key then return where, i end end
    end
    return nil
  end

  local function destroy_actor(a)
    if not U.valid(a) then return end
    local h = VotVMPObj_FromAddress(a:GetAddress())
    if h ~= 0 then known[h] = nil; VotVMPObj_Destroy(h) else a:K2_DestroyActor() end
  end

  local W = {}
  function W.events()
    local s, list, pos = VotVMPObj_Events(), {}, 1
    while pos <= #s do
      local kind, h, reason
      kind, h, reason, pos = string.unpack("<BI4B", s, pos)
      if kind == 1 then list[#list + 1] = { kind = "new", h = h }
      elseif reason == 0 then list[#list + 1] = { kind = "gone", h = h }        -- 0 = destroyed; else the level is going
      end
      if kind == 2 then fill[h] = nil end
    end
    return list
  end
  function W.moved()
    local me = M.core and M.core.player or { 0, 0, 0 }
    local s, list, pos = VotVMPObj_Moved(0.02, me[1], me[2], me[3]), {}, 1
    while pos <= #s do
      local h, x, y, z, a, b, c, _
      h, x, y, z, a, b, c, _, pos = string.unpack("<I4ffffffB", s, pos)
      list[#list + 1] = { h = h, pose = { x, y, z, a, b, c } }
    end
    return list
  end
  function W.list()
    local s, list, pos = VotVMPObj_List(), {}, 1
    while pos <= #s do list[#list + 1], pos = string.unpack("<I4", s, pos) end
    return list
  end
  function W.describe(h) return info(h) end
  function W.set_key(h, key)
    if known[h] and known[h].fixed then known[h].key = key
    elseif VotVMPObj_SetKey(h, key) and known[h] then known[h].key = key end
  end
  function W.unsettled(h) return (VotVMPObj_GetContents(h)) == -1 end
  function W.pose(h)
    local x, y, z, a, b, c = VotVMPObj_Pose(h)
    if not x then known[h] = nil; return nil end
    return { x, y, z, a, b, c }
  end
  function W.sim(h) return (VotVMPObj_Phys(h)) == true end
  function W.set_pose(h, p) VotVMPObj_SetPose(h, p[1], p[2], p[3], p[4], p[5], p[6]) end
  function W.set_sim(h, on) VotVMPObj_SetSim(h, on) end
  function W.size(h)
    local x, y, z, a, b, c = VotVMPObj_Size(h)
    return x and { x, y, z, a, b, c } or nil
  end
  function W.follow(h, on, ours) VotVMPObj_Follow(h, on, ours or false) end
  function W.settles(h) return VotVMPObj_Settles(h) end
  function W.bears(h) return VotVMPObj_Bears(h) end
  function W.sleep(h) VotVMPObj_Sleep(h) end
  function W.wake(h) VotVMPObj_Wake(h) end
  function W.turns(class) return G.tables.turns_when_hit[class:match("[^./]+$")] end
  function W.calm(h, on) VotVMPObj_Hits(h, not on) end
  function W.set_vel(h, v, w) VotVMPObj_SetVel(h, v[1], v[2], v[3], w[1], w[2], w[3]) end
  function W.box(h)
    local k = known[h]
    if not k or not k.container or fill[h] then return nil end
    local _, text = VotVMPObj_GetContents(h)
    return text
  end
  -- The container this player has open is within reach, wherever it is (for a moment longer too: the last change is seen after
  -- the window closes). So is the storage of something that is itself close by (T.container_of).
  local open_h, open_till = nil, 0
  local function note_open(now)
    local gm = G.gamemode()
    local ui = U.valid(gm) and gm.propInventory
    if U.valid(ui) and ui:IsVisible() and U.valid(ui.as_prop) then
      open_h, open_till = VotVMPObj_FromAddress(ui.as_prop:GetAddress()), now + 3000
    end
  end
  function W.box_at(h)
    if h == open_h and U.now_ms() < open_till then return M.core.player end
    local holder = known[h] and T.container_of[known[h].class]
    local a = holder and G.gamemode()[holder]
    if not U.valid(a) then return nil end
    local l = a:K2_GetActorLocation()
    return { l.X, l.Y, l.Z }
  end
  function W.set_box(h, items)
    VotVMPObj_SetContents(h, Box.build(ITEMS, items))
    -- a player who has this container open sees the change at once
    U.try("refresh container window", function()
      local ui = G.gamemode().propInventory
      if U.valid(ui) and ui:IsVisible() and U.valid(ui.as_prop) and VotVMPObj_FromAddress(ui.as_prop:GetAddress()) == h then ui:gen() end
    end)
  end
  -- A carried or worn container: the entry of the contents list its saved record names.
  local function carried_index(key)
    local where, i = find_item(key)
    if not where then return nil end
    local ss = save_slot()
    local rec = where == "inventory" and ss.GObjStack[T.container_stack_player_index + 1][ITEMS][i] or ss[where][i][EQUIP_DATA]
    local ints = rec[T.saved_object_ints_field]
    if #ints == 0 or #ints[1][T.ints_field] == 0 then return nil end
    local index = ints[1][T.ints_field][1]
    return index > T.container_stack_player_index and index or nil
  end
  function W.carried_box(key)
    local index = carried_index(key)
    local text = index and VotVMPObj_GetStack(index)
    return text and Box.parse(text)
  end
  function W.set_carried_box(key, items)
    local index = carried_index(key)
    if index then VotVMPObj_SetStack(index, Box.build(ITEMS, items)) end
  end
  function W.unpack_item(text)
    local class = text:match("class_3_%x+=%w+'\"([^\"]+)\"'")
    local p = W.player()
    if not class or not p then return nil end
    return W.spawn(class, text, nil, { p[1], p[2], p[3] + 20, 0, 0, 0 })
  end
  function W.data(h)
    if known[h] and known[h].fixed then return known[h].key end
    local _, contents = VotVMPObj_GetContents(h)
    return VotVMPObj_GetData(h) or "", contents
  end
  function W.spawn(class, data, contents, p)
    if data:sub(1, 6) == "hinge/" then return nil end                    -- comes with what it hangs on
    if not class:match("^/Game/[%w_/%-%.]+$") then return nil end       -- only the game's own objects
    if not loaded[class] then
      local c = StaticFindObject(class)
      if not U.valid(c) then pcall(LoadAsset, class); c = StaticFindObject(class) end
      if not U.valid(c) then return nil end
      loaded[class] = true
    end
    if contents and contents ~= "" then
      -- A container names its entry in this copy's contents list. The sender's number means nothing here:
      -- without one the game makes a new entry, which then gets the sent contents.
      data = data:gsub("(ints_30_%x+=%(%(ints_5_%x+=%()%-?%d+", "%1-1", 1)
    end
    local h = VotVMPObj_Spawn(class, data, p[1], p[2], p[3], p[4], p[5], p[6])
    if h == 0 then return nil end
    local want, d = key_in(data), info(h)
    if d and want ~= "" and d.key ~= want then W.set_key(h, want) end      -- some kinds make up a new key when created
    if contents and contents ~= "" then fill[h] = contents end
    if d and VotVMPObj_GetContents(h) ~= nil then late[h] = true end
    return h
  end
  function W.destroy(h) if known[h] and known[h].fixed then return end known[h], fill[h] = nil, nil; VotVMPObj_Destroy(h) end
  function W.player() return G.my_place() end
  function W.looked_at()
    local p = G.local_player()
    local a = p and p.lookAtActor
    local h = U.valid(a) and VotVMPObj_FromAddress(a:GetAddress()) or 0
    if h == 0 then return nil end
    return h, p.isLookingAt
  end
  -- The game compares what is in view with what it noted last, this number among it (always 0 or 1), and asks anew when they differ.
  function W.look_again() local p = G.local_player(); if p then p.lookAtState = 2 end end
  function W.held()
    local p, t = G.local_player(), {}
    -- what is dragged along, and the vehicle under the player
    for _, a in ipairs(p and { p.grabbing_actor, p[T.riding_field] } or {}) do
      local h = U.valid(a) and VotVMPObj_FromAddress(a:GetAddress()) or 0
      if h ~= 0 then t[h] = true end
    end
    return t
  end
  function W.may_take(h)
    local p = G.local_player()
    local v = p and p[T.riding_field]
    if not U.valid(v) or VotVMPObj_FromAddress(v:GetAddress()) ~= h then return false end
    local o = M.core and M.core.by_h[h]
    for id, s in pairs(o and S.ride and S.ride.seats or {}) do if id ~= S.my_id and s.kind == 1 and s.object == o.id then return false end end
    return true
  end
  function W.drop_held()
    local p = G.local_player()
    local riding = p and p[T.riding_field]
    if U.valid(riding) then return U.try("get off", function() riding:dismount(); S.say("Already in use by another player.") end) end
    -- letting go of the use key with nothing in hand would use whatever the player happens to look at
    if p and U.valid(p.grabbing_actor) then U.try("drop held", function() p[T.use_release_event](p, { KeyName = FName("E") }) end) end
  end
  function W.owns(key) return find_item(key) ~= nil end
  function W.untake(key)
    local where, i = find_item(key)
    local ss, gm = save_slot()
    if where == "inventory" then
      local out = {}
      gm.playerContainer.propInventory:takeObj(i - 1, true, out, out, out)
      destroy_actor(out.object or out.Object)
      U.try("refresh inventory", function() gm.playerInterface:updateSlotInv() end)
    elseif where == "hold" then
      local p = G.local_player()
      p:simulateDrop(false, false, true)
      destroy_actor(p.droppedItem)
    else return false end
    S.say("Already taken by another player.")
    return find_item(key) == nil
  end
  -- Errors inside one world call must not stop the whole step.
  local world = {}
  for name, fn in pairs(W) do world[name] = fn end

  -------------------------------------------------------------------------------------------------------------
  -- Session

  local map_of_core, asked_at, kept           -- kept: the keeper of this level's world when the core was started

  local function stop()
    if M.core then U.try("objects stop", M.core.stop, M.core) end
    M.core, map_of_core, kept = nil, nil, nil
    known, fill, late = {}, {}, {}
    VotVMPObj_Track(false)
  end

  local function send(to, data, reliable)
    local channel = reliable and P.CH_CONTROL or P.CH_STATE
    if M.host then S.to_player(to, data, channel, reliable) else S.to_keeper(data, channel, reliable) end
  end

  local function start(now, map)
    known, fill, late = {}, {}, {}
    kept = S.keeper(map); M.host = kept.id == S.my_id
    local n = VotVMPObj_Track(true)
    M.core = Core.new({ host = M.host, me = S.my_id, world = world, send = send, log = U.log,
      half_rtt = function(id)
        local p = S.players[id]
        local _, rtt = VotVMPNet_PeerInfo(p and p.peer or -1)
        return (rtt or 0) / 2
      end })
    map_of_core, asked_at = map, now
    if M.host then
      n = M.core:begin_host(W.list())
      U.log("objects: sharing %d", n)
    else
      M.core:begin_join(W.list())
    end
  end


  local messages = {}
  for k, kind in pairs(O) do
    if type(kind) == "number" and kind >= 24 and k ~= "STATES_MAX" then
      messages[kind] = {
        world = true,
        host = function(_, player, data)
          if M.core then M.core:receive(player.id, data, U.now_ms()) end
        end,
        client = function(data) if M.core then M.core:receive(nil, data, U.now_ms()) end end,
      }
    end
  end


  S.add_feature({
    name = "objects",
    messages = messages,
    on_keeper = function(map) if map == map_of_core then stop() end end,
    on_player_removed = function(p) if M.core then M.core:player_gone(p.id) end end,
    on_player_map = function(p) if M.core and p.map ~= map_of_core then M.core:player_gone(p.id) end end,
    on_leaving = stop,
    on_reset = function() stop(); if VotVMPObj_Running then VotVMPObj_Running(0) end end,
    on_update = function(now, map)
      if M.core and S.keeper(map) ~= kept then stop() end
      if not G.local_player() or map == T.menu_map then return end
      if not M.core then
        if map ~= "" and S.keeper(map) then start(now, map) end
        return
      end
      U.try("open container", note_open, now)
      for h, contents in pairs(fill) do
        local index = VotVMPObj_GetContents(h)
        if not index then fill[h] = nil
        elseif index >= 0 then
          fill[h] = nil
          W.set_box(h, Box.parse(contents) or {})
        end
      end
      for h in pairs(late) do
        local index = VotVMPObj_GetContents(h)
        if not index then late[h] = nil
        elseif index >= 0 and not fill[h] then
          late[h] = nil
          if known[h] then known[h].container = true end
          M.core:watch(h)
        end
      end
      if not M.core.ready and now - asked_at > ASK_AGAIN_MS then asked_at = now; send(nil, O.ready(), true) end
      M.core.lifts = S.lifts
      M.core:update(now)
    end,
  })
  return M
end
