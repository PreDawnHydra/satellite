-- Feature: voice chat. The microphone, the codec, the mixing and the sound of walls and rooms are native (voice_*.hpp,
-- voice.cpp). Here: who hears whom, where everybody's head is, the push-to-talk key and the signs that somebody talks.
-- The host passes voices on and never listens in on what it may not hear itself.
local U = require("util")
local C = require("config")
local P = require("proto")
local G = require("game")
local V = require("voice_core")
local Chat = require("chat")
local Puppets = require("puppets")
local T = G.tables

return function(S)
  local M = { cost = 0, rays = 0 }
  if not VotVMPVoice_Set then U.log("voice: not in this native core"); return M end
  local MODES = { off = 0, push = 1, open = 2 }
  local OWN = { off = 0, soft = 0.6, normal = 1.2, strong = 2.4 }
  local own_told                         -- how much of the own voice's echo the native part was told
  local volumes, lines = {}, {}          -- by name; host: how much each player sent lately
  local key, key_was, key_on = 66, false, false
  local last_frame, saved_at = 0, 0
  local shown, sign_was = {}, nil        -- name plates that show somebody talking
  local talking = false
  local snow_at = -5000
  local device_state = nil               -- what the log was told of the devices

  -------------------------------------------------------------------------------------------------------------
  -- Settings (voice_page.lua changes them)

  function M.apply()
    VotVMPVoice_Set("mode", MODES[C.get("voice_mode")] or 2)
    VotVMPVoice_Set("sensitivity", C.num("voice_sensitivity") / 10)
    VotVMPVoice_Set("clean", C.get("voice_clean") == "off" and 0 or 1)
    own_told = nil
    VotVMPVoice_Set("boost", C.num("voice_boost") / 100)
    VotVMPVoice_Set("volume", C.num("voice_volume") / 100)
    VotVMPVoice_Choose(true, C.get("voice_mic")); VotVMPVoice_Choose(false, C.get("voice_speakers"))
    key = math.floor(C.num("voice_key"))
    volumes = V.read_volumes(C.get("voice_players"))
  end
  function M.volume(name) return volumes[name] or 100 end
  function M.set_volume(name, v) volumes[name] = v; C.set("voice_players", V.write_volumes(volumes)) end
  function M.talking() return talking end

  local function remember_usual()          -- how loud this player usually talks, so that the next time starts right
    local _, _, _, usual = VotVMPVoice_State()
    if math.abs(usual - (tonumber(C.get("voice_usual")) or -30)) > 1 then C.set("voice_usual", string.format("%.1f", usual)) end
  end

  -------------------------------------------------------------------------------------------------------------
  -- The key. Not while somebody types; a key that was let go meanwhile is let go.

  local function push()
    if C.get("voice_mode") ~= "push" then return end
    local down = VotVMPInput_Held(key)
    if down and not key_was then key_on = not (M.choosing_key or Chat.typing(key)) end
    if not down or Chat.open then key_on = false end
    if down ~= key_was or key_on ~= M.key_told then VotVMPVoice_Set("key", key_on and 1 or 0); M.key_told = key_on end
    key_was = down
  end

  -------------------------------------------------------------------------------------------------------------
  -- Host: passing on

  local function where(p)
    local s = p.state or {}
    return { dead = S.life.dead[p.id], map = p.map, x = s.x, y = s.y, z = s.z }
  end
  local function pass_on(from, number, flags, sound)
    local a, data = where(from), nil
    for id, p in pairs(S.players) do
      if id ~= from.id and p.peer and V.may_hear(a, where(p)) then
        data = data or V.down(from.id, number, flags, sound)
        S.send_to(p.peer, data, P.CH_VOICE, false)
      end
    end
  end

  -------------------------------------------------------------------------------------------------------------
  -- Where heads are

  local LOW = 65                                               -- how much lower the eyes of a crouching figure are
  local function head_of(q)
    local s = q.pos
    if not s or not U.valid(q.actor) then return nil end
    if q.riding or q.seat_yaw then
      local l = q.actor.Mesh:GetSocketLocation(FName(T.head_bone))
      return l.X, l.Y, l.Z
    end
    local last = q.buffer[#q.buffer]
    local lying = last and last.flags & G.LYING ~= 0
    return s.x, s.y, s.z + (lying and 0 or T.eye_height - LOW * (s.stoop or 0))
  end
  local function swims(q) local last = q.buffer[#q.buffer]; return last and last.flags & G.SWIM ~= 0 end

  local function ears(p)                                       -- x, y, z, pitch, yaw, roll, under water
    local pc = G.controller()
    local cm = pc and pc.PlayerCameraManager
    if not U.valid(cm) then return nil end
    local r = cm:GetCameraRotation()
    local watched = S.life.is_down() and Puppets.list[S.life.watching() or 0]
    if watched then
      local x, y, z = head_of(watched)
      if x then return x, y, z, r.Pitch, r.Yaw, r.Roll, swims(watched) end
    end
    local wet = p.onWater and p.CharacterMovement.MovementMode == 3
    local l = cm:GetCameraLocation()
    if M.outside and M.outside() then                          -- seen from outside: the ears stay with the body
      local at = p:K2_GetActorLocation()
      l = { X = at.X, Y = at.Y, Z = at.Z + T.eye_height * p.CapsuleComponent:GetScaledCapsuleHalfHeight() / T.capsule_half_height }
    end
    return l.X, l.Y, l.Z, r.Pitch, r.Yaw, r.Roll, wet and l.Z < p.WaterDepth
  end

  -------------------------------------------------------------------------------------------------------------
  -- Signs: a word on screen while the microphone is open, a coloured name over who talks, names of the dead who talk

  local TALKS, QUIET = { R = 120, G = 255, B = 120, A = 255 }, { R = 255, G = 255, B = 255, A = 255 }
  local function signs(heard)
    for id, q in pairs(Puppets.list) do
      local on = heard[id] and true or false
      if (shown[id] ~= on or shown[-id] ~= q.actor) and U.valid(q.actor) and U.valid(q.nameplate) then
        if on or shown[id] then q.nameplate:SetTextRenderColor(on and TALKS or QUIET) end
        shown[id], shown[-id] = on, q.actor
      end
    end
    local t = {}
    if talking then t[1] = "Speaking" end
    for id in pairs(heard) do local who = S.life.dead[id] and S.players[id]; if who then t[#t + 1] = who.name .. " speaking" end end
    table.sort(t, function(a, b) return a ~= b and (a == "Speaking" or b ~= "Speaking" and a < b) end)
    local text = table.concat(t, "\n")
    if text ~= sign_was then sign_was = text; Chat.sign(text) end
  end

  -------------------------------------------------------------------------------------------------------------

  local function hear(map)
    local list = VotVMPVoice_Active()
    local heard = {}
    local own = OWN[C.get("voice_own")] or 0
    if #list == 0 and own == 0 and own_told == 0 then return heard end
    local p = G.local_player()
    if not p then return heard end
    local x, y, z, pitch, yaw, roll, wet = ears(p)
    if not x then return heard end
    local me_dead = S.life.dead[S.my_id]
    if me_dead or wet then own = 0 end                         -- the dead are nowhere, and water has no echo worth hearing
    if own ~= own_told then own_told = own; VotVMPVoice_Set("own", own) end
    if U.now_ms() - snow_at > 5000 then                        -- snow swallows sound: the game says when the ground is covered
      snow_at = U.now_ms()
      local gm = G.gamemode()
      VotVMPVoice_Set("snow", U.valid(gm) and gm.isSnowyFootsteps == true and 1 or 0)
    end
    if #list == 0 and (own == 0 or not VotVMPVoice_Answers()) then return heard end
    local ignored = { p:GetAddress() }
    local on = p[T.riding_field]
    if U.valid(on) then ignored[#ignored + 1] = on:GetAddress() end
    for i = 1, #list, 2 do
      local id = list:byte(i)
      local who, q = S.players[id], Puppets.list[id]
      if not who then VotVMPVoice_Forget(id)
      else
        if list:byte(i + 1) == 1 then heard[id] = true end
        local volume = M.volume(who.name) / 100
        if S.life.dead[id] then
          if me_dead then VotVMPVoice_Place(id, 0, 0, 0, volume, 1) end
        elseif q then
          local hx, hy, hz = head_of(q)
          if hx and q.map == map then VotVMPVoice_Place(id, hx, hy, hz, volume, (wet or swims(q)) and 2 or 0)
          else VotVMPVoice_Place(id, 0, 0, 0, 0, 1) end            -- nowhere to be seen: not heard either
        end
      end
    end
    for _, q in pairs(Puppets.list) do
      if U.valid(q.actor) then
        ignored[#ignored + 1] = q.actor:GetAddress()
        local seat = q.riding and q.actor:GetAttachParentActor()
        if seat and U.valid(seat) then ignored[#ignored + 1] = seat:GetAddress() end
      end
    end
    M.rays, M.cost = VotVMPVoice_Frame(p:GetAddress(), x, y, z, pitch, yaw, roll, table.unpack(ignored))
    return heard
  end

  -- Which devices are open and what is wrong with them, once for each change: for the log of somebody who hears nothing.
  local function tell_devices()
    local _, _, _, usual, mic, speakers, mic_problem, speaker_problem = VotVMPVoice_State()
    local now = string.format("microphone %s%s, speakers %s%s", mic and "open" or "closed", mic_problem ~= "" and " (" .. mic_problem .. ")" or "", speakers and "open" or "closed", speaker_problem ~= "" and " (" .. speaker_problem .. ")" or "")
    if now ~= device_state then device_state = now; U.log("voice: %s, own echo %s, usual loudness %.0f dB", now, C.get("voice_own"), usual) end
  end

  local function begin()
    M.apply()
    if tonumber(C.get("voice_usual")) then VotVMPVoice_Set("usual", tonumber(C.get("voice_usual"))) end
    last_frame, saved_at = U.now_ms(), U.now_ms()
  end

  local function stop()
    VotVMPVoice_Set("key", 0); VotVMPVoice_Set("online", 0)
    lines, shown, sign_was, talking, key_on, key_was, M.key_told = {}, {}, nil, false, false, false, nil
    if device_state then device_state = nil; U.log("voice: session ended, devices closed") end
    Chat.sign("")
  end

  S.add_feature({
    name = "voice",
    messages = {
      [V.VOICE] = {
        host = function(_, player, data)
          local number, flags, sound = V.read_up(data)
          if not number then return end
          local line = lines[player.id]
          if not line then line = {}; lines[player.id] = line end
          if not V.allow(line, U.now_ms()) then return end
          if V.may_hear(where(player), where(S.players[1])) then VotVMPVoice_Receive(player.id, number, flags, sound, #sound) end
          pass_on(player, number, flags, sound)
        end,
        client = function(data)
          local id, number, flags, sound = V.read_down(data)
          if id and id ~= S.my_id and S.players[id] then VotVMPVoice_Receive(id, number, flags, sound, #sound) end
        end,
      },
    },
    on_joined = function()
      begin()
      VotVMPVoice_Set("online", 1)
      if C.get("voice_told") ~= "1" and C.get("voice_mode") == "open" then
        C.set("voice_told", 1)
        Chat.add("Voice chat is on. Settings: Multiplayer > Voice chat.")
      end
    end,
    on_player_removed = function(p) VotVMPVoice_Forget(p.id); lines[p.id], shown[p.id], shown[-p.id] = nil, nil, nil end,
    on_leaving = function() remember_usual() end,
    on_reset = stop,
    on_update = function(now, map)
      if now % 500 < 20 then tell_devices() end
      push()
      local stood_still = now - last_frame > 700               -- a level was loading: what was said meanwhile is old
      last_frame = now
      for _ = 1, 200 do
        local number, flags, sound = VotVMPVoice_Take()
        if not number then break end
        if not stood_still then
          if S.mode == "host" then pass_on(S.players[1], number, flags, sound)
          else S.send_host(V.up(number, flags, sound), P.CH_VOICE, false) end
        end
      end
      talking = VotVMPVoice_State()
      signs(hear(map))
      if now - saved_at > 300000 then saved_at = now; remember_usual() end
    end,
  })
  return M
end
