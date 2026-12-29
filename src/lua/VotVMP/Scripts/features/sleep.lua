-- Feature: sleeping together (sleep_core.lua). The game makes everything run twenty times faster on the copy of whoever
-- sleeps, the shared clock with it if that is the host. Here that happens only while every living player sleeps.
local G = require("game")
local U = require("util")
local C = require("sleep_core")
local T = G.tables

return function(S)
  local states, mine, told = {}, C.AWAKE, nil     -- by player number
  local before, sped, said, free                       -- the need for sleep at the last look; this copy's speed was changed here
  local function dilate(gm, v)
    local gs = G.gameplay_statics()
    if math.abs(gs:GetGlobalTimeDilation(gm) - v) > 0.01 then gs:SetGlobalTimeDilation(gm, v) end
  end
  local function living(map)
    local t = {}
    for id, p in pairs(S.players) do
      if not S.life.dead[id] and (id == S.my_id or p.state and p.map ~= "" and p.map ~= T.menu_map) then t[#t + 1] = id end
    end
    return t
  end
  local function reset()
    if sped then U.try("sleep", function() local gm = G.gamemode(); if U.valid(gm) then dilate(gm, gm.isSleep and T.sleep_speed or 1) end end) end
    states, mine, told, before, sped, said, free = {}, C.AWAKE, nil, nil, nil, nil, nil
  end
  local function publish() S.broadcast(C.pack(states)) end

  S.add_feature({
    name = "sleep",
    messages = { [C.MSG] = {
      host = function(_, player, data) local s = C.read_mine(data); if s and states[player.id] ~= s then states[player.id] = s; publish() end end,
      client = function(data) states = C.read(data) or states end,
    } },
    on_joined = reset, on_reset = reset, on_leaving = reset,
    on_player_added = function(p) if S.mode == "host" and p.peer then S.send_to(p.peer, C.pack(states)) end end,
    on_player_removed = function(p) states[p.id] = nil; if S.mode == "host" then publish() end end,
    on_update = function(_, map)
      local gm = G.gamemode()
      if map == "" or map == T.menu_map or not U.valid(gm) or not U.valid(gm.saveSlot) then return end
      local who, ss = living(map), gm.saveSlot
      local sleeping = gm.isSleep and not S.life.is_down()
      mine = not sleeping and C.AWAKE or ss.sleep >= T.sleep_enough and C.RESTED or C.ASLEEP
      if mine ~= told then
        told = mine
        if S.mode == "host" then states[S.my_id] = mine; publish() else S.send_host(C.pack_mine(mine)) end
      end
      states[S.my_id] = mine
      local n, all, enough = C.count(who, states)
      if sleeping then
        dilate(gm, all and T.sleep_speed or 1); sped = true
        if #who > 1 then
          if all and enough then free = true end              -- from here on everybody wakes up, not only the first
          if mine == C.RESTED and before and before < T.sleep_enough and not all then S.say("Rested. Waiting for other players to sleep.") end
          local v = ss.sleep
          local to = C.rest(v, before and v - before or 0, T.sleep_speed, all, free, T.sleep_enough)
          if to ~= v then ss.sleep = to end
          before = to
        end
      else
        before, free = nil, nil
        if all and S.keeps(map) then dilate(gm, T.sleep_speed); sped = true          -- the one whose clock counts is dead: the night passes for the living
        elseif sped then dilate(gm, 1); sped = nil end
      end
      -- everybody hears when one more goes to bed
      local now = #who > 1 and n or 0
      if now > (said or 0) then S.say("Players sleeping: " .. now .. "/" .. #who) end
      said = now
    end,
  })
end
