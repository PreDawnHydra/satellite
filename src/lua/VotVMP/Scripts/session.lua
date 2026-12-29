-- Multiplayer session core: the connection, the handshake, the player list and message dispatch.
-- Everything that is actually synced lives in a feature module (features/*.lua) that plugs in with S.add_feature.
-- The host is a relay and referee; it gets no gameplay priority.
--
-- A feature is a table:
--   name                      for log messages
--   messages[type] = {        handlers by message type (types are listed in proto.lua)
--     host    = fn(peer, player, data, channel)   from a joined player
--     prejoin = fn(peer, data, channel)           from a peer that has not joined (queries, world requests)
--     client  = fn(data, channel)                 from the host, while joined
--     query   = fn(data, channel)                 from the host, while only asking about its game
--     world   = true          about the world of one level, between those who are in it and its keeper (keepers.lua):
--                             `host` then runs on the keeper's copy (peer is nil), `client` on everybody else's.
--                             Sent with S.to_keeper, S.to_player and S.to_level, never directly.
--   }
--   on_player_added(player), on_player_removed(player)   any player other than yourself
--   on_peer_gone(peer)        host: a connection closed (joined or not)
--   on_joined()               this game just became part of a session (as host or as client)
--   on_reset()                the session ended; drop all state
--   on_keeper(map, keeper)    the world of a level changed hands; keeper = {id, turn} or nil when nobody is in it any more
--   on_update(now, map)       every frame while joined
--   on_host_update(now)       every frame while hosting
local U = require("util")
local C = require("config")
local P = require("proto")
local G = require("game")
local Chat = require("chat")
local Keepers = require("keepers")

local S = {
  mode = nil,            -- nil | "host" | "client" | "query" (asking a host about its game, not joined)
  my_id = nil,
  players = {},          -- id -> {id, name, skin, map, peer (host only), player_id (host only)}
  peers = {},            -- host only: peer -> id (after HELLO)
  queried = {},          -- host only: peer -> true once it passed the QUERY checks
  connecting_since = nil,
  joined = false,
  features = {},
  keepers = {},          -- level -> {map, id, turn}: whose copy of that level counts
}

S.MOD_VERSION = "0.10.1"
local CONNECT_TIMEOUT_MS = 15000
local UNREACHABLE = "Could not connect to the host. Check the IP address, port, firewall and port forwarding."
local last_map, seen_map, from_menu = nil, nil, false
local handlers = {}      -- message type -> handler table of the feature that owns it

function S.say(text) Chat.add(text); G.toast(text) end
local say = S.say

function S.add_feature(f)
  S.features[#S.features + 1] = f
  for msg_type, h in pairs(f.messages or {}) do
    assert(not handlers[msg_type], "message type " .. msg_type .. " is already taken")
    handlers[msg_type] = h
  end
end

local function each(event, ...)
  for _, f in ipairs(S.features) do
    if f[event] then U.try(f.name .. " " .. event, f[event], ...) end
  end
end

---------------------------------------------------------------------------------------------------------------
-- Sending

function S.send_to(peer, data, channel, reliable)
  return VotVMPNet_Send(peer, channel or P.CH_CONTROL, reliable ~= false, data)
end

-- Client: to the host.
function S.send_host(data, channel, reliable) return S.send_to(-1, data, channel, reliable) end

-- Host: to every joined player, optionally except one.
function S.broadcast(data, except_peer, channel, reliable)
  for peer in pairs(S.peers) do
    if peer ~= except_peer then S.send_to(peer, data, channel, reliable) end
  end
end

-- Host: refuse a peer with a reason shown to that player, then drop the connection.
function S.reject(peer, reason)
  S.send_to(peer, P.reject(reason))
  VotVMPNet_Kick(peer)
end

---------------------------------------------------------------------------------------------------------------
-- The world of a level: its keeper and the others in it. All of it goes through the host, wrapped in P.WORLD_OF.

local list_of_keepers           -- host: keepers.lua
local take_wrapped

-- The keeper of a level, but only once this copy itself counts as being in it.
function S.keeper(map)
  local me = S.players[S.my_id]
  return me and me.map == map and S.keepers[map] or nil
end
function S.keeps(map) local k = S.keeper(map); return k ~= nil and k.id == S.my_id end

local function wrapped(k, who, except, data) return string.pack("<BI2BB", P.WORLD_OF, k.turn, who, except or 0) .. data end
local function mine() local me = S.players[S.my_id]; return me and S.keepers[me.map] end

-- From anybody in the level to its keeper.
function S.to_keeper(data, channel, reliable)
  local k = mine()
  if not k or k.id == S.my_id then return end
  if S.mode ~= "host" then return S.send_host(wrapped(k, 0, 0, data), channel, reliable) end
  local p = S.players[k.id]
  if p and p.peer then S.send_to(p.peer, wrapped(k, S.my_id, 0, data), channel, reliable) end
end
local function pass(k, who, except, data, channel, reliable)
  local d = wrapped(k, who, except, data)
  for id, p in pairs(S.players) do
    if p.peer and p.map == k.map and id ~= k.id and id ~= except and (who == 0 or who == id) then S.send_to(p.peer, d, channel, reliable) end
  end
end
-- From the keeper to one player, or to everybody in the level except one.
function S.to_player(id, data, channel, reliable)
  local k = mine()
  if not k or k.id ~= S.my_id or id == S.my_id or id == 0 then return end
  if S.mode == "host" then pass(k, id, 0, data, channel, reliable) else S.send_host(wrapped(k, id, 0, data), channel, reliable) end
end
function S.to_level(data, except, channel, reliable)
  local k = mine()
  if not k or k.id ~= S.my_id then return end
  if S.mode == "host" then pass(k, 0, except, data, channel, reliable) else S.send_host(wrapped(k, 0, except, data), channel, reliable) end
end

-- from: the player it came from (host), nil on a joined copy
function take_wrapped(from, data, channel)
  if #data < 6 then return end
  local _, turn, who, except, pos = string.unpack("<BI2BB", data)
  local inner = data:sub(pos)
  local h = handlers[inner:byte(1)]
  if not h or not h.world then return end
  if S.mode == "host" then
    local k = S.keepers[from.map]
    if not k or k.turn ~= turn then return end                       -- from before the world changed hands
    local reliable = channel ~= P.CH_STATE
    if k.id == from.id then
      pass(k, who, except, inner, channel, reliable)
      if S.players[1].map == k.map and except ~= 1 and (who == 0 or who == 1) and h.client then h.client(inner, channel) end
    elseif k.id == 1 then if h.host then h.host(nil, from, inner, channel) end
    else
      local p = S.players[k.id]
      if p and p.peer then S.send_to(p.peer, wrapped(k, from.id, 0, inner), channel, reliable) end
    end
    return
  end
  local k = mine()
  if not k or k.turn ~= turn then return end
  if k.id ~= S.my_id then if h.client then h.client(inner, channel) end
  elseif S.players[who] and h.host then h.host(nil, S.players[who], inner, channel) end
end

local function set_keeper(map, id, turn)
  S.keepers[map] = id ~= 0 and { map = map, id = id, turn = turn } or nil
  U.log("the world of %s is kept by player %d now", map, id)
  each("on_keeper", map, S.keepers[map])
end
local function look_for_keepers(claims)
  if S.mode ~= "host" then return end
  for _, n in ipairs(list_of_keepers:look(S.players, function(m) return m == G.tables.menu_map end, claims)) do
    S.broadcast(P.keeper(n.map, n.id, n.turn))
    set_keeper(n.map, n.id, n.turn)
    if n.id == 0 then each("on_level_empty", n.map, n.before) end
  end
end
-- Host: who has the only current copy of a level nobody is in.
function S.holder(map) return list_of_keepers and list_of_keepers.held[map] end

---------------------------------------------------------------------------------------------------------------
-- Player list

local function my_profile()
  return { name = C.get("name"), skin = C.get("skin"), map = G.map_name() }
end

local function reset()
  each("on_reset")
  S.mode, S.my_id, S.players, S.peers, S.connecting_since, S.joined = nil, nil, {}, {}, nil, false
  S.queried, S.query_info = {}, nil
  last_map, seen_map, from_menu = nil, nil, false
  S.keepers, list_of_keepers = {}, nil
end

local function add_player(id, name, skin, map, peer, player_id)
  local p = { id = id, name = name, skin = skin, map = map, peer = peer, player_id = player_id }
  S.players[id] = p
  if id ~= S.my_id then each("on_player_added", p) end
  return p
end

local function remove_player(id)
  local p = S.players[id]
  S.players[id] = nil
  if p and id ~= S.my_id then each("on_player_removed", p) end
end

function S.player_count()
  local n = 0
  for _ in pairs(S.players) do n = n + 1 end
  return n
end

function S.player_names()
  local t = {}
  for _, p in pairs(S.players) do t[#t + 1] = p.name .. (p.id == S.my_id and " (you)" or "") end
  table.sort(t)
  return t
end

---------------------------------------------------------------------------------------------------------------
-- Starting and stopping

function S.host(port)
  if not VotVMPNet_Host then say("Multiplayer failed to load (main.dll missing). Reinstall the mod."); return false end
  if S.mode then S.leave(true) end
  port = port or C.num("port")
  -- spare connection slots so menu queries and "the game is full" replies still get through
  local ok, err = VotVMPNet_Host(port, C.num("max_players") + 1)
  if not ok then say("Could not host: " .. err .. "."); return false end
  S.mode, S.my_id, S.joined = "host", 1, true
  local me = my_profile()
  add_player(1, me.name, me.skin, me.map, nil, C.get("player_id"))
  list_of_keepers = Keepers.new()
  each("on_joined")
  look_for_keepers()
  S.max_players = C.num("max_players")
  U.log("hosting on port %d for up to %d players", port, S.max_players)       -- the player reads it in the menu (Multiplayer)
  return true
end

function S.join(address, port)
  if not VotVMPNet_Connect then say("Multiplayer failed to load (main.dll missing). Reinstall the mod."); return false end
  if S.mode then S.leave(true) end
  local host, p = address:match("^(.-):(%d+)$")
  if host then address, port = host, tonumber(p) end
  port = port or C.num("port")
  local ok, err = VotVMPNet_Connect(address, port)
  if not ok then say("Could not join: " .. err .. "."); return false end
  S.mode, S.connecting_since = "client", U.now_ms()
  S.server = address .. ":" .. port
  C.set("last_server", S.server)
  U.log("connecting to %s", S.server)
  return true
end

-- Asks a host about its game without joining. callback(info) with {map, players, max_players, host_name},
-- or callback(nil, reason). opts.after_info(info) may return true to keep the connection open for more
-- exchanges; a feature's query handlers then end it with S.finish_query.
function S.query(address, port, callback, opts)
  if not VotVMPNet_Connect then callback(nil, "Multiplayer failed to load (main.dll missing). Reinstall the mod."); return end
  if S.mode then S.leave(true) end
  local ok, err = VotVMPNet_Connect(address, port or C.num("port"))
  if not ok then callback(nil, "Could not join: " .. err .. "."); return end
  S.mode, S.connecting_since, S.query_callback, S.query_opts = "query", U.now_ms(), callback, opts or {}
end

function S.finish_query(info, reason)
  local cb = S.query_callback
  S.query_callback, S.query_opts, S.reject_reason = nil, nil, nil
  VotVMPNet_Close()
  reset()
  if cb then cb(info, reason) end
end

-- A query is given up when nothing arrives for a while; call this whenever progress was made.
function S.touch_query() S.connecting_since = U.now_ms() end

function S.leave(quiet)
  if not S.mode then return end
  if S.mode == "query" then S.query_callback = nil end
  local was = S.mode
  if S.joined then each("on_leaving") end
  if VotVMPNet_Close then VotVMPNet_Close() end
  reset()
  if not quiet then say(was == "host" and "Hosting stopped." or "You left the game.") end
end

-- Joins a host once the given map has finished loading (the menu loads the host's world first, then joins).
function S.join_after_load(address, port, map)
  S.pending_join = { address = address, port = port, map = map, since = U.now_ms() }
end

---------------------------------------------------------------------------------------------------------------
-- Host side

-- Why this player cannot join, in plain words, or nil when they can.
local bad_player_id
local function join_problem(proto, mod_version, game_version)
  if proto ~= P.VERSION or mod_version ~= S.MOD_VERSION then
    return string.format("Mod version mismatch. Host: %s. You: %s.", S.MOD_VERSION, mod_version)
  end
  local host_game = G.game_version()
  if game_version ~= host_game then
    return string.format("Game version mismatch. Host: %s. You: %s.", host_game, game_version)
  end
  if S.player_count() >= C.num("max_players") then return "The game is full." end
  if not G.local_player() then return "The host has not loaded a world." end
  return nil
end

-- Player IDs name files on the host, so only the exact shape the mod generates is accepted.
function bad_player_id(id)
  if #id ~= 32 or not id:match("^%x+$") then return "Invalid player ID. Delete config.txt in the mod folder and restart the game." end
  return nil
end

local function host_on_query(peer, data)
  local _, proto, mod_version, game_version, player_id = string.unpack("<BI2s2s2s2", data)
  local problem = join_problem(proto, mod_version, game_version) or bad_player_id(player_id)
  if problem then return S.reject(peer, problem) end
  S.send_to(peer, P.info(G.map_name(), S.player_count(), C.num("max_players"), S.players[1].name))
  S.queried[peer] = { player_id = player_id }
end

local function host_on_hello(peer, data)
  local _, proto, mod_version, game_version, player_id, name, skin, map = string.unpack("<BI2s2s2s2s2s2s2", data)
  local problem = join_problem(proto, mod_version, game_version) or bad_player_id(player_id)
  if problem then return S.reject(peer, problem) end
  for _, p in pairs(S.players) do
    if p.player_id == player_id then return S.reject(peer, "You are already connected to this game.") end
  end
  name = name:gsub("[%c]", ""):sub(1, 24)
  if name == "" then name = "Player" end
  local id = 2
  while S.players[id] do id = id + 1 end
  S.peers[peer] = id
  local list = {}
  for _, p in pairs(S.players) do list[#list + 1] = p end
  local me = { id = id, name = name, skin = skin, map = map }
  list[#list + 1] = me
  S.send_to(peer, P.welcome(id, C.num("max_players"), list, VotVMPObj_Running and VotVMPObj_Running(0) or 0))
  local p = add_player(id, name, skin, map, peer, player_id)
  S.broadcast(P.player_join(p), peer)
  for map, k in pairs(S.keepers) do S.send_to(peer, P.keeper(map, k.id, k.turn)) end
  look_for_keepers()
  say(name .. " joined the game.")
end

local function host_on_data(peer, channel, data)
  local kind = data:byte(1)
  local id = S.peers[peer]
  if not id then
    -- not joined yet: only the handshake and messages a feature explicitly accepts before joining
    if kind == P.HELLO then host_on_hello(peer, data)
    elseif kind == P.QUERY then host_on_query(peer, data)
    else
      local h = handlers[kind]
      if h and h.prejoin and S.queried[peer] then h.prejoin(peer, data, channel) end
    end
    return
  end
  local pl = S.players[id]
  if kind == P.MAP then
    local _, map = string.unpack("<Bs2", data)
    pl.map = map
    each("on_player_map", pl)
    S.broadcast(P.map_down(id, map), peer)
    look_for_keepers()
    return
  end
  if kind == P.WORLD_OF then return take_wrapped(pl, data, channel) end
  local h = handlers[kind]
  if h and h.host and not h.world then h.host(peer, pl, data, channel) end
end

local function host_on_disconnect(peer)
  local id = S.peers[peer]
  S.peers[peer] = nil
  S.queried[peer] = nil
  each("on_peer_gone", peer)
  if not id then return end
  local name = S.players[id] and S.players[id].name or "A player"
  remove_player(id)
  S.broadcast(P.player_leave(id, "left"))
  look_for_keepers()
  say(name .. " left the game.")
end

---------------------------------------------------------------------------------------------------------------
-- Client side

local function client_on_data(channel, data)
  local kind = data:byte(1)
  if kind == P.WELCOME then
    local _, my_id, max_players, running, count, pos = string.unpack("<BBBdB", data)
    if VotVMPObj_Running then VotVMPObj_Running(running) end
    S.my_id, S.joined, S.connecting_since = my_id, true, nil
    for _ = 1, count do
      local id, name, skin, map
      id, name, skin, map, pos = string.unpack("<Bs2s2s2", data, pos)
      add_player(id, name, skin, map)
    end
    each("on_joined")
    S.max_players = max_players
    U.log("joined the game (%d of %d players)", count, max_players)              -- the player reads it in the menu (Multiplayer)
  elseif kind == P.REJECT then
    local _, reason = string.unpack("<Bs2", data)
    S.reject_reason = reason
  elseif kind == P.PLAYER_JOIN then
    local _, id, name, skin, map = string.unpack("<BBs2s2s2", data)
    add_player(id, name, skin, map)
    say(name .. " joined the game.")
  elseif kind == P.PLAYER_LEAVE then
    local _, id = string.unpack("<BB", data)
    local name = S.players[id] and S.players[id].name or "A player"
    remove_player(id)
    say(name .. " left the game.")
  elseif kind == P.MAP then
    local _, id, map = string.unpack("<BBs2", data)
    if S.players[id] then S.players[id].map = map; each("on_player_map", S.players[id]) end
  elseif kind == P.KEEPER then
    local _, id, turn, map = string.unpack("<BBI2s2", data)
    set_keeper(map, id, turn)
  elseif kind == P.WORLD_OF then
    if S.joined then take_wrapped(nil, data, channel) end
  elseif S.joined then
    local h = handlers[kind]
    if h and h.client and not h.world then h.client(data, channel) end
  end
end

local function client_on_disconnect()
  local reason = S.reject_reason
  local was_joined = S.joined
  S.reject_reason = nil
  VotVMPNet_Close()
  reset()
  if reason then say("Could not join: " .. reason)
  elseif was_joined then say("Connection to the host lost."); if S.on_host_lost then S.on_host_lost() end
  else say(UNREACHABLE) end
end

local function query_on_data(channel, data)
  local kind = data:byte(1)
  if kind == P.INFO then
    local _, map, count, max_players, host_name = string.unpack("<Bs2BBs2", data)
    local info = { map = map, players = count, max_players = max_players, host_name = host_name }
    S.query_info = info
    S.touch_query()
    local after = S.query_opts and S.query_opts.after_info
    if not (after and after(info)) then S.finish_query(info) end
  elseif kind == P.REJECT then
    local _, reason = string.unpack("<Bs2", data)
    S.finish_query(nil, reason)
  else
    local h = handlers[kind]
    if h and h.query and S.query_info then h.query(data, channel) end
  end
end

---------------------------------------------------------------------------------------------------------------
-- Per-frame update (game thread)

local frame_count = 0
function S.update()
  frame_count = frame_count + 1
  local pj = S.pending_join
  if pj then
    if G.local_player() and G.map_name() == pj.map then
      S.pending_join = nil
      S.join(pj.address, pj.port)
    elseif U.now_ms() - pj.since > 300000 then
      S.pending_join = nil
    end
  end
  if not S.mode then return end
  -- 1. network events
  for _ = 1, 256 do
    local kind, peer, channel, data = VotVMPNet_Poll()
    if kind == 0 then break end
    if S.mode == "host" then
      if kind == 2 then host_on_disconnect(peer)
      elseif kind == 3 then U.try("host data", host_on_data, peer, channel, data) end
    elseif S.mode == "query" then
      if kind == 1 then S.send_host(P.query(S.MOD_VERSION, G.game_version(), C.get("player_id")))
      elseif kind == 2 then S.finish_query(nil, S.reject_reason or UNREACHABLE); return
      elseif kind == 3 then U.try("query data", query_on_data, channel, data) end
    else
      if kind == 1 then
        local me = my_profile()
        S.send_host(P.hello(S.MOD_VERSION, G.game_version(), C.get("player_id"), me.name, me.skin, me.map))
        last_map = me.map
      elseif kind == 2 then client_on_disconnect(); return
      elseif kind == 3 then U.try("client data", client_on_data, channel, data) end
    end
    if not S.mode then return end
  end
  local now = U.now_ms()
  if S.mode == "host" then each("on_host_update", now) end
  if S.mode == "query" then
    if now - S.connecting_since > CONNECT_TIMEOUT_MS then S.finish_query(nil, UNREACHABLE) end
    return
  end
  if S.mode == "client" and S.connecting_since and now - S.connecting_since > CONNECT_TIMEOUT_MS then
    client_on_disconnect(); return
  end
  if not S.joined then return end
  -- A multiplayer world never stops: opening the pause menu must not freeze this player's game.
  if frame_count % 10 == 0 then
    U.try("unpause", function()
      local pc = G.controller()
      if pc and G.gameplay_statics():IsGamePaused(pc) then G.gameplay_statics():SetGamePaused(pc, false) end
    end)
  end
  -- 2. map changes
  local map = G.map_name()
  if map ~= last_map then
    if map ~= "" then
      -- a save the host loads from the main menu is the world from then on
      from_menu = map ~= G.tables.menu_map and seen_map == G.tables.menu_map
      seen_map = map
    end
    last_map = map
    S.players[S.my_id].map = map
    if S.mode == "host" then S.broadcast(P.map_down(1, map)); look_for_keepers(from_menu and map ~= "" and 1 or nil) else S.send_host(P.map_up(map)) end
  end
  -- 3. features
  each("on_update", now, map)
end

return S
