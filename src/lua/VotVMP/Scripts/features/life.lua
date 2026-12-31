-- Feature: dying and coming back. A player who dies stays in the game: their body lies where they fell, what they
-- carried lies around it for the others, and they watch through the eyes of the living until the next sun-up.
-- When nobody is left alive the game ends for everyone the way it normally does, and the save has to be loaded.
--
-- The game's own death always goes through two functions with a "death" switch. Gates (objects.cpp) turn that
-- switch off, so a death arrives as an ordinary fall, which this feature then holds until the host's list of the
-- dead (life_core.lua) no longer has this player on it. The host is on that list like anybody else.
local U = require("util")
local P = require("proto")
local L = require("life_core")
local G = require("game")
local Puppets = require("puppets")
local Banner = require("banner")
local T = G.tables

return function(S)
  local M = { dead = {} }                -- dead = set of player numbers, the same on every copy
  local SAFE_AFTER_MS = 4000             -- nothing hurts a player who just came back
  local core                             -- host: the rules
  local gates, gates_map, blows
  local down                             -- this player is dead: { told =, items =, next_item =, count =, at = }
  local safe_until, ending
  local watching, camera                 -- player number, camera actor
  local want_step = 0
  local known                            -- the first list only says how things are, later ones are news

  -------------------------------------------------------------------------------------------------------------
  -- Gates

  local function open_gates() if VotVMPGate_Clear then VotVMPGate_Clear() end; gates, gates_map = nil, nil end
  local function close_gates(map)
    if gates and gates_map == map then return end
    open_gates()
    gates, gates_map = {}, map
    for i, fn in ipairs(T.death_functions) do
      gates[i] = VotVMPGate_Add and VotVMPGate_Add(fn, "death", "death=0") or 0
      if gates[i] == 0 then U.log("life: cannot watch %s, a death would end this player's game", fn) end
    end
    blows = VotVMPGate_Add and VotVMPGate_Add(T.blow.fn, "", "") or 0
    if blows == 0 then U.log("life: cannot watch %s, players cannot strike each other", T.blow.fn) end
  end
  -- How often this player has struck with what is in their hand since the last time this was asked (features/hurt.lua).
  function M.swung() return gates and blows and blows ~= 0 and VotVMPGate_Hits(blows) or 0 end
  local struck
  -- Something ended this player's game in its own way (features/stage.lua): that is a death like any other.
  function M.strike(by) if not struck then U.log("life: caught by %s", by) end; struck = true end
  local function died_now()
    local hit = struck
    struck = false
    for _, g in ipairs(gates or {}) do if g ~= 0 and VotVMPGate_Hits(g) > 0 then hit = true end end
    return hit
  end

  -------------------------------------------------------------------------------------------------------------
  -- The body

  local function vitals(gm, least)
    local ss = gm.saveSlot
    ss.health = ss.maxHealth
    for _, n in ipairs(T.vital_needs) do if ss[n] < least then ss[n] = least end end
  end

  local function hold_down(p)
    p.startInvinc, p.noWakeup, p.canGetUp = true, true, false
    if not p.isRagdoll then p:ragdollMode(true, false, false) end
  end

  local function body_place(p)
    local r = p.ragdollActor
    local l = (U.valid(r) and r or p):K2_GetActorLocation()
    return l.X, l.Y, l.Z
  end

  local function put_beside(a, n, p)
    if not U.valid(a) then return end
    local x, y, z = body_place(p)
    local dx, dy = L.drop_spot(n)
    -- out from the body along the way, so that nothing ends up behind a wall
    a:K2_SetActorLocation({ X = x, Y = y, Z = z + 40 }, false, {}, true)
    a:K2_SetActorLocation({ X = x + dx, Y = y + dy, Z = z + 40 }, true, {}, true)
  end

  -- One thing per call, so a full inventory does not cost a long frame. true when there is nothing left.
  local function drop_one(gm, p)
    local ss = gm.saveSlot
    if #ss.hold > 0 and not down.hand then
      down.hand = true
      p:simulateDrop(true, false, true)
      down.count = down.count + 1
      put_beside(p.droppedItem, down.count, p)
      return false
    end
    local bag = gm.playerContainer
    local n = #bag.nameData
    if n == 0 or down.left and n >= down.left then return true end     -- done, or the last one would not come out
    down.left = n
    local out = {}
    bag.propInventory:takeObj(n - 1, true, out, out, out)
    down.count = down.count + 1
    put_beside(out.object or out.Object, down.count, p)
    if n == 1 then U.try("refresh inventory", function() gm.playerInterface:updateSlotInv() end) end
    return false
  end

  -------------------------------------------------------------------------------------------------------------
  -- Watching the living

  local function living()
    local t = {}
    for id, q in pairs(Puppets.list) do if not M.dead[id] and U.valid(q.actor) and q.pos then t[#t + 1] = id end end
    table.sort(t)
    return t
  end
  local function look_through(id)
    local before = watching and Puppets.list[watching]
    if before and U.valid(before.actor) then before.actor:SetActorHiddenInGame(false) end
    watching = id
  end
  local function stop_watching()
    look_through(nil)
    local pc, p = G.controller(), G.local_player()
    if pc and p then U.try("view back", function()          -- whatever caught them may have taken the view and the controls
      pc:SetViewTargetWithBlend(p, 0, 0, 0, false); p:EnableInput(pc)
    end) end
    if U.valid(camera) then camera:K2_DestroyActor() end
    camera = nil
  end
  local function watch()
    local list = living()
    local step = want_step; want_step = 0
    local at
    for i, id in ipairs(list) do if id == watching then at = i end end
    if #list == 0 then if watching or camera then stop_watching() end return end
    if not at then look_through(list[1]) elseif step ~= 0 and #list > 1 then look_through(list[(at - 1 + step) % #list + 1]) end
    local q, pc = Puppets.list[watching], G.controller()
    local where = { X = q.pos.x, Y = q.pos.y, Z = q.pos.z + T.eye_height }
    local rot = { Pitch = q.pos.pitch, Yaw = q.pos.yaw, Roll = 0 }
    if not U.valid(camera) then
      local gs = G.gameplay_statics()
      local tr = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = where, Scale3D = { X = 1, Y = 1, Z = 1 } }
      camera = gs:BeginDeferredActorSpawnFromClass(pc, StaticFindObject("/Script/Engine.CameraActor"), tr, 1, nil)
      if not U.valid(camera) then camera = nil; return end
      gs:FinishSpawningActor(camera, tr)
      camera.CameraComponent.bConstrainAspectRatio = false
    end
    q.actor:SetActorHiddenInGame(true)
    camera:K2_SetActorLocationAndRotation(where, rot, false, {}, true)
    if not U.valid(pc.PlayerCameraManager.ViewTarget.Target) or pc.PlayerCameraManager.ViewTarget.Target:GetAddress() ~= camera:GetAddress() then
      pc:SetViewTargetWithBlend(camera, 0, 0, 0, false)
    end
  end

  -------------------------------------------------------------------------------------------------------------
  -- Dying and coming back, this player

  local function die(p, gm, fresh)
    if down then return end
    U.log("life: %s", fresh and "died" or "still dead")
    down = { told = not fresh, items = fresh, count = 0 }
    vitals(gm, 1)
    hold_down(p)
  end

  -- Beside the place where the morning's delivery is set down; in worlds without one, where the level starts players.
  local function start_place(p, gm)
    if U.valid(gm.drone) then
      local l = gm.drone.pickupLoc
      if l.X ~= 0 or l.Y ~= 0 then return { X = l.X, Y = l.Y, Z = l.Z + 100 }, 5 end
    end
    local l = p.SpawnLocation.Translation
    return { X = l.X, Y = l.Y, Z = l.Z }, 1
  end

  local function come_back(p, gm, now)
    down = nil
    Banner.show(nil)
    stop_watching()
    p.canGetUp, p.noWakeup = true, false
    p:forceWakeup()
    vitals(gm, T.needs_after_death)
    p.startInvinc = true
    safe_until = now + SAFE_AFTER_MS
    local at, apart = start_place(p, gm)
    p:teleportWObackrooms({ Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = at, Scale3D = { X = 1, Y = 1, Z = 1 } }, true, false)
    -- several players come back at once: not all into the same spot, and not through a wall
    local dx, dy = L.drop_spot(S.my_id)
    local l = p:K2_GetActorLocation()
    p:K2_SetActorLocation({ X = l.X + dx * apart, Y = l.Y + dy * apart, Z = l.Z }, true, {}, true)
    U.log("life: back at %.0f %.0f %.0f", l.X, l.Y, l.Z)
  end

  -- Everybody is dead: let the game do what it always does.
  local function real_death()
    ending = U.now_ms()
    open_gates()
    if VotVMPStage_KeepPlaying then VotVMPStage_KeepPlaying(false) end
    local p, gm = G.local_player(), G.gamemode()
    if not p or not gm then return end
    stop_watching()
    p.startInvinc, p.dead = false, false
    if p.isRagdoll then p:fallen(true) else p:kill() end
  end

  local function set_dead(ids)
    local before = M.dead
    M.dead = {}
    for _, id in ipairs(ids) do M.dead[id] = true end
    for id, p in pairs(S.players) do
      if known and id ~= S.my_id and not M.dead[id] ~= not before[id] then S.say(p.name .. (M.dead[id] and " died." or " respawned.")) end
    end
    known = true
    for id, q in pairs(Puppets.list) do Puppets.rename(id, q.name:gsub(" %(dead%)$", "") .. (M.dead[id] and " (dead)" or "")) end
    if down and M.dead[S.my_id] then down.told = true end
  end

  -------------------------------------------------------------------------------------------------------------
  -- Host

  local function present()
    local t = {}
    for _, p in pairs(S.players) do if p.player_id then t[p.player_id] = true end end
    return t
  end
  local function clock()
    return S.world_time()                      -- also while nobody here is in the main world
  end
  local function publish()
    local ids = {}
    for id, p in pairs(S.players) do if p.player_id and core:is_dead(p.player_id) then ids[#ids + 1] = id end end
    table.sort(ids)
    S.broadcast(L.dead_list(ids))
    set_dead(ids)
  end
  local function host_died(player)
    local abs, length = clock()
    if not abs or core.over then return end
    local over = core:died(player.player_id, abs, length, present())
    publish()
    if over then
      U.log("life: nobody is left alive")
      S.broadcast(string.char(L.GAME_OVER))
      real_death()
    end
  end

  local function life_file() return S.player_save and S.player_save.world_dir() .. "life.txt" end
  function M.save() if core and not core.over then U.write_file(life_file(), core:save() .. "\n") end end

  -------------------------------------------------------------------------------------------------------------

  local function reset()
    if down or safe_until then
      local p = G.local_player()
      if p then U.try("life release", function() p.startInvinc, p.noWakeup, p.canGetUp = false, false, true; if down then stop_watching() end end) end
    end
    Banner.show(nil)
    if U.valid(camera) then U.try("camera", function() camera:K2_DestroyActor() end) end
    core, down, safe_until, ending, watching, camera, M.dead, want_step, known = nil, nil, nil, nil, nil, nil, {}, 0, nil
    open_gates()
  end

  local function hours_left()
    local abs, length = clock()
    if not abs then return "" end
    local h = (L.next_sunrise(abs, length) - abs) / length * 24
    return string.format("%d:%02d", math.floor(h), math.floor(h * 60) % 60)
  end

  function M.is_down() return down ~= nil end
  function M.watching() return watching end
  function M.step(n) want_step = n end

  S.add_feature({
    name = "life",
    messages = {
      [L.DIED] = { host = function(_, player) if core then host_died(player) end end },
      [L.DEAD_LIST] = { client = function(data) local ids = L.read_dead_list(data); if ids then set_dead(ids) end end },
      [L.GAME_OVER] = { client = function() if not ending then real_death() end end },
    },
    on_joined = function()
      reset()
      if S.mode == "host" then core = L.load(U.read_file(life_file() or "")); publish() end
    end,
    on_player_added = function() if core then publish() end end,
    on_player_removed = function() if core then publish() end end,
    on_leaving = reset,
    on_reset = reset,
    on_host_update = function()
      if not core or core.over then return end
      if next(core.due) == nil then return end
      local abs, length = clock()
      if abs and #core:tick(abs, length, present()) > 0 then publish() end
    end,
    on_update = function(now, map)
      if ending then
        Banner.show("All players are dead. Load the save to continue.")
        -- the host stays a little longer, so that nobody is told the connection was lost
        if map == T.menu_map and (S.mode == "client" or not next(S.peers) or now - ending > 20000) then S.leave(true) end
        return
      end
      if map == "" or map == T.menu_map then return end
      local p, gm = G.local_player(), G.gamemode()
      if not p or not gm or not U.valid(gm.saveSlot) then return end
      close_gates(map)
      if died_now() and not down and not (safe_until and now < safe_until) then
        die(p, gm, true)
        if S.mode == "host" then host_died(S.players[1]) else S.send_host(string.char(L.DIED)) end
        if ending then return end
      end
      if M.dead[S.my_id] and not down then die(p, gm, false) end                 -- came back into the game dead
      if down then
        if down.told and not M.dead[S.my_id] then come_back(p, gm, now); return end
        hold_down(p)
        if down.items and now >= (down.next_item or 0) then
          down.next_item = now + 60
          local ok, done = pcall(drop_one, gm, p)
          if not ok then U.log("life: could not drop something: %s", tostring(done)) end
          if done or not ok then down.items = false end
        end
        watch()
        local who = watching and S.players[watching]
        Banner.show("You died\nRespawn at sunrise: " .. hours_left() .. " hours" ..
          (who and "\nSpectating " .. who.name .. (#living() > 1 and "   (Left/Right arrow: Switch player)" or "") or ""))
      elseif safe_until and now >= safe_until then
        safe_until = nil
        p.startInvinc = false
      end
    end,
  })
  return M
end
