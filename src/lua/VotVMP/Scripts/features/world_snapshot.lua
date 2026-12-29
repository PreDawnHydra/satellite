-- Feature: world snapshot on join. A player about to join asks the host for its world; the host saves, waits
-- for the save file to be complete, and sends it in pieces. The joiner stores it in its own slot and loads it.
local U = require("util")
local P = require("proto")
local G = require("game")

return function(S)
  local CHUNK = 16384
  local exports = {}        -- host: peer -> { ticket, player_id }
  local rx                  -- joiner: { parts, size, got, mode, progress }
  -- transform(data, player_id) -> data or nil, reason: lets another feature shape the world one joiner gets.
  -- When it fails the join is refused; the unchanged world is never sent in its place.
  local M = { transform = nil }

  local function send_world(peer, data, mode)
    local whole = #data
    data = VotVMPData_Pack(data, whole)
    S.send_to(peer, P.world_begin(#data, mode, whole), P.CH_FILE)
    for pos = 1, #data, CHUNK do S.send_to(peer, P.world_chunk(data:sub(pos, pos + CHUNK - 1)), P.CH_FILE) end
    S.send_to(peer, P.world_end(), P.CH_FILE)
    U.log("sent the world (%d bytes, %d on the way) to a joining player", whole, #data)
  end

  S.add_feature({
    name = "world snapshot",
    messages = {
      [P.WORLD_REQUEST] = {
        prejoin = function(peer)
          if exports[peer] then return end
          local ticket, problem = G.export_begin()
          if not ticket then return S.reject(peer, problem) end
          exports[peer] = { ticket = ticket, player_id = S.queried[peer].player_id }
        end,
      },
      [P.WORLD_BEGIN] = { query = function(data)
        if not rx then return end
        local _, size, mode, whole = string.unpack("<BI4BI4", data)
        rx.size, rx.mode, rx.whole = size, mode, whole
        S.touch_query()
      end },
      [P.WORLD_CHUNK] = { query = function(data)
        if not rx then return end
        rx.parts[#rx.parts + 1] = data:sub(2)
        rx.got = rx.got + #data - 1
        S.touch_query()                       -- the timeout counts from the last piece, not from the start
        if rx.progress then U.try("progress", rx.progress, rx.got, rx.size) end
      end },
      [P.WORLD_END] = { query = function()
        if not rx then return end
        local world, size, mode = table.concat(rx.parts), rx.size, rx.mode
        world = #world == size and VotVMPData_Unpack(world, size, rx.whole)
        rx = nil
        if not world then S.finish_query(nil, "World download incomplete. Try again."); return end
        local info = S.query_info
        info.world, info.mode = world, mode
        S.finish_query(info)
      end },
    },
    on_peer_gone = function(peer) exports[peer] = nil end,
    on_reset = function() exports, rx = {}, nil end,
    on_host_update = function()
      for peer, e in pairs(exports) do
        local data, mode = G.export_poll(e.ticket)
        if data then
          exports[peer] = nil
          local why
          if M.transform then
            local ok, out, reason = pcall(M.transform, data, e.player_id)
            if ok and out then data = out else data, why = nil, (ok and reason or out) end
          end
          if data then send_world(peer, data, mode)
          else
            U.log("could not prepare the world for a joining player: %s", tostring(why))
            S.reject(peer, "The host could not send its world. See the host's log for details.")
          end
        elseif data == false then
          exports[peer] = nil
          S.reject(peer, mode)
        end
      end
    end,
  })

  -- Joiner: ask a host about its game and fetch its world. callback(info) with info.world and info.mode set,
  -- or callback(nil, reason). progress(got, size) is called as pieces arrive.
  function M.fetch(address, port, callback, progress)
    S.query(address, port, callback, { after_info = function()
      local function request()
        rx = { parts = {}, size = 0, got = 0, progress = progress }
        S.send_host(P.world_request())
      end
      if S.skins then S.skins.before_joining(request) else request() end
      return true
    end })
  end

  return M
end
