-- Feature: one shared clock. Only the main world has a day/night clock, and only the one of that world's keeper
-- (keepers.lua) runs; every other copy's clock is stopped and set each frame to where the keeper's is
-- (clock_follow.lua), wherever its player is, so time of day, day number and
-- speed (sleeping, settings) are the same for everyone and a rejoining or lagging player snaps back in step.
local U = require("util")
local P = require("proto")
local G = require("game")
local Follow = require("clock_follow")

return function(S)
  local SEND_MS = 1000
  local seq, next_send, predicted = 0, 0, nil
  local follow, stopped_scale, known = nil, nil, nil

  local function keeper_send(now, reliable)
    local c = G.clock_read()
    if not c then return end
    seq = (seq + 1) & 0xFFFFFFFF
    local d = P.clock({ seq = seq, host_ms = now & 0xFFFFFFFF, day = c.day, total = c.total, day_number = c.day_number,
      scale = c.scale, max = c.max })
    if S.mode == "host" then S.broadcast(d, nil, P.CH_STATE, reliable) else S.send_host(d, P.CH_STATE, reliable) end
    next_send = now + SEND_MS
    predicted = { abs = c.day_number * c.max + c.day, scale = c.scale, at = now }
  end

  local function hear(data)
    local msg = P.read_clock(data)
    if not msg then return end
    follow = follow or Follow.new()
    if Follow.accept(follow, msg, U.now_ms()) then seq = msg.seq end        -- whoever takes over counts on from there
  end
  -- What time it is in the main world: seconds since the first day began and the length of a day; nil if not known.
  function S.world_time()
    local c = G.clock_read()
    if c and c.max > 0 and (S.keeps(G.map_name()) or not follow) then known = { c.day_number * c.max + c.day, c.max }
    else
      local day, number = Follow.at(follow or {}, U.now_ms())
      if day then known = { number * follow.last.max + day, follow.last.max } end
    end
    if known then return known[1], known[2] end                      -- nobody in the main world: time stands still there
  end

  local function release()
    if stopped_scale ~= nil then G.clock_set_scale(follow and follow.last and follow.last.scale or stopped_scale) end
    follow, stopped_scale = nil, nil
  end

  S.add_feature({
    name = "clock",
    messages = {
      [P.CLOCK] = {
        host = function(peer, player, data)
          local k = S.keepers[player.map]
          if k and k.id == player.id then hear(data); S.broadcast(data, peer, P.CH_STATE) end
        end,
        client = function(data) hear(data) end,
      },
    },
    on_joined = function() seq, next_send, predicted = 0, 0, nil; follow, stopped_scale, known = nil, nil, nil end,
    on_player_added = function() next_send = 0 end,          -- a new player hears the time at once
    on_leaving = release,
    on_reset = release,
    on_update = function(now, map)
      local c = G.clock_read()
      if not c then return end
      if S.keeps(map) then
        if stopped_scale ~= nil then
          -- this copy's clock is the one that counts from here on: it goes on from where it was led to
          G.clock_set_scale(follow and follow.last and follow.last.scale > 0 and follow.last.scale or stopped_scale)
          follow, stopped_scale, predicted, next_send = nil, nil, nil, 0
          return
        end
        follow = nil
        known = { c.day_number * c.max + c.day, c.max }
        if now >= next_send then return keeper_send(now, predicted == nil or next_send == 0) end
        -- a jump (sleeping ended, time set by the game) or a speed change goes out immediately
        if predicted and now - predicted.at >= 100 then
          local expect = predicted.abs + predicted.scale * (now - predicted.at) / 1000
          local abs = c.day_number * c.max + c.day
          if c.scale ~= predicted.scale or math.abs(abs - expect) > 2 + predicted.scale then keeper_send(now, true) end
        end
        return
      end
      if not follow then return end
      local day, day_number, total = Follow.at(follow, now)
      if not day then return end
      if c.scale ~= 0 then stopped_scale = c.scale end
      G.clock_drive(day, day_number, total)
    end,
  })
end
