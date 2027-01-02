-- Feature: one weather for everybody. Rain, snow, fog, wind and lightning are decided by chance on every copy, so
-- only the host's dice count: a joined copy stops rolling its own and is kept on the host's weather. The season
-- comes from the computer's calendar and needs no sharing.
local U = require("util")
local P = require("proto")
local Wx = require("weather_core")
local G = require("game")
local T = G.tables

return function(S)
  local M = {}
  local SEND_MS = 1000
  local seq, next_send, last_sent = 0, 0, nil
  local last_seq, saved                 -- joined copy: newest message seen, own chances to give back on leaving

  local function parts()
    local gm = G.gamemode()
    local c = gm and gm.daynightCycle
    if not U.valid(c) then return nil end
    local w = gm.directionalWind
    return c, U.valid(w) and w or nil
  end
  -- The fog bank actors. They are looked for only while there is or should be fog; searching is slow.
  -- A fog bank that has dissolved lingers as an object for a while; it no longer counts.
  local function live(f) return U.valid(f) and f:IsActorTickEnabled() end      -- a destroyed one has stopped ticking
  local fog_list, fog_at, fog_new = {}, -math.huge, true
  local function fogs(c, force)
    local now = U.now_ms()
    -- The search takes 15 to 30 ms, a hitch one would notice. So only when a new bank was reported, or there
    -- should be one and none is known.
    if force or fog_new or #fog_list == 0 and (c.thickFog > 0 or live(c.fogEventObject)) and now - fog_at > 10000 then
      fog_at, fog_list, fog_new = now, {}, false
      for _, f in ipairs(FindAllOf(T.fog_class) or {}) do if live(f) then fog_list[#fog_list + 1] = f end end
    end
    local alive = {}
    for _, f in ipairs(fog_list) do if live(f) then alive[#alive + 1] = f end end
    fog_list = alive
    return alive
  end
  local function vec(l) return { l.X, l.Y, l.Z } end

  function M.read(force)
    local c, wind = parts()
    if not c then return nil end
    local w = { raining = c.isRaining, rain = c.rain, strength = c.rainStrength, lightning = c.rainLightningChance, stop = c.rainDeactivateChance,
      wind_speed = c.rainWindSpeed, snow = c.isSnow, thick = c.thickFog, fogs = {},
      target = wind and vec(wind.windTarget.RelativeLocation) or { 0, 0, 0 }, offset = wind and vec(wind.windOffset.RelativeLocation) or { 0, 0, 0 } }
    for i, f in ipairs(fogs(c, force)) do
      w.fogs[i] = { time = f.Time, alpha = f.Alpha, duration = f.Duration, phase = f.fogPhase, strength = f.Strength, permanent = f.permanent, permafog = f.permafog }
    end
    return w
  end

  local function follow(host)
    local c, wind = parts()
    if not c then return end
    if not saved then saved = { rain = c.rainProbability, fog = c.fogProbability } end
    c.rainProbability, c.fogProbability = 0, 0
    local plan = Wx.plan(host, M.read(#host.fogs > 0 and #fog_list == 0))
    if plan.snow then c.isSnow = host.snow; c:setRainParticles() end
    -- chance 0: this copy neither stops the rain nor throws lightning by itself
    if plan.rain then c:setRainProperties(host.raining, host.strength, 0, 0, host.wind_speed) end
    c.rainLightningChance, c.rainDeactivateChance = 0, 0
    if plan.level then c.rain = plan.level end
    if plan.wind and wind then
      wind.windTarget:K2_SetRelativeLocation({ X = host.target[1], Y = host.target[2], Z = host.target[3] }, false, {}, false)
      wind.windOffset:K2_SetRelativeLocation({ X = host.offset[1], Y = host.offset[2], Z = host.offset[3] }, false, {}, false)
    end
    for _ = 1, plan.add_fog or 0 do c:spawnFog() end
    if plan.drop_fog then
      for i = #fog_list, #fog_list - plan.drop_fog + 1, -1 do local f = fog_list[i]; fog_list[i] = nil; if U.valid(f) then f:K2_DestroyActor() end end
    end
    if plan.add_fog then fogs(c, true) end
    if plan.fog then
      for i, f in ipairs(host.fogs) do
        local a = fog_list[i]
        if U.valid(a) then
          a.Time, a.Alpha, a.Duration, a.fogPhase, a.Strength, a.permanent, a.permafog = f.time, f.alpha, f.duration, f.phase, f.strength, f.permanent, f.permafog
        end
      end
    end
    if #host.fogs == 0 and c.thickFog ~= host.thick then c.thickFog = host.thick end
  end

  local function strike(x, y, z)
    local cls = StaticFindObject(T.lightning_class)
    if not U.valid(cls) then pcall(LoadAsset, T.lightning_class); cls = StaticFindObject(T.lightning_class) end
    if not U.valid(cls) then return end
    local gs = G.gameplay_statics()
    local tr = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = x, Y = y, Z = z }, Scale3D = { X = 1, Y = 1, Z = 1 } }
    local a = gs:BeginDeferredActorSpawnFromClass(G.controller(), cls, tr, 1, nil)
    if U.valid(a) then gs:FinishSpawningActor(a, tr) end
    VotVMPWatch_Take(false)                    -- that was ours, not this copy's own dice
  end

  local function leave()
    local c = saved and parts()
    if c then c.rainProbability, c.fogProbability = saved.rain, saved.fog end
    saved, last_seq, last_sent = nil, nil, nil
    if VotVMPWatch_Set then VotVMPWatch_Set("") end
  end

  local kept
  -- a new keeper of this level's world: whoever has it rolls the dice, everybody else follows
  local function begin(keeper)
    if not (kept and keeper and kept.id ~= S.my_id and keeper.id ~= S.my_id) then leave() end      -- own chances come back
    kept, last_seq, last_sent = keeper, nil, nil
    next_send, fog_list, fog_new = 0, {}, true
    -- a follower's own lightning is removed; on the keeper's copy new fog banks are reported too
    if keeper and VotVMPWatch_Set then VotVMPWatch_Set(T.lightning_class:match("[^%.]+$") .. (keeper.id == S.my_id and "," .. T.fog_class or "")) end
  end

  -- How bright it is and why, in the log every few minutes: rooms were once seen too bright by day, and nobody knows from what.
  local function note_light()
    local gm = G.gamemode()
    local c = U.valid(gm) and gm.daynightCycle
    if not c or not U.valid(c) or not U.valid(c.SkyLight_A) then return end
    local sun, moon = c.light_sun, c.light_moon
    U.log("light: time %.0f sunlight %s sky %.2f sun %.2f%s moon %.2f%s fog %.3f thick %.2f room %.2f/%.2f", c.Day, tostring(c.enableSunlight), c.SkyLight_A.Intensity,
      sun.Intensity, sun.bHiddenInGame and " hidden" or "", moon.Intensity, moon.bHiddenInGame and " hidden" or "", c.ExponentialHeightFog.FogDensity, c.thickFog, c.LC_int_amb, c.LC_int_amb_a)
  end

  S.add_feature({
    name = "weather",
    messages = {
      [Wx.WEATHER] = { world = true, client = function(data)
        local n, w = Wx.read(data)
        if not n or (last_seq and ((n - last_seq) & 0xFFFFFFFF) >= 0x80000000) then return end       -- damaged, or older
        last_seq = n
        if kept and G.local_player() then U.try("weather", follow, w) end
      end },
      [Wx.STRIKE] = { world = true, client = function(data)
        local kind, x, y, z = Wx.read_strike(data)
        if kind and kept and G.local_player() then U.try("lightning", strike, x, y, z) end
      end },
    },
    on_joined = function()
      seq, next_send, last_sent, last_seq, saved, fog_list = 0, 0, nil, nil, nil, {}
      fog_new, kept = true, nil
    end,
    on_player_added = function() next_send = 0 end,
    on_player_map = function() next_send = 0 end,
    on_leaving = function() kept = nil; leave() end,
    on_reset = function() kept = nil; leave() end,
    on_update = function(now, map)
      if now - (M.noted or 0) > 180000 then M.noted = now; U.try("light", note_light) end
      if S.keeper(map) ~= kept then begin(S.keeper(map)) end
      if not kept then return end
      if kept.id ~= S.my_id then
        if VotVMPWatch_Take then VotVMPWatch_Take(true) end        -- lightning of this copy's own making is not shown
        return
      end
      if not VotVMPWatch_Take or map == "" or map == T.menu_map then return end
      local s, pos = VotVMPWatch_Take(false), 1
      while pos <= #s do
        local kind, x, y, z
        kind, x, y, z, pos = string.unpack("<Bfff", s, pos)
        if kind == 1 then S.to_level(Wx.strike(kind, x, y, z)) else fog_new = true end
      end
      if now < next_send and now - (M.looked or 0) < 200 then return end
      M.looked = now
      if S.player_count() < 2 then return end
      local w = M.read()
      if not w then return end
      local news = Wx.changed(last_sent, w)
      if not news and now < next_send then return end
      local first = next_send == 0
      next_send, last_sent, seq = now + SEND_MS, w, (seq + 1) & 0xFFFFFFFF
      S.to_level(Wx.write(seq, w), nil, P.CH_STATE, news or first)
    end,
  })
  return M
end
