-- Feature: player movement. Each player sends their own body state 20 times a second; the host relays it and
-- everyone shows the others as interpolated bodies (puppets.lua).
local U = require("util")
local P = require("proto")
local G = require("game")
local Puppets = require("puppets")

return function(S)
  local SEND_INTERVAL_MS = 50
  local last_send = 0

  local function host_send_states()
    for peer, id in pairs(S.peers) do
      local list = {}
      for pid, p in pairs(S.players) do
        if pid ~= id and p.state then list[#list + 1] = { id = pid, state = p.state } end
      end
      if #list > 0 then S.send_to(peer, P.state_down(list), P.CH_STATE, false) end
    end
  end

  S.add_feature({
    name = "movement",
    messages = {
      [P.STATE] = {
        host = function(_, player, data)
          if #data < 1 + P.STATE_SIZE then return end
          local s = P.unpack_state(data, 2)
          player.state = s
          local objects = S.objects and S.objects.core
          if objects then objects:note_clock(player.id, s.t, U.now_ms()) end
          Puppets.push_state(player.id, s)
        end,
        client = function(data)
          local count, pos = data:byte(2), 3
          for _ = 1, count do
            local id = data:byte(pos)
            local s
            s, pos = P.unpack_state(data, pos + 1)
            if S.players[id] then S.players[id].state = s; Puppets.push_state(id, s) end
          end
        end,
      },
    },
    on_player_added = function(p) Puppets.add(p.id, p.name, p.skin); Puppets.set_map(p.id, p.map) end,
    on_player_removed = function(p) Puppets.remove(p.id) end,
    on_player_map = function(p) Puppets.set_map(p.id, p.map) end,
    on_reset = function() Puppets.clear() end,
    on_update = function(now, map)
      if now - last_send >= SEND_INTERVAL_MS then
        last_send = now
        local st = G.local_state()
        if S.mode == "host" then
          if st then S.players[1].state = st end
          host_send_states()
        elseif st then
          S.send_host(P.state_up(st), P.CH_STATE, false)
        end
      end
      Puppets.update(map)
    end,
  })
end
