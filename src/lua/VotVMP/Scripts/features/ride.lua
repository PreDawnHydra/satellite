-- Feature: sitting and vehicles. A vehicle moves like every other object (whoever drives it holds it, objects.lua);
-- here is what comes on top: the others see its driver sitting on it, and its lights, engine, fuel, tires and parts
-- are the same for all.
local U = require("util")
local G = require("game")
local R = require("ride_proto")
local Puppets = require("puppets")
local T = G.tables

return function(S)
  if not VotVMPValue_Get then return nil end
  local M = { seats = {} }                 -- player number -> seat
  local LOOK_MS, RIG_MS, REACH = 200, 300, 1500
  local next_look, next_rig, last_seat = 0, 0, nil
  local step, after, allowed = {}, {}, {}
  for _, f in ipairs(T.vehicle_fields) do step[f[1]], after[f[1]], allowed[f[1]] = f.step, f.call, true end
  allowed.wheels, step.wheels = true, 3      -- not a field: where its wheels are on their springs, seen from the body
  local told = {}                          -- object id -> { field = what everybody knows }
  local function core() return S.objects and S.objects.core end

  -- the object of a vehicle or chair, as the object layer knows it
  local function object_of(a)
    local c = core()
    local h = c and U.valid(a) and VotVMPObj_FromAddress(a:GetAddress()) or 0
    return h ~= 0 and c.by_h[h] or nil
  end
  local actors = {}                        -- object id -> actor
  local function actor_of(id)
    local c, a = core(), actors[id]
    local o = c and c.by_id[id]
    if not o or not o.h then actors[id] = nil; return nil end
    if U.valid(a) and VotVMPObj_FromAddress(a:GetAddress()) == o.h then return a end
    for _, x in ipairs(FindAllOf(o.class:match("[^%.]+$")) or {}) do
      if U.valid(x) and VotVMPObj_FromAddress(x:GetAddress()) == o.h then actors[id] = x; return x end
    end
  end

  -------------------------------------------------------------------------------------------------------------
  -- Who sits where

  local stood
  local function my_seat()
    local p = G.local_player()
    if not p or p.isRagdoll then return { kind = 0, object = 0, x = 0, y = 0, z = 0, yaw = 0 } end
    local on = p[T.riding_field]
    if U.valid(on) then
      local o = object_of(on)
      if o then
        local r = p.RootComponent.RelativeLocation          -- it hangs on the vehicle: this is the place on it
        return { kind = 1, object = o.id, x = r.X, y = r.Y, z = r.Z, yaw = p.RootComponent.RelativeRotation.Yaw }
      end
    end
    if U.valid(p.sittingOn) then return { kind = 2, object = 0, x = 0, y = 0, z = stood or p:K2_GetActorLocation().Z - 125, yaw = p:K2_GetActorRotation().Yaw } end
    stood = p:K2_GetActorLocation().Z - p.CapsuleComponent:GetScaledCapsuleHalfHeight()       -- the floor in front of the seat, should they sit down next
    return { kind = 0, object = 0, x = 0, y = 0, z = 0, yaw = 0 }
  end
  local function same(a, b)
    return a and a.kind == b.kind and a.object == b.object and math.abs(a.x - b.x) + math.abs(a.y - b.y) + math.abs(a.z - b.z) < 5 and math.abs(a.yaw - b.yaw) < 5
  end

  local function place(p, seat, vehicle)
    p.seat_yaw = seat and seat.kind == 2 and seat.yaw or nil
    local sits = seat and seat.kind ~= 0
    if sits ~= (p.sits or false) then
      p.sits = sits
      Puppets.sit(p, sits or false)
    end
    p.floor = seat and seat.kind == 2 and seat.z or nil
    local on = vehicle or seat and seat.kind == 1 and actor_of(seat.object)
    if on then
      if p.riding ~= seat then
        p.riding = seat
        p.actor.CapsuleComponent:SetCollisionEnabled(0)          -- the body must not push the vehicle it sits on
        p.actor:K2_AttachToActor(on, FName("None"), 2, 2, 1, false)
        local at = T.sit_place                                    -- where the game itself puts a figure in this pose
        p.actor:K2_SetActorRelativeLocation({ X = at[1], Y = at[2], Z = at[3] }, false, {}, true)
        p.actor:K2_SetActorRelativeRotation({ Pitch = 0, Yaw = 0, Roll = 0 }, false, {}, true)
      end
      -- the bar turns with the steering
      local now = U.now_ms()
      if now - (p.held_bar or 0) > 30 then p.held_bar = now; Puppets.hold_bar(p, on[T.handlebar]) end
    elseif p.riding then
      p.riding = nil
      p.actor:K2_DetachFromActor(1, 1, 1)
      p.actor:K2_SetActorRotation({ Pitch = 0, Yaw = 0, Roll = 0 }, true)
      p.actor.CapsuleComponent:SetCollisionEnabled(p.lying and 0 or 1)
    end
  end

  -- The own body in third person view.
  local mine = {}
  function M.place_me(body, p)
    local on = p[T.riding_field]
    on = U.valid(on) and on or nil
    local kind = on and 1 or U.valid(p.sittingOn) and 2 or 0
    if mine.kind ~= kind or mine.at ~= (on and on:GetAddress()) then mine = { kind = kind, at = on and on:GetAddress() } end
    mine.yaw = kind == 2 and p:K2_GetActorRotation().Yaw or nil
    if kind == 0 then body.stood = p:K2_GetActorLocation().Z - p.CapsuleComponent:GetScaledCapsuleHalfHeight() end
    mine.z = body.stood or p:K2_GetActorLocation().Z - 125
    place(body, mine, on)
  end

  -------------------------------------------------------------------------------------------------------------
  -- How the vehicle is doing

  local function read(a)
    local f, at = {}, a:GetAddress()
    f.wheels = VotVMPObj_Limbs(VotVMPObj_FromAddress(at))
    for name in pairs(allowed) do
      local kind, v = VotVMPValue_Get(at, name)
      if kind then f[name] = kind == "list" and v:gsub("\31", ";") or v end
    end
    return f
  end
  local waiting = {}
  local function write(id, fields)
    local a = actor_of(id)
    told[id] = told[id] or {}
    for k, v in pairs(fields) do told[id][k] = v end
    if not a then waiting[id] = true return end           -- not found here yet: put in place as soon as it is
    local at, calls = a:GetAddress(), {}
    for k, v in pairs(fields) do if k ~= "wheels" then
      local text = v:gsub(";", "\31")
      VotVMPValue_Set(at, k, text, #text)
      if after[k] then calls[after[k]] = true end
    end end
    for fn in pairs(calls) do U.try("vehicle " .. fn, function() a[fn](a) end) end
    if fields.wheels or (next(calls) and told[id].wheels) then        -- some of those calls put them back to where they are made
      local o = core().by_id[id]
      VotVMPObj_Limbs(o.h, told[id].wheels, o.mode ~= "mine")
    end
  end
  local function vehicles_near()
    local c, me, t = core(), G.my_place(), {}
    if not c or not me then return t end
    for id in pairs(M.known or {}) do
      local o = c.by_id[id]
      local at = o and (o.cur or o.pose)
      if at and (at[1] - me[1]) ^ 2 + (at[2] - me[2]) ^ 2 < REACH ^ 2 then t[#t + 1] = id end
    end
    return t
  end
  local function find_vehicles()
    M.known = {}
    local c = core()
    if not c then return end
    for id, o in pairs(c.by_id) do for _, p in ipairs(T.vehicle_classes) do if o.class:find(p) then M.known[id] = true end end end
  end
  local function send_rig(id, fields, except)
    local d = R.rig(id, fields)
    if S.objects.host then S.to_level(d, except) else S.to_keeper(d) end
  end
  -- Damage and wear happen where the vehicle is really moving. A copy that is only shown it bumps along too, and would
  -- break tires nobody else broke: what is different there is put back.
  local worn = {}
  for _, k in ipairs(T.vehicle_wear) do worn[k] = true end
  local function put_back(id, now, only_wear)
    local wrong = {}
    for k, v in pairs(told[id] or {}) do if (worn[k] or not only_wear) and now[k] and R.news(v, now[k], step[k]) then wrong[k] = v; now[k] = v end end
    if next(wrong) then write(id, wrong) end
  end
  local far_i
  local function look_at_far()                 -- one now and then
    far_i = next(M.known or {}, M.known and M.known[far_i] and far_i or nil)
    local a = far_i and not S.objects.host and told[far_i] and actor_of(far_i)
    if not a then return end
    for _, id in ipairs(vehicles_near()) do if id == far_i then return end end
    put_back(far_i, read(a))
  end
  local function look_at_rigs()
    for id in pairs(waiting) do local a = actor_of(id); if a then waiting[id] = nil; put_back(id, read(a)) end end
    U.try("far vehicle", look_at_far)
    for _, id in ipairs(vehicles_near()) do
      local a = actor_of(id)
      if a then
        local now, before, news = read(a), told[id], {}
        local o = core().by_id[id]
        if before and o and o.mode == "follow" then put_back(id, now, true) end
        -- the wheels are where they are for whoever moves it, or for the host while nobody does
        if before and o and before.wheels and now.wheels and o.mode ~= "mine" and not (S.objects.host and o.mode == "rest") then
          if o.mode == "rest" and R.news(before.wheels, now.wheels, step.wheels) then write(id, { wheels = before.wheels }) end
          now.wheels = before.wheels
        end
        if not before then told[id] = now
        else
          for k, v in pairs(now) do if R.news(before[k], v, step[k]) then news[k] = v; before[k] = v end end
          if next(news) then send_rig(id, news) end
        end
      end
    end
  end

  local numbers                            -- the object layer's list these numbers belong to
  local function forget() numbers, M.seats, M.known, told, actors, last_seat, waiting = nil, {}, nil, {}, {}, nil, {} end
  local swept = 0
  -- Vehicles as they are now, for somebody who just arrived in this world.
  local function tell_all(p)
    if not core() or not S.objects.host or not S.keeps(p.map) then return end
    if not M.known then find_vehicles() end
    for id in pairs(M.known) do local a = actor_of(id); if a then S.to_player(p.id, R.rig(id, read(a))) end end
  end
  S.add_feature({
    name = "ride",
    messages = {
      [R.SEAT] = {
        host = function(peer, player, data)
          local _, s = R.read_seat(data)
          if s then M.seats[player.id] = s; S.broadcast(R.seat(player.id, s), peer) end
        end,
        client = function(data) local id, s = R.read_seat(data); if s and id ~= S.my_id then M.seats[id] = s end end,
      },
      [R.RIG] = {
        world = true,
        host = function(_, player, data) local id, f = R.read_rig(data, allowed); if f then write(id, f); S.to_level(data, player.id) end end,
        client = function(data) local id, f = R.read_rig(data, allowed); if f then write(id, f) end end,
      },
    },
    on_joined = forget, on_reset = forget,
    on_keeper = function(map) if map == G.map_name() then local seats = M.seats; forget(); M.seats = seats end end,      -- things have new numbers now
    on_player_added = function(p)
      if p.peer then for id, s in pairs(M.seats) do S.send_to(p.peer, R.seat(id, s)) end end
      tell_all(p)
    end,
    on_player_removed = function(p) M.seats[p.id] = nil end,
    on_player_map = tell_all,
    on_update = function(now, map)
      if numbers and numbers ~= core() then local seats = M.seats; forget(); M.seats = seats end
      if map == "" or map == T.menu_map or not core() then return end
      numbers = core()
      if now >= next_look then
        next_look = now + LOOK_MS
        local s = my_seat()
        if not same(last_seat, s) then
          last_seat = s
          local id = S.my_id
          M.seats[id] = s
          if S.mode == "host" then S.broadcast(R.seat(id, s)) else S.send_host(R.seat(id, s)) end
        end
      end
      if now - swept > 10000 or not M.known then swept = now; find_vehicles() end
      if now >= next_rig then next_rig = now + RIG_MS; U.try("vehicles", look_at_rigs) end
      for id, p in pairs(Puppets.list) do
        if U.valid(p.actor) then
          if p.seated_actor ~= p.actor then p.seated_actor, p.riding, p.sits = p.actor, nil, nil end
          U.try("seat", place, p, M.seats[id])
        end
      end
    end,
  })
  return M
end
