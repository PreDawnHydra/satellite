-- Access to the running game: local player, world, engine helper objects. All lookups are by name and cached
-- only while the objects stay valid, so level changes are handled naturally.
local U = require("util")
local T = require("sync_tables.a09n")
local G = { tables = T }

local statics = {}
local function cdo(path)
  local o = statics[path]
  if not U.valid(o) then o = StaticFindObject(path); statics[path] = o end
  return o
end

function G.gameplay_statics() return cdo("/Script/Engine.Default__GameplayStatics") end
function G.widget_lib() return cdo("/Script/UMG.Default__WidgetBlueprintLibrary") end
function G.lib() return cdo(T.lib_cdo) end

local player, controller
function G.local_player()
  if not U.valid(player) then player = FindFirstOf(T.player_class) end
  if U.valid(player) then return player end
  return nil
end

function G.controller()
  if not U.valid(controller) then controller = FindFirstOf("PlayerController") end
  if U.valid(controller) then return controller end
  return nil
end

-- The game mode and game instance hold nearly everything. Looking them up scans every object in the game (16 ms in a
-- small map), so they are only searched for when the last one found is gone.
local gamemode, instance
function G.gamemode()
  if not U.valid(gamemode) then gamemode = FindFirstOf(T.gamemode_class) end
  if U.valid(gamemode) then return gamemode end
  return nil
end
function G.game_instance()
  if not U.valid(instance) then instance = FindFirstOf(T.game_instance_class) end
  if U.valid(instance) then return instance end
  return nil
end

-- Short map name such as "flatgrass" ("" while no world is available).
function G.map_name()
  local pc = G.controller(); if not pc then return "" end
  local w = pc:GetWorld(); if not U.valid(w) then return "" end
  return w:GetFName():ToString()
end

function G.game_version()
  local v = U.try("game_version", function()
    local le = cdo("/Script/LowEntryExtendedStandardLibrary.Default__LowEntryExtendedStandardLibrary")
    return le:GetProjectVersion():ToString()
  end)
  return v or "unknown"
end

G.body_yaw = nil     -- how the local player's body is turned (own_body.lua); nil = like the look
G.LYING = 1          -- bits in a movement state's flags: fallen over, in the air, and in between how far crouched (0 to 63)
G.AIR = 128
G.CLIMB, G.SWIM = 256, 512          -- on a ladder; off the ground under water
function G.stoop(flags) return ((flags >> 1) & 63) / 63 end
-- Where a player looks, yaw and pitch. On a seat and on a vehicle the game leaves the controls alone and turns the camera itself.
function G.look(p, pc)
  local on = p[T.riding_field]
  local from = U.valid(on) and on or U.valid(p.sittingOn) and p or nil
  local c = from and from.Camera
  if U.valid(c) then local r = c:K2_GetComponentRotation(); return r.Yaw, r.Pitch end
  local r = pc:GetControlRotation()
  return r.Yaw, r.Pitch
end
-- Current movement state of the local player, or nil when there is no player pawn (menus, loading).
function G.local_state()
  local p = G.local_player(); if not p then return nil end
  local down = p.isRagdoll and U.valid(p.ragdollActor)      -- fallen over: the body is an object of its own
  local l = (down and p.ragdollActor or p):K2_GetActorLocation()
  local r = p:K2_GetActorRotation()
  local v = down and { X = 0, Y = 0, Z = 0 } or p:GetVelocity()
  local pitch, look_yaw = 0.0, r.Yaw
  local pc = G.controller()
  if pc then look_yaw, pitch = G.look(p, pc) end
  local flags = 0
  if down then flags = G.LYING
  else
    local h = p.CapsuleComponent:GetScaledCapsuleHalfHeight()
    local stoop = math.max(0, math.min(1, (T.capsule_half_height - h) / (T.capsule_half_height - T.crouched_half_height)))
    flags = math.floor(stoop * 63 + 0.5) << 1
    if U.valid(p.ladder) then flags = flags | G.CLIMB
    elseif p.CharacterMovement.MovementMode == 3 then            -- 3 = falling, also upwards
      flags = flags | (p.onWater and l.Z + T.swim_depth < p.WaterDepth and G.SWIM or G.AIR)          -- WaterDepth: height of the surface
    end
  end
  -- seated, the body stays as the seat has it (features/ride.lua tells that) and only the eyes turn
  local yaw = r.Yaw
  if pc and (U.valid(p.sittingOn) or U.valid(p[T.riding_field])) then yaw = look_yaw end
  return { t = U.now_ms(), x = l.X, y = l.Y, z = l.Z, yaw = yaw, pitch = pitch, vx = v.X, vy = v.Y, vz = v.Z, flags = flags, body = G.body_yaw or yaw }
end

function G.camera_location()
  local pc = G.controller(); if not pc then return nil end
  local cm = pc.PlayerCameraManager
  if not U.valid(cm) then return nil end
  return cm:GetCameraLocation()
end

-- Where the local player stands, {x, y, z}. Asked for by several parts in the same frame, so it is looked up once.
local place, place_at
function G.my_place()
  local now = U.now_ms()
  if place_at ~= now then
    local p = G.local_player()
    local l = p and p:K2_GetActorLocation()
    place, place_at = l and { l.X, l.Y, l.Z } or nil, now
  end
  return place
end

-- Leaves the current map and loads another one, the same way the game's own menu does.
function G.load_level(map)
  local gm = G.gamemode()
  if not U.valid(gm) then return false end
  G.lib():loadLevel(FName(map), T.load_level_option, true, gm)
  return true
end

---------------------------------------------------------------------------------------------------------------
-- World snapshot (shared world, step 1): the host's world travels to joiners as a save file.

local function save_dir()
  local ks = cdo("/Script/Engine.Default__KismetSystemLibrary")
  return ks:GetProjectSavedDirectory():ToString() .. "SaveGames/"
end

function G.saved_dir()
  return cdo("/Script/Engine.Default__KismetSystemLibrary"):GetProjectSavedDirectory():ToString()
end

function G.content_dir()
  return cdo("/Script/Engine.Default__KismetSystemLibrary"):GetProjectContentDirectory():ToString()
end

-- Name and file path of the save slot this game is currently playing ("" and nil when there is none).
function G.current_slot()
  local gi = G.game_instance()
  if not U.valid(gi) then return "", nil end
  local slot = gi.SlotName:ToString()
  if slot == "" then return "", nil end
  return slot, save_dir() .. slot .. ".sav"
end

-- Does this class (full object path) keep its contents in the save's container list?
local container_cache = {}
local function find_class(path)
  local c = StaticFindObject(path)
  if not U.valid(c) then pcall(LoadAsset, path); c = StaticFindObject(path) end
  return U.valid(c) and c or nil
end
function G.is_container_class(path)
  local known = container_cache[path]
  if known ~= nil then return known end
  local base, cls = find_class(T.container_class), find_class(path)
  local result = false
  if base and cls then
    local ok, is = pcall(function() return cls:IsChildOf(base) end)
    result = ok and is == true
  end
  container_cache[path] = result
  return result
end

-- The container list entry the local player's inventory uses right now (nil when not in a world).
function G.player_stack_index()
  local gm = G.gamemode()
  if not U.valid(gm) or not U.valid(gm.playerContainer) or not U.valid(gm.playerContainer.propInventory) then return nil end
  return gm.playerContainer.propInventory.Index
end

-- Host: exporting the world takes a moment because the game writes its save file in the background.
-- export_begin() starts the game's own save (the host's slot is written, like a normal manual save) and returns a
-- ticket; export_poll(ticket) returns nil while the file is still being written, then the bytes and game mode,
-- or false and a reason.
function G.export_begin()
  local gm = G.gamemode()
  local gi = G.game_instance()
  if not U.valid(gm) or not U.valid(gi) or not U.valid(gm.saveSlot) then return nil, "The host's world is not ready." end
  local slot = gi.SlotName:ToString()
  local path = slot ~= "" and (save_dir() .. slot .. ".sav") or nil
  local ticket = { path = path, before = path and U.read_file(path) or nil, started = U.now_ms(), mode = gi.GameMode, gm = gm }
  gm:save(false, true, false)
  return ticket
end

function G.export_poll(t)
  local age = U.now_ms() - t.started
  if t.path then
    local data = U.read_file(t.path)
    if data and #data > 0 and data ~= t.before then
      -- changed on disk; hand it over once two reads in a row agree (the write has finished)
      if data == t.last then return data, t.mode end
      t.last = data
      return nil
    end
    if age < 8000 then return nil end
    if data and #data > 0 then return data, t.mode end      -- the save never changed the file: send what is there
  end
  -- A world without a save slot (test worlds): serialize the live save object instead.
  if not U.valid(t.gm) or not G.gameplay_statics():SaveGameToSlot(t.gm.saveSlot, T.export_slot, 0) then return false, "The host could not save its world." end
  local data = U.read_file(save_dir() .. T.export_slot .. ".sav")
  if not data or #data == 0 then return false, "The host could not read its save." end
  return data, t.mode
end

-- The local player's own part of the save as the bytes of a small save file, taken from the running game without
-- saving the world. Position is the one of the last full save; everything the player carries is up to date.
function G.personal_save()
  local gm = G.gamemode()
  if not gm or not U.valid(gm.saveSlot) or not VotVMPObj_CopySave then return nil end
  local ss = gm.saveSlot
  local seen, order = { [T.container_stack_player_index] = true }, { T.container_stack_player_index }
  -- the contents of every container among a list of saved objects
  local function visit(rec)
    local class = rec[T.saved_object_class_field]
    if not U.valid(class) or not G.is_container_class(class:GetFullName():match("%S+$")) then return end
    local ints = rec[T.saved_object_ints_field]
    local index = #ints > 0 and #ints[1][T.ints_field] > 0 and ints[1][T.ints_field][1]
    if index and index >= 0 and not seen[index] then seen[index] = true; order[#order + 1] = index end
  end
  for _, where in ipairs({ "hold", "equipment" }) do
    for i = 1, #ss[where] do visit(ss[where][i][T.equipment_data_field]) end
  end
  local at = 1
  while at <= #order do
    local entry = ss.GObjStack[order[at] + 1]
    local items = entry and entry[T.stack_items_field]
    for i = 1, items and #items or 0 do visit(items[i]) end
    at = at + 1
  end
  local gs = G.gameplay_statics()
  local obj = gs:CreateSaveGameObject(StaticFindObject(T.save_slot_class))
  if not U.valid(obj) then return nil end
  if not VotVMPObj_CopySave(obj:GetAddress(), table.concat(T.player_save_properties, ","), table.concat(order, ",")) then return nil end
  if not gs:SaveGameToSlot(obj, T.personal_slot, 0) then return nil end
  return U.read_file(save_dir() .. T.personal_slot .. ".sav")
end

-- The running game's save object as the bytes of a save file, without the game gathering anything anew.
function G.live_save()
  local gm = G.gamemode()
  if not gm or not U.valid(gm.saveSlot) or not G.gameplay_statics():SaveGameToSlot(gm.saveSlot, T.export_slot, 0) then return nil end
  return U.read_file(save_dir() .. T.export_slot .. ".sav")
end

-- Copies properties out of the bytes of a save file into the running game's save object: the named ones, or all but those.
function G.take_save(data, names, all_but)
  if not U.write_file(save_dir() .. T.export_slot .. ".sav", data) then return false end
  local obj = G.gameplay_statics():LoadGameFromSlot(T.export_slot, 0)
  return U.valid(obj) and VotVMPObj_TakeSave(obj:GetAddress(), names, all_but) or false
end

-- Loads a level from the running game's save, the way the game goes from one to another.
function G.enter_level(map)
  local lib = G.lib()
  lib["Load Level as Sub Area"](lib, FName(map), T.load_level_option, G.gamemode())
end

-- Joiner: store the received world in its own slot and make it the slot the next level load uses.
function G.import_world(data, mode)
  local gi = G.game_instance()
  if not U.valid(gi) then return false end
  if not U.write_file(save_dir() .. T.join_slot .. ".sav", data) then return false end
  local obj = G.gameplay_statics():LoadGameFromSlot(T.join_slot, 0)
  if not U.valid(obj) then return false end
  gi:setSaveSlotObject(obj, T.join_slot)
  gi.GameMode = mode
  gi.loadObjects = true       -- load the objects stored in the save (the game's menu sets this for existing saves)
  return true
end

---------------------------------------------------------------------------------------------------------------
-- Day/night clock. The game keeps seconds into the day and total seconds on the clock actor and the day number
-- in the save object; hour and minute are derived from those every frame.
local function clock_objects()
  local gm = G.gamemode()
  if not U.valid(gm) then return nil end
  local c, ss = gm.daynightCycle, gm.saveSlot
  if not U.valid(c) or not U.valid(ss) then return nil end
  return c, ss
end

function G.clock_read()
  local c, ss = clock_objects()
  if not c then return nil end
  return { day = c.Day, total = c.totalTime, day_number = ss.savedtime.Z, scale = c.TimeScale, max = c.MaxTime }
end

function G.clock_set_scale(scale)
  local c = clock_objects()
  if c then c.TimeScale = scale end
end

-- Follower: stop the local clock from running by itself and put it where the authority's is.
function G.clock_drive(day, day_number, total)
  local c, ss = clock_objects()
  if not c then return end
  if c.TimeScale ~= 0 then c.TimeScale = 0 end
  c.Day = day
  c.totalTime = total
  if ss.savedtime.Z ~= day_number then ss.savedtime.Z = day_number end
end

-- One of the game's own models or materials by its path, loaded if need be. nil: there is none.
local assets = {}
function G.asset(path)
  if path == "" then return nil end
  if U.valid(assets[path]) then return assets[path] end
  local a = StaticFindObject(path)
  if not U.valid(a) then pcall(LoadAsset, path); a = StaticFindObject(path) end
  assets[path] = U.valid(a) and a or nil
  return assets[path]
end

-- Shows a short toast using the game's own notification helper (best effort).
function G.toast(text)
  U.try("toast", function()
    local pc = G.controller(); if not pc then return end
    G.lib():addHint(FText(text), 0, false, pc)
  end)
end

return G
