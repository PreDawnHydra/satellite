-- Feature: creatures and events. The world's own chances (what turns up, when, which event of the day) are rolled
-- on the copy of the level's keeper only (keepers.lua); whoever is picked by lot, host or not, is the one a creature or event is after, and that
-- player's game runs it. Everybody else sees the same thing through husks (stage.cpp, stage_core.lua).
local U = require("util")
local P = require("proto")
local St = require("stage_core")
local G = require("game")
local T = G.tables
local Puppets = require("puppets")
local Aware = require("sync_tables.a09n_aware")

return function(S)
  if not VotVMPStage_On then return nil end
  local M = { core = nil }
  local ASK_AGAIN_MS = 5000
  local US, RS = "\31", "\30"
  local loaded = {}
  local map_of_core, asked_at, ready, eventer, eventer_at, keeping
  local function matches(class, list) for _, p in ipairs(list) do if class:find(p) then return true end end return false end
  local function short(class) return class:match("[^%.]+$") or class end

  -------------------------------------------------------------------------------------------------------------
  -- The game, as the logic sees it

  local W = {}
  local function ready_class(class)
    if loaded[class] == nil then
      local c = StaticFindObject(class)
      if not U.valid(c) then pcall(LoadAsset, class); c = StaticFindObject(class) end
      loaded[class] = U.valid(c)
    end
    return loaded[class]
  end
  local function spawn(class, mode, p, bytes, scale)
    local s = scale or { 1, 1, 1 }
    if not ready_class(class) then U.log("stage: this copy has no %s", class); return nil end
    local h = VotVMPStage_Spawn(class, mode, p[1], p[2], p[3], p[4], p[5], p[6], bytes, #bytes, s[1], s[2], s[3])
    return h ~= 0 and h or nil
  end
  function W.spawn(class, husk, p, bytes, scale) return spawn(class, husk and 1 or 0, p, bytes, scale) end
  function W.echo(class, p, bytes, scale) if matches(short(class), T.stage_echo) then spawn(class, 2, p, bytes, scale) end end
  local function lives(class) for _, c in ipairs(T.stage_living) do if short(class) == c or short(class):find("^" .. c:sub(1, -3)) then return true end end return false end
  function W.record(h) local o = M.core and M.core.by_h[h]; return o and lives(o.class) and VotVMPStage_Record(h) or nil end
  function W.restore(h, text) VotVMPStage_Restore(h, text) end
  function W.scale(h) local s = { VotVMPStage_Scale(h) }; return #s == 3 and s or nil end
  local standing                          -- what stood in the level when this copy arrived: { h, class, name }
  function W.find(class, name, p)
    local best, near
    for i, s in ipairs(standing or {}) do
      if s.class == class and not s.taken then
        if s.name == name then best = i; break end
        local q = W.pose(s.h)
        local d = q and (q[1] - p[1]) ^ 2 + (q[2] - p[2]) ^ 2 + (q[3] - p[3]) ^ 2
        -- made while loading: numbered differently on each copy
        if d and name:find("_C_%d+$") and s.name:find("_C_%d+$") and (not near or d < near) then best, near = i, d end
      end
    end
    if best then standing[best].taken = true; return standing[best].h end
    if name:find("^key ") then return nil end                  -- a saved creature this copy does not have: made anew
    local a = StaticFindObject(M.level_path .. name)           -- any other actor of the level
    if U.valid(a) then return VotVMPStage_Add(a:GetAddress()) end
    return nil
  end
  function W.husk(h, on) VotVMPStage_Husk(h, on) end
  function W.destroy(h) VotVMPStage_Destroy(h) end
  function W.pose(h)
    local p = { VotVMPStage_Pose(h) }
    return #p == 9 and p or nil
  end
  function W.set_pose(h, p) VotVMPStage_SetPose(h, table.unpack(p, 1, 9)) end
  function W.export(h, full) return VotVMPStage_Export(h, full) end
  function W.apply(h, bytes)
    -- what it wears or plays may not be loaded on this copy yet
    for path in bytes:gmatch("/Game/[%w_/%-%.]+") do
      if loaded[path] == nil and not path:find("^/Game/maps/") then
        loaded[path] = true
        if not U.valid(StaticFindObject(path)) then pcall(LoadAsset, path) end
      end
    end
    VotVMPStage_Apply(h, bytes, #bytes, true)
  end
  function W.call(h, fn, params, visitor) VotVMPStage_Call(h, fn, params, visitor == true) end
  function W.set_flag(h, name, on) for _, names in pairs(T.stage_told) do for _, n in ipairs(names) do if n == name then VotVMPStage_SetFlag(h, name, on) end end end end

  -------------------------------------------------------------------------------------------------------------
  -- Sounds and flashes made by what this copy runs, for the others

  local assets, missing = {}, {}
  local function asset(path)
    if not path:match("^/%a+/[%w_/%-%.]+$") or missing[path] then return nil end
    if U.valid(assets[path]) then return assets[path] end          -- searching takes 9 ms, too long for every shot
    local a = StaticFindObject(path)
    if not U.valid(a) then pcall(LoadAsset, path); a = StaticFindObject(path) end
    if not U.valid(a) then missing[path] = true; return nil end
    assets[path] = a
    return a
  end
  local function play(d)
    local ok, _, kind, x, y, z, a, b, c, volume, pitch, path, far = pcall(string.unpack, "<BBffffffffs2s2", d)
    local what = ok and asset(path)
    if not what then return end
    if kind >= 4 then                                           -- of a thing another player uses; often this copy's own makes it too
      local was = VotVMPStage_Heard(path, x, y, z, kind == 5)
      if M.trace_sounds then U.log("sound: told of %s late %s, %s", path, kind == 5, was and "made here already" or "played") end
      if was then return end
      kind = 1
    end
    local gs, pc = G.gameplay_statics(), G.controller()
    local l, r = { X = x, Y = y, Z = z }, { Pitch = a, Yaw = b, Roll = c }
    if kind == 1 then gs:PlaySoundAtLocation(pc, what, l, r, volume, pitch, 0, far ~= "" and asset(far) or nil, nil, nil)
    elseif kind == 2 then gs:PlaySound2D(pc, what, volume, pitch, 0, nil, nil, true)
    elseif kind == 3 then gs:SpawnEmitterAtLocation(pc, what, l, r, { X = 1, Y = 1, Z = 1 }, true, 0, true) end
  end

  -------------------------------------------------------------------------------------------------------------
  -- News from the native side

  local function living()
    local t = {}
    for id, p in pairs(S.players) do
      if p.map == map_of_core and not (S.life and S.life.dead[id]) then t[#t + 1] = id end
    end
    table.sort(t)
    return t
  end

  -- Where a player stands, for creatures looking for one.
  local function place(id)
    if id == S.my_id then return W.my_place() end
    local s = S.players[id] and S.players[id].state
    return s and { s.x, s.y, s.z } or nil
  end
  function W.my_place() return G.my_place() end
  local function loyal(class) return matches(short(class), T.stage_loyal) end

  -- Host: the figures of all the living, for what makes things turn up near a player. The host is one among them.
  local function crowd()
    local t, me = {}, G.local_player()
    for _, id in ipairs(living()) do
      local q = Puppets.list[id]
      if id ~= S.my_id and q and U.valid(q.actor) then t[#t + 1] = q.actor:GetAddress() end
    end
    VotVMPStage_Crowd(me and not S.life.dead[S.my_id] and me:GetAddress() or 0, table.unpack(t))
  end

  local function run_event(params)
    if not eventer then return end
    VotVMPStage_Bypass(true)
    local ok, err = pcall(VotVMPStage_Call, eventer, "runEvent", params)
    VotVMPStage_Bypass(false)
    if not ok then U.log("event failed: %s", tostring(err)) end
  end
  function M.run_event(name) run_event("Event=" .. name .. RS) end       -- for tests

  local handle = {}
  local host_only = {}
  for _, c in ipairs(T.stage_host_only) do host_only[c] = true end
  function handle.new(now, h, class, maker, by_player, pawn, aware, parent, _, _, made_together)
    h = tonumber(h)
    if not VotVMPStage_Pose(h) then return end                    -- gone already
    if matches(short(class), T.stage_never) then return end
    parent = made_together or M.core.by_h[tonumber(parent)]
    if parent and parent.owner ~= S.my_id then VotVMPStage_Destroy(h) return end       -- its maker was given to somebody whose game makes another
    if M.trace then U.log("stage: %s made by %s (player %s, parent %s)", short(class), maker, by_player, parent and parent.id or "-") end
    local lot = by_player == "0" and (maker == T.event_class or host_only[maker] or not parent and (pawn == "1" or aware == "1"))
    return M.core:appeared(h, class, "", matches(short(class), T.stage_echo) and St.ECHO or St.MADE, pawn == "1", lot, now, not lot and parent or nil)
  end
  function handle.start(now, h, class, name, aware, params)
    h = tonumber(h)
    local o = M.core:appeared(h, class, name, St.STANDING, false, params ~= "-", now)
    if not o then return end
    o.release = true
    if params == "-" then return end
    -- part of an event: it starts at the player picked
    if o.owner == S.my_id then
      VotVMPStage_Bypass(true); U.try("start", VotVMPStage_Call, h, "runTrigger", params); VotVMPStage_Bypass(false)
    else M.core.send(o.owner, St.call_message(o.id, o.owner, "runTrigger", params), true) end
  end
  function handle.cue(_, kind, path, x, y, z, a, b, c, volume, pitch, far)
    local d = string.pack("<BBffffffffs2s2", St.CUE, tonumber(kind), tonumber(x), tonumber(y), tonumber(z), tonumber(a), tonumber(b), tonumber(c), tonumber(volume), tonumber(pitch), path, far)
    if keeping then S.to_level(d) else S.to_keeper(d) end
  end
  -- A thing in the world that this copy's player uses made a sound.
  function handle.sound(_, late, path, x, y, z, volume, pitch, far)
    if M.trace_sounds then U.log("sound: %s late %s at %s %s %s", path, late, x, y, z) end
    far = far ~= "-" and far or T.near_falloff
    handle.cue(nil, late == "1" and 5 or 4, path, x, y, z, 0, 0, 0, volume, pitch, far)
  end
  -- A sound that is part of something was started or stopped here.
  function handle.part(_, h, which, name, value)
    local o = M.core.by_h[tonumber(h)]
    if tonumber(h) ~= 0 and not o then return end
    local d = string.pack("<BI4Bs2f", St.PART, o and o.id or 0, tonumber(which), name, tonumber(value))
    if keeping then S.to_level(d) else S.to_keeper(d) end
  end
  local function play_part(d)
    local ok, _, id, which, name, value = pcall(string.unpack, "<BI4Bs2f", d)
    local o = ok and id ~= 0 and M.core.items[id]
    if not ok or value ~= value or id ~= 0 and not (o and o.h and o.owner ~= S.my_id) then return end
    VotVMPStage_Part(o and o.h or 0, which, name, value)
  end
  -- What this player holds, pushes or has thrown: its knocks and creaks are theirs, for as long as it moves.
  local busy_at = 0
  local function keep_busy()
    local objs, me = S.objects and S.objects.core, G.local_player()
    if not objs or not me then return end
    local n, address = 0, me:GetAddress()
    for _, o in pairs(objs.active) do
      if o.mode == "mine" and o.h then
        local a = VotVMPObj_Address(o.h)
        if a then VotVMPStage_Sounding(a, address, 900); n = n + 1 end
        if n >= 16 then break end
      end
    end
  end
  -- Switches others may turn on something this copy only shows (T.stage_told): tell its owner.
  local told_at, telling = 0, {}
  local function tell_switches(now)
    if now - told_at < 250 then return end
    told_at = now
    for _, o in pairs(M.core.items) do
      for _, name in ipairs(o.h and o.owner ~= S.my_id and T.stage_told[short(o.class)] or {}) do
        local here, there = VotVMPStage_Flag(o.h, name)
        local key = o.id .. name
        if here == there then telling[key] = nil
        elseif not telling[key] then telling[key] = now; M.core:touched(o.h, "set " .. name, here and "1" or "0", now)
        elseif now - telling[key] > 3000 then VotVMPStage_SetFlag(o.h, name, there); telling[key] = nil end       -- it was not taken up
      end
    end
  end
  function handle.loop(_, class, fn) U.log("stage: %s kept calling %s and was cut short", class, fn) end
  function handle.out(_, class) if S.life then S.life.strike(short(class)) end end
  function handle.gone(_, h) M.core:gone(tonumber(h)) end
  function handle.call(now, h, fn, params) M.core:touched(tonumber(h), fn, params, now) end
  function handle.take(_, fn, params) if fn == "dishesStop" then return S.desk.dishes_stopped() end if keeping and fn == "runEvent" then run_event(params) end end        -- a joined copy's own calendar is not followed

  local function news(now)
    local lines, maker_line, done = {}, {}, {}
    for line in VotVMPStage_News():gmatch("[^\n]+") do
      local f = {}
      for part in line:gmatch("([^" .. US .. "]*)" .. US) do f[#f + 1] = part end
      lines[#lines + 1] = f
      if f[1] == "new" then maker_line[f[10]] = f end
    end
    -- What something makes while it is itself being made is reported before it: take the maker first.
    local function take(f)
      if done[f] ~= nil then return done[f] end
      done[f] = false
      local fn = handle[f[1]]
      if not fn then return false end
      if f[1] ~= "new" then U.try("stage " .. f[1], fn, now, table.unpack(f, 2)); return false end
      local before = maker_line[f[9]] and take(maker_line[f[9]]) or nil
      done[f] = U.try("stage new", fn, now, f[2], f[3], f[4], f[5], f[6], f[7], f[8], f[9], f[10], before) or false
      return done[f]
    end
    for _, f in ipairs(lines) do take(f) end
  end

  -------------------------------------------------------------------------------------------------------------
  -- Session

  local function stop()
    if M.core and not keeping then
      -- back to an ordinary game: what stood in the level acts by itself again, borrowed bodies go
      for _, o in pairs(M.core.items) do if o.h and o.owner ~= S.my_id then
        if o.kind == St.STANDING then VotVMPStage_Husk(o.h, false) else VotVMPStage_Destroy(o.h) end
      end end
    end
    M.core, map_of_core, standing, eventer, keeping, M.out = nil, nil, nil, nil, nil, nil
    VotVMPStage_KeepPlaying(false)
    VotVMPStage_On(false, "", "", false)
  end

  local function send(to, data, reliable, except)
    local channel = reliable and P.CH_CONTROL or P.CH_STATE
    if not keeping then return S.to_keeper(data, channel, reliable) end
    if to == "all" then S.to_level(data, except, channel, reliable)
    elseif to == S.my_id then M.core:receive(S.my_id, data, U.now_ms())
    else S.to_player(to, data, channel, reliable) end
  end

  local watched = false
  -- What only the keeper's copy does by itself: the calendar, new signals, what the clock sets off.
  local function take_over_functions(host)
    if not VotVMPStage_Take(T.event_function) then U.log("stage: no events in this level") end
    if S.desk and not VotVMPStage_Take(T.dishes_function) then U.log("stage: %s not found", T.dishes_function) end
    if not host then
      for _, fn in ipairs({ T.hourly_function, T.sky_function }) do if not VotVMPStage_Take(fn) then U.log("stage: %s not found", fn) end end
    else VotVMPStage_Lookers(table.concat(T.stage_lookers_near, ","), table.concat(T.stage_lookers_lot, ",")) end
  end
  -- The keeper left and this copy is the next one: what stands and walks here goes on, with the same numbers.
  local function promote(before)
    keeping, M.core.host = true, true
    VotVMPStage_Role(true, "")
    take_over_functions(true)
    local n = M.core.count
    if before and before ~= S.my_id then M.core:player_out(before, true) end
    U.log("stage: taken over, %d of %d go on", M.core.count, n)
  end

  local function start(now, map)
    if not watched and VotVMPStage_Watchdog and require("dev").enabled then watched = true; VotVMPStage_Watchdog(U.mod_dir .. "stuck.txt") end
    local host = S.keeps(map)
    keeping = host
    local gm = G.gamemode()
    VotVMPStage_On(true, host and "" or table.concat(T.stage_host_only, ","), table.concat(Aware, ","), host)
    VotVMPStage_WorldSounds(true, table.concat(T.use_functions, ","))
    map_of_core, asked_at, ready = map, now, host
    VotVMPStage_KeepPlaying(true)
    VotVMPStage_OwnUse(T.stage_own_use)
    M.level_path = gm:GetFullName():match("%S+$"):match("^(.*[%.:])[^%.:]+$")
    M.core = St.new({ host = host, me = S.my_id, world = W, send = send, living = living, place = place, loyal = loyal, device = function(class) return matches(short(class), T.stage_devices) end, log = U.log, serial = math.random(0, 0xFFFFFF) })
    take_over_functions(host)
    if U.valid(gm.eventer) then eventer = VotVMPStage_Add(gm.eventer:GetAddress()) end
    standing = {}
    local listed = {}
    for h, class, name in VotVMPStage_Standing():gmatch("(%d+)" .. US .. "([^" .. US .. "]*)" .. US .. "([^\n]*)\n") do
      standing[#standing + 1] = { h = tonumber(h), class = class, name = name }
      listed[tonumber(h)] = true
    end
    local function key_of(a) local ok, k = pcall(function() return a.key:ToString() end); return ok and k ~= "" and k ~= "None" and "key " .. k or nil end
    for _, class in ipairs(T.stage_living) do
      for _, a in ipairs(FindAllOf(class) or {}) do
        local key = U.valid(a) and a:GetFullName():find(M.level_path, 1, true) and key_of(a)
        if key then
          local h = VotVMPStage_Add(a:GetAddress())
          if listed[h] then for _, s in ipairs(standing) do if s.h == h then s.name, s.pawn = key, true end end
          else listed[h] = true; standing[#standing + 1] = { h = h, class = a:GetClass():GetFullName():match("%S+$"), name = key, pawn = true } end
        end
      end
    end
    for _, class in ipairs(T.stage_standing) do
      for _, a in ipairs(FindAllOf(class) or {}) do
        if U.valid(a) and a:GetFullName():find(M.level_path, 1, true) then
          local h = VotVMPStage_Add(a:GetAddress())
          if not listed[h] then standing[#standing + 1] = { h = h, class = a:GetClass():GetFullName():match("%S+$"), name = a:GetFName():ToString(), keep = true } end
        end
      end
    end
    if host then
      for _, s in ipairs(standing) do M.core:appeared(s.h, s.class, s.name, St.STANDING, not s.keep, false, now) end
      U.log("stage: %d standing", #standing)
    else S.to_keeper(string.char(St.READY)) end
  end

  local messages = {}
  for _, kind in ipairs({ St.NEW, St.GONE, St.STATE, St.POSE, St.OWNER, St.CALL }) do
    messages[kind] = {
      world = true,
      host = function(_, player, data) if M.core then M.core:receive(player.id, data, U.now_ms()) end end,
      client = function(data) if M.core then M.core:receive(nil, data, U.now_ms()) end end,
    }
  end
  messages[St.READY] = {
    world = true,
    host = function(_, player) if M.core then M.core:tell(player.id) end end,
    client = function()
      if not M.core or ready then return end
      ready = true
      -- creatures this copy made while loading that the host knows nothing about
      local extra, names = 0, {}
      for _, s in ipairs(standing) do if not s.taken and not s.keep then extra = extra + 1; names[#names + 1] = short(s.class); VotVMPStage_Destroy(s.h) end end
      U.log("stage: %d in the world, %d of this copy's own removed (%s)", M.core.count, extra, table.concat(names, " "))
    end,
  }
  messages[St.CUE] = {
    world = true,
    host = function(_, player, data) if M.core and #data < 1200 then S.to_level(data, player.id); U.try("cue", play, data) end end,
    client = function(data) if M.core then U.try("cue", play, data) end end,
  }

  messages[St.PART] = {
    world = true,
    host = function(_, player, data) if M.core and #data < 600 then S.to_level(data, player.id); U.try("part", play_part, data) end end,
    client = function(data) if M.core then U.try("part", play_part, data) end end,
  }

  S.add_feature({
    name = "stage",
    messages = messages,
    on_keeper = function(map, k)
      if not M.core or map ~= map_of_core then return end
      local before = M.kept
      M.kept = k
      if not k or not ready or keeping then return stop() end
      if k.id == S.my_id then if G.local_player() then promote(before and before.id) else stop() end end
    end,
    on_player_removed = function(p) if M.core and keeping and G.map_name() == map_of_core and G.local_player() then M.core:player_out(p.id, true) end end,
    on_player_map = function(p) if M.core and keeping and p.map ~= map_of_core then M.core:player_out(p.id, true) end end,
    on_leaving = stop,
    on_reset = stop,
    on_update = function(now, map)
      if M.core and (map ~= map_of_core or not S.keeper(map)) then stop() end
      if not G.local_player() or map == T.menu_map or map == "" then return end
      if not M.core then M.kept = S.keeper(map); if M.kept then start(now, map) end return end
      if not ready and now - asked_at > ASK_AGAIN_MS then asked_at = now; S.to_keeper(string.char(St.READY)) end
      news(now)
      if keeping and S.life then
        for id in pairs(S.life.dead) do
          if not M.out or not M.out[id] then M.core:player_out(id, false) end
        end
        M.out = S.life.dead
      end
      if keeping then crowd() end
      M.core:update(now)
      tell_switches(now)
      if now - busy_at > 400 then busy_at = now; keep_busy() end
    end,
  })
  return M
end
