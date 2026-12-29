-- Feature: personal saves. Every player's position, inventory, gear and vitals live in a few top-level
-- properties of the game's save file. Each player sends those to the host whenever their game saves and when
-- they leave; the host keeps one small file per player ID next to its saves and swaps that player's part into
-- the world they receive when they come back. A new player gets a world with the personal part removed, which
-- makes the game start them fresh (never as a copy of the host).
--
-- Belongings and world must never disagree, or a crash would lose or double items:
--   * When a joined player's belongings change (something picked up, dropped, taken out of a container) their part
--     is sent again right after the message about that change, on the same ordered channel.
--   * The host keeps the newest parts in memory and writes them to disk only together with its world save, so the
--     files on disk always belong to the same moment. If the host crashes, everybody goes back to that moment.
local U = require("util")
local P = require("proto")
local G = require("game")
local T = G.tables
local Bundle = require("player_bundle")

return function(S, World)
  local NAMES = {}
  for _, n in ipairs(T.player_save_properties) do NAMES[n] = true end
  local B = Bundle({
    names = NAMES, aligned = T.player_save_aligned_arrays,
    stack = T.container_stack_property, save_struct = T.saved_object_struct,
    player_index = T.container_stack_player_index, is_container = G.is_container_class,
  })
  local MAX_BLOB = 32 * 1024 * 1024
  local WATCH_MS = 5000            -- how often a joined player checks whether its game has saved
  local FORCE_SAVE_MS = 300000     -- save on our own if the game has not saved for this long
  local BELONGINGS_MS = 200        -- at most this often right after a change
  local FINAL_TIMEOUT_MS = 12000
  local WORLD_TIMEOUT_MS = 60000   -- when a whole level has to be sent as well (world_keep.lua)
  local M = { bundles = B }

  -------------------------------------------------------------------------------------------------------------
  -- Host: storage

  function M.world_dir()
    local slot = G.current_slot()
    if slot == "" then slot = "_unsaved" end
    local dir = G.saved_dir() .. "VotVMP/worlds/" .. slot:gsub("[^%w_%-]", "_") .. "/"
    if VotVMPFile_MakeDirs then VotVMPFile_MakeDirs(dir .. "players/") end
    return dir
  end
  local function store_path(player_id) return M.world_dir() .. "players/" .. player_id .. ".sav" end

  local latest = {}                  -- player ID -> { blob =, saved = on disk }

  local function store(player_id, blob)
    if #blob > MAX_BLOB then return false end
    local ok, why = B.check(blob)                         -- only well-formed bundles are ever kept
    if not ok then return false, why end
    latest[player_id] = { blob = blob }
    return true
  end

  local function write_down(player_id, blob)
    local path = store_path(player_id)
    -- write beside the old file, then swap, so a crash mid-write cannot destroy the last good copy
    if not U.write_file(path .. ".new", blob) then return false end
    os.remove(path .. ".old")
    os.rename(path, path .. ".old")
    if not os.rename(path .. ".new", path) then os.rename(path .. ".old", path); return false end
    return true
  end

  function M.flush()
    if S.life then S.life.save() end
    for id, e in pairs(latest) do
      if not e.saved then
        e.saved = write_down(id, e.blob)
        if not e.saved then U.log("could not write the personal save of a player") end
      end
    end
  end

  local function load(player_id)
    if latest[player_id] then return latest[player_id].blob, true end
    local path = store_path(player_id)
    for _, file in ipairs({ path, path .. ".old" }) do
      local bytes = U.read_file(file)
      if bytes and #bytes > 0 then
        if B.check(bytes) then return bytes, true end
        U.log("stored save %s is damaged, trying the previous one", file)
      end
    end
    return nil, U.read_file(path) ~= nil       -- second value: this player has been here before
  end

  -- The world a given player should receive: the host's world with that player's personal part swapped in.
  function M.world_for(world_bytes, player_id)
    local mine, known = load(player_id)                 -- nil for a new player: they start fresh
    if known and not mine then return nil, "the stored save of this player is damaged" end
    local world, why = B.apply(world_bytes, mine)
    if not world then return nil, why end
    return world
  end
  World.transform = M.world_for

  -------------------------------------------------------------------------------------------------------------
  -- Joined player: sending

  local watch = { next = 0, stamp = nil, pending = nil, last_sent = nil, last_change = 0 }
  local final                        -- { deadline, done } while a last save is on its way before leaving
  local ticket                       -- a save we started ourselves

  local function stamp_of(path)
    if not VotVMPFile_Stamp then return nil end
    local size, time = VotVMPFile_Stamp(path)
    return size and (size .. ":" .. time) or nil
  end

  local function send_from_file()
    local _, path = G.current_slot()
    local data = path and U.read_file(path)
    if not data or #data == 0 then return false end
    local index = G.player_stack_index()
    if index ~= nil and index ~= T.container_stack_player_index then
      -- the game moved the inventory somewhere this mod version does not expect: sending would store the wrong
      -- container as this player's inventory, so send nothing and say so
      if not watch.warned then watch.warned = true; S.say("Unsupported game version. Your progress is not being saved to the host.") end
      return false
    end
    local blob, why = B.extract(data)
    if not blob then U.log("could not build the personal save: %s", tostring(why)); return false end
    if blob == watch.last_sent and not final then return true end
    watch.last_sent = blob
    S.send_host(P.player_save(blob))
    return true
  end

  -- The player's own part right now, without saving the world. false when it could not be made.
  local function send_belongings()
    local index = G.player_stack_index()
    if index ~= T.container_stack_player_index then return false end
    local data = G.personal_save()
    local blob = data and B.extract(data)
    if not blob then return false end
    if blob ~= watch.last_sent then watch.last_sent = blob; S.send_host(P.player_save(blob)) end
    return true
  end

  local function finish_final(ok, given_up)
    local f = final
    if f and f.world and not given_up then f.ok = ok; return end           -- the level is still on its way
    final, ticket = nil, nil
    if f and f.done then U.try("final save done", f.done, ok) end
  end

  -- Save now, hand the personal part to the host, then call done(ok). Used before leaving.
  function M.save_and_send(done)
    if S.mode ~= "client" or not S.joined then if done then done(false) end return end
    if final then return end
    final = { deadline = U.now_ms() + FINAL_TIMEOUT_MS, done = done }
    if G.local_player() then
      ticket = G.export_begin()           -- still in the world: run a fresh save first
      if not ticket then final.send_at = U.now_ms() end
    else
      final.send_at = U.now_ms() + 1500   -- already back in the menu: the game saved on the way out
    end
  end

  local function client_update(now)
    if final then
      if ticket then
        local data = G.export_poll(ticket)
        if data ~= nil then ticket = nil; final.send_at = now end
      end
      if final.send_at and now >= final.send_at and not final.sent then
        final.sent = true
        if S.world_keep.saved(true) then final.world, final.deadline = true, now + WORLD_TIMEOUT_MS end
        if not send_from_file() then finish_final(false); return end
      end
      if now > final.deadline then finish_final(false, true) end
      return
    end
    local core = S.objects and S.objects.core
    if core and core.belongings and now - (watch.belongings_at or 0) >= BELONGINGS_MS then
      core.belongings, watch.belongings_at = false, now
      if not U.try("send belongings", send_belongings) then U.log("could not send the current belongings") end
    end
    if now < watch.next then return end
    watch.next = now + WATCH_MS
    local _, path = G.current_slot()
    if not path then return end
    local stamp = stamp_of(path)
    if stamp ~= watch.stamp then
      -- the game saved (autosave, manual save, sleeping, ...): wait one more look so the write is complete
      watch.stamp, watch.pending, watch.last_change = stamp, true, now
      watch.next = now + 1000
    elseif watch.pending then
      watch.pending = false
      send_from_file()
      S.world_keep.saved()
    elseif now - watch.last_change > FORCE_SAVE_MS and G.local_player() then
      watch.last_change = now
      G.export_begin()                    -- the watcher above picks the result up
    end
  end

  -------------------------------------------------------------------------------------------------------------
  -- Host: asking everyone for a last save before the session ends

  local saving                       -- { ticket, done } while the world is saved for the last time
  local closing                      -- { deadline, waiting = {peer -> true}, done }

  function M.collect_then(done)
    if S.mode ~= "host" then done(); return end
    closing = { deadline = U.now_ms() + FINAL_TIMEOUT_MS, waiting = {}, done = done }
    for peer, id in pairs(S.peers) do
      closing.waiting[peer] = true
      if S.world_keep.owes(id) then closing.waiting[-1 - peer] = true; closing.deadline = U.now_ms() + WORLD_TIMEOUT_MS end
    end
    S.broadcast(P.save_request())
  end

  local world_stamp, world_next, world_changed = nil, 0, false
  local function host_update(now)
    if now >= world_next then
      world_next = now + 500
      local _, path = G.current_slot()
      local stamp = path and stamp_of(path)
      if stamp ~= world_stamp then world_stamp, world_changed = stamp, true      -- being written: look again
      elseif world_changed then world_changed = false; M.flush() end
    end
    if saving then
      if not saving.ticket or G.export_poll(saving.ticket) ~= nil then local done = saving.done; saving = nil; done() end
      return
    end
    if not closing then return end
    if next(closing.waiting) == nil or now > closing.deadline then
      local done = closing.done
      closing = nil
      done()
    end
  end

  S.add_feature({
    name = "player save",
    messages = {
      [P.PLAYER_SAVE] = { host = function(peer, player, data)
        local ok, why = store(player.player_id, data:sub(2))
        if not ok then U.log("refused the personal save of %s: %s", player.name, tostring(why)) end
        S.send_to(peer, P.player_saved(ok))
        if closing then closing.waiting[peer] = nil end
      end },
      [P.PLAYER_SAVED] = { client = function(data)
        local ok = P.read_player_saved(data)
        if ok then watch.refused = false
        elseif not watch.refused then
          watch.refused = true
          S.say("The host could not save your progress. Changes since the last save may be lost.")
        end
        if final then finish_final(ok) end
      end },
      [P.SAVE_REQUEST] = { client = function() M.save_and_send(nil) end },
    },
    on_joined = function()
      local _, path = G.current_slot()
      watch = { next = U.now_ms() + WATCH_MS, stamp = path and stamp_of(path), pending = false, last_sent = nil, last_change = U.now_ms() }
      final, ticket, closing, saving = nil, nil, nil, nil
      latest = {}
      world_stamp, world_next, world_changed = path and stamp_of(path), 0, false
    end,
    on_peer_gone = function(peer) if closing then closing.waiting[peer], closing.waiting[-1 - peer] = nil, nil end end,
    on_reset = function() final, ticket, closing, saving = nil, nil, nil, nil end,
    on_update = function(now) if S.mode == "client" then client_update(now) end end,
    on_host_update = host_update,
  })

  function M.world_arrived(peer) if closing then closing.waiting[-1 - peer] = nil end end            -- host
  function M.world_stored()                                                                        -- joined player
    if not final or not final.world then return end
    final.world = nil
    if final.ok ~= nil then finish_final(final.ok) end
  end

  -- Leave or stop hosting without losing anyone's progress: personal saves travel first, then the connection
  -- closes. status(text) is optional and receives plain progress lines.
  function S.leave_saving(status, done)
    local function finish() S.leave(); if done then done() end end
    if S.mode == "client" and S.joined then
      if status then status("Saving your progress...") end
      M.save_and_send(function(ok)
        if not ok then S.say("Final save not confirmed by the host. Your last autosave is kept.") end
        finish()
      end)
    elseif S.mode == "host" and next(S.peers) then
      if status then status("Saving player progress...") end
      M.collect_then(function()
        -- the world as it is now and everybody's part, saved together
        if status then status("Saving world...") end
        S.world_keep.finish()
        saving = { ticket = G.export_begin(), done = function() M.flush(); finish() end }
      end)
    else
      finish()
    end
  end

  return M
end
