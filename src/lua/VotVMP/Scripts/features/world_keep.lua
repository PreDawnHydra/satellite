-- Feature: a level goes on being the same for everybody after the last player has left it.
-- While somebody is in a level, its keeper's copy counts and everybody else there follows it (session.lua). When the last
-- one leaves, only that copy's save knows how the level looks now. So that save goes to the host, who passes it on, and
-- everybody puts that level into the save of their own running game, wherever they are; whoever goes there next finds it
-- as it was left. A keeper also sends its save now and then while the host is elsewhere, and when leaving the game, so
-- that a lost connection or the end of the session does not cost what happened there.
local U = require("util")
local P = require("proto")
local G = require("game")
local Gv = require("gvas")
local T = G.tables

return function(S)
  local M = {}
  local B = S.player_save.bundles
  local BEGIN, CHUNK, STORED = 99, 100, 101      -- BEGIN: last u8 (1 = nobody is there any more), level, packed size u32, size u32
  local PIECE, MAX = 16384, 256 * 1024 * 1024
  local EVERY_MS, LATE_MS = 300000, 90000
  local AREAS = { subLevelData_objects = true, subLevelData_triggers = true, subLevelData_primitive = true }
  -- What must not come from somebody else's save: the player, what the share feature keeps in step, and the save's own data.
  local keep = { "GameMode", "gameInst", "Level", "subArea", "mainMap", "Version", "creationDate", "lastSavedDate", "Preview", "localGameRules",
    "allEvents", "I", "isReset", "NewVar_0", "def", "defCar", "emailsDef", "hold_def", "equipment_def", "beginEquipment_def" }
  for _, n in ipairs(T.player_save_properties) do keep[#keep + 1] = n end
  for _, p in ipairs(T.pictures) do keep[#keep + 1] = p.name end
  for _, f in ipairs(T.shared_values) do if not f.where and f.kind ~= "host" then keep[#keep + 1] = f.name end end
  keep = table.concat(keep, ",")

  local coming = {}                              -- host: peer -> { level, last, size, whole, parts, got }; joined: under 0
  local latest = {}                              -- host: level -> { data, from }, the newest save of a keeper elsewhere
  local todo = {}                                -- { level, data }: to be put into this copy's own save
  local arrived_at, here, my_level, sent_at = 0, nil, nil, 0
  local left = {}                                -- levels this player was the last one in; everybody gets them as soon as the next level is there

  local function own_file() local _, path = G.current_slot(); local d = path and U.read_file(path); return d and #d > 0 and d or nil end

  local function send(level, data, last, to)
    local packed = VotVMPData_Pack(data, #data)
    local function out(d) if to then S.send_to(to, d, P.CH_FILE) else S.send_host(d, P.CH_FILE) end end
    out(string.pack("<BBs2I4I4", BEGIN, last and 1 or 0, level, #packed, #data))
    for pos = 1, #packed, PIECE do out(string.char(CHUNK) .. packed:sub(pos, pos + PIECE - 1)) end
    U.log("the world of %s: sent as it is here (%d bytes, %d on the way)", level, #data, #packed)
  end

  -------------------------------------------------------------------------------------------------------------
  -- Putting somebody else's level into this copy's own running game

  local function numbers_in_use()
    local t = {}
    local core = S.objects and S.objects.core
    for h in pairs(core and core.by_h or {}) do
      local index = VotVMPObj_GetContents(h)
      if index and index >= 0 then t[#t + 1] = index end
    end
    return t
  end

  -- All in one go, about a second, so that the game changes nothing in between. (Not in a coroutine: UE4SS functions do not
  -- work in one.)
  local function put_in(level, data)
    local t0 = U.now_ms()
    local gm = G.gamemode()
    local main = gm.saveSlot.mainMap:ToString()
    local only = level:lower() ~= main:lower() and AREAS or nil
    local study, why = B.study(data)
    if not study then return false, why end
    local again = G.map_name() == level                       -- here already, with the level as it was before
    if again and not (S.keeps(level) and U.now_ms() - arrived_at < LATE_MS) then return false, "somebody is there already" end
    local mine = G.live_save()
    if not mine then return false, "could not read this copy's own save" end
    local merged
    merged, why = B.merge(study, mine, again and {} or numbers_in_use(), only)
    if not merged then return false, why end
    local names = {}
    for n in pairs(AREAS) do names[#names + 1] = n end
    names[#names + 1] = T.container_stack_property
    if not G.take_save(merged, only and table.concat(names, ",") or keep, only == nil) then return false, "the game did not take it" end
    if not only then
      for _, f in ipairs(T.shared_values) do
        if f.where == "mode" then                             -- the game works on its own copy of these and saves that
          local _, text = VotVMPValue_Get(gm.saveSlot:GetAddress(), f.name)
          if text then VotVMPValue_Set(gm:GetAddress(), f.name, text, #text) end
        end
      end
    end
    U.log("the world of %s: as it was left%s (%d ms)", level, again and ", loading it again" or "", U.now_ms() - t0)
    if again then arrived_at = 0; G.enter_level(level)
    elseif S.mode == "host" then G.export_begin() end          -- on disk too
    return true
  end

  local function run_all()
    while todo[1] do
      local t = table.remove(todo, 1)
      local ok, done, why = pcall(put_in, t.level, t.data)
      if not ok then done, why = false, done end
      if not done then U.log("the world of %s was not taken over: %s", t.level, tostring(why)) end
    end
  end

  -------------------------------------------------------------------------------------------------------------
  -- Host

  local function settle(level)
    local l = latest[level]
    latest[level] = nil
    if not l then return end
    if l.from ~= 1 then todo[#todo + 1] = { level = level, data = l.data } end
    for id, p in pairs(S.players) do if p.peer and id ~= l.from then send(level, l.data, true, p.peer) end end
  end
  -- The session ends: what is known of levels the host is not in, now. Called after everybody has sent their last save.
  function M.finish()
    for level, l in pairs(latest) do if level ~= G.map_name() then todo[#todo + 1] = { level = level, data = l.data } end end
    latest = {}
    if G.local_player() then run_all() end
  end
  -- Host: does this player still have to send the level it keeps?
  function M.owes(id)
    for level, k in pairs(S.keepers) do if k.id == id and S.players[1].map ~= level then return true end end
    return false
  end

  -------------------------------------------------------------------------------------------------------------
  -- Joined player

  -- Called by the player save feature whenever the game has written its file, and before leaving (final). true: sent.
  function M.saved(final)
    local map = G.map_name()
    if S.mode ~= "client" or not S.keeps(map) or S.players[1].map == map then return false end
    local now = U.now_ms()
    if not final and now - sent_at < EVERY_MS then return false end
    local data = own_file()
    if not data then return false end
    sent_at = now
    send(map, data, false)
    return true
  end

  local function received(from, c)
    local packed = table.concat(c.parts)
    local data = VotVMPData_Unpack(packed, #packed, c.whole)
    if not data then return U.log("the world of %s arrived damaged", c.level) end
    if S.mode ~= "host" then todo[#todo + 1] = { level = c.level, data = data } return end
    latest[c.level] = { data = data, from = from }
    if c.last then settle(c.level) end
  end
  local function begin(key, data)
    local _, last, level, size, whole = string.unpack("<BBs2I4I4", data)
    if size == 0 or size > MAX or whole > MAX then return end
    coming[key] = { last = last == 1, level = level, size = size, whole = whole, parts = {}, got = 0 }
  end
  -- true when it is complete
  local function piece(key, from, data)
    local c = coming[key]
    if not c then return false end
    c.parts[#c.parts + 1] = data:sub(2)
    c.got = c.got + #data - 1
    if c.got < c.size then return false end
    coming[key] = nil
    if c.got == c.size then received(from, c) end
    return true
  end

  -- Asking the game whether a class is a container is slow the first time (all together almost two seconds). So it is asked
  -- about one now and then, long before the answers are needed.
  local classes, next_class
  local function learn(now)
    if not classes then
      local core = S.objects and S.objects.core
      if not core or not core.ready and not S.objects.host then return end
      local seen = {}
      classes, next_class = {}, now + 3000
      local function add(c) if not seen[c] then seen[c] = true; classes[#classes + 1] = c end end
      for _, o in pairs(core.by_id) do add(o.class) end
      local parts = Gv.split(own_file() or "")
      local stack = parts and Gv.find(parts, T.container_stack_property)
      for c in (stack and stack.bytes or ""):gmatch("/Game/[%w_/%-]+%.[%w_%-]+_C") do add(c) end
    elseif classes[1] and now >= next_class then
      next_class = now + 100
      G.is_container_class(table.remove(classes))
    end
  end

  local function forget() classes = nil; coming, latest, todo, left, here, my_level, sent_at, arrived_at = {}, {}, {}, {}, nil, nil, 0, 0 end
  S.add_feature({
    name = "world keep",
    messages = {
      [BEGIN] = { host = function(peer, _, data) begin(peer, data) end, client = function(data) begin(0, data) end },
      [CHUNK] = {
        host = function(peer, player, data)
          if piece(peer, player.id, data) then S.send_to(peer, string.char(STORED)); S.player_save.world_arrived(peer) end
        end,
        client = function(data) piece(0, nil, data) end,
      },
      [STORED] = { client = function() S.player_save.world_stored() end },
    },
    on_joined = forget, on_reset = forget,
    on_peer_gone = function(peer) coming[peer] = nil end,
    on_keeper = function(level, k)
      if k then
        if k.id == S.my_id then my_level = level; sent_at = U.now_ms() end
        if latest[level] and latest[level].from ~= k.id then latest[level] = nil end
      elseif my_level == level then
        -- this player was the last one there; the game saved on the way out
        my_level = nil
        left[#left + 1] = level
      end
    end,
    on_level_empty = function(level, before)
      if before ~= 1 and not S.players[before] then settle(level) end       -- left the game: the last save it sent
    end,
    on_update = function(now, map)
      if map ~= here then
        here, arrived_at = map, now
      end
      if left[1] and (map == T.menu_map or G.local_player() and G.gamemode()) then
        local level = table.remove(left, 1)
        -- the game puts a level into its save when one goes through the door, but may never write that one to disk
        local data
        if map == T.menu_map then data = own_file() else data = G.live_save() end
        if data and S.mode == "client" then send(level, data, true)
        elseif data then latest[level] = { data = data, from = 1 }; settle(level) end
      end
      learn(now)
      if map == T.menu_map then todo = {} end            -- another save may be loaded next
      if todo[1] and G.local_player() and G.gamemode() and U.valid(G.gamemode().saveSlot) then run_all() end
    end,
  })
  return M
end
