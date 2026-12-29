-- Feature: what others hold in their hands, and the light of their flashlights. The thing in the hand is shown as a
-- shape on the player's body; the real object waits in its owner's game and comes back into the world when dropped.
local U = require("util")
local G = require("game")
local H = require("hands_proto")
local Puppets = require("puppets")
local Pose = require("pose")
local T = G.tables

return function(S)
  if not VotVMPBody_Place then return nil end
  local M = { has = {} }                       -- player number -> what they hold
  local LOOK_MS = 150
  local next_look, last = 0, nil
  local MOVABLE, IDENT, ONE = 2, { X = 0, Y = 0, Z = 0, W = 1 }, { X = 1, Y = 1, Z = 1 }

  local function asset_path(a) return U.valid(a) and a:GetFullName():match("%S+$") or "" end
  local mesh_known, path_known = nil, ""
  local function mesh_path(a)                  -- the name is only asked for when it is another mesh
    if not U.valid(a) then mesh_known, path_known = nil, ""; return "" end
    local at = a:GetAddress()
    if at ~= mesh_known then mesh_known, path_known = at, asset_path(a) end
    return path_known
  end
  -- How the thing is turned as its holder sees it. Taken once, when the hand has come to rest after picking it up.
  local turn_of, turn_at, turn = nil, 0, { 0, 0, 0 }
  local function my_turn(p, now)
    local at = p.holding_actor:GetAddress()
    if turn_of ~= at then turn_of, turn_at = at, now + 700 end
    if turn_at and now >= turn_at then
      turn_at = nil
      local w, c = p.weapon:K2_GetComponentRotation(), G.controller():GetControlRotation()
      turn = Pose.turn_from({ c.Pitch, c.Yaw, c.Roll }, { w.Pitch, w.Yaw, w.Roll })
    end
    return turn
  end
  local function mine()
    local p = G.local_player()
    if not p then return nil end
    local h = { mesh = "", sub = "", scale = { 1, 1, 1 }, turn = { 0, 0, 0 } }
    if U.valid(p.holding_actor) and U.valid(p.weapon) then
      h.mesh = mesh_path(p.weapon.StaticMesh)
      if U.valid(p.wSubmesh) then h.sub = asset_path(p.wSubmesh.StaticMesh) end
      local s = p.weapon.RelativeScale3D
      h.scale = { s.X, s.Y, s.Z }
      h.turn = my_turn(p, U.now_ms())
    else turn_of = nil
    end
    local l = p[T.flashlight_component]
    if U.valid(l) and l.bVisible and not p.isRagdoll then
      local c = l.LightColor
      h.light = { l.Intensity, l.OuterConeAngle, l.AttenuationRadius, c.R, c.G, c.B }
    end
    return h
  end

  local assets = {}
  local function asset(path)
    if path == "" then return nil end
    if U.valid(assets[path]) then return assets[path] end
    local a = StaticFindObject(path)
    if not U.valid(a) then pcall(LoadAsset, path); a = StaticFindObject(path) end
    assets[path] = U.valid(a) and a or nil
    return assets[path]
  end
  local function part(actor, class, parent, bone)
    local c = actor:AddComponentByClass(StaticFindObject("/Script/Engine." .. class), true, { Rotation = IDENT, Translation = { X = 0, Y = 0, Z = 0 }, Scale3D = ONE }, false)
    if not U.valid(c) then return nil end
    c:SetMobility(MOVABLE)
    c:K2_AttachToComponent(parent, FName(bone), 2, 2, 1, false)        -- place and turn go to the bone, size stays its own
    return c
  end
  local function shape(p, slot, path, scale)
    if path == "" then
      if U.valid(p[slot]) then p[slot]:SetVisibility(false, false) end
      return
    end
    local a = asset(path)
    if not U.valid(p[slot]) then
      p[slot] = part(p.actor, "StaticMeshComponent", p.actor.Mesh, T.hand_bone)
      if p[slot] then p[slot]:SetCollisionEnabled(0) end
    end
    if not a or not p[slot] then return end
    p[slot]:SetStaticMesh(a)
    p[slot]:SetWorldScale3D({ X = scale[1], Y = scale[2], Z = scale[3] })
    p[slot]:SetVisibility(true, false)
  end
  local function dress(p, h)
    shape(p, "held", h.mesh, h.scale)
    shape(p, "held_sub", h.sub, h.scale)
    if h.sub ~= "" and U.valid(p.held) and U.valid(p.held_sub) then p.held_sub:K2_AttachToComponent(p.held, FName("None"), 2, 2, 1, false) end
    p.grip = nil
    if h.light then
      if not U.valid(p.torch) then
        p.torch = part(p.actor, "SpotLightComponent", p.actor.CapsuleComponent, "None")
        if p.torch then p.torch:K2_SetRelativeLocationAndRotation({ X = 25, Y = 15, Z = T.eye_height - 20 }, { Pitch = 0, Yaw = 0, Roll = 0 }, false, {}, true) end
      end
      if p.torch then
        local l = h.light
        p.torch.bUseInverseSquaredFalloff = false
        p.torch:SetIntensity(l[1]); p.torch:SetOuterConeAngle(l[2]); p.torch:SetAttenuationRadius(l[3])
        p.torch:SetLightColor({ R = l[4] / 255, G = l[5] / 255, B = l[6] / 255, A = 1 }, true)
        p.torch:SetCastShadows(false)             -- every light with shadows costs weaker machines dearly
        p.torch:SetVisibility(true, false)
      end
    elseif U.valid(p.torch) then p.torch:SetVisibility(false, false) end
  end

  -- Puts the thing into the palm, between wrist and fingers, however big this body's hands are, and turns it the way
  -- its holder sees it. Something long points ahead instead: what looks right in front of one's own eyes goes through the body here. From there on it moves with the hand. The turn is only right while the arm hangs still.
  local function grip(p, h)
    local mesh = p.actor.Mesh
    local own = mesh:DoesSocketExist(FName(T.hold_socket))
    if own then                                    -- a skin that says itself where things go
      p.held:K2_AttachToComponent(mesh, FName(T.hold_socket), 2, 2, 1, false)
      return
    end
    local a = mesh:GetSocketLocation(FName(T.hand_bone))
    local at = { X = a.X, Y = a.Y, Z = a.Z }
    if mesh:DoesSocketExist(FName(T.finger_bone)) then
      local b, k = mesh:GetSocketLocation(FName(T.finger_bone)), T.palm
      at = { X = a.X + (b.X - a.X) * k, Y = a.Y + (b.Y - a.Y) * k, Z = a.Z + (b.Z - a.Z) * k }
    end
    local yaw = p.actor:K2_GetActorRotation().Yaw + (p.twist or 0) * 0.6          -- the hand goes with the chest
    local r = Pose.turn_on({ 0, yaw, 0 }, h.turn)
    -- Something bulky, a bucket or a box, is not gripped where its origin is: the fingers go over the edge of its top
    -- that is nearest to the leg, and it hangs beside the body.
    local lo, hi = {}, {}
    p.held:GetLocalBounds(lo, hi)
    if hi.X then
      local size = { (hi.X - lo.X) * h.scale[1], (hi.Y - lo.Y) * h.scale[2], (hi.Z - lo.Z) * h.scale[3] }
      local order = { size[1], size[2], size[3] }
      table.sort(order)
      if order[2] > T.bulky then
        r = { 0, yaw, 0 }
        local side, ahead, c = math.rad(yaw + 90), math.rad(yaw), h.scale
        local out, back = -T.rim - lo.Y * c[2], -(lo.X + hi.X) / 2 * c[1]
        at.X, at.Y = at.X + math.cos(side) * out + math.cos(ahead) * back, at.Y + math.sin(side) * out + math.sin(ahead) * back
        at.Z = at.Z - hi.Z * c[3] + T.rim
      else
        local c = h.scale
        local long = Pose.hold_long(h.turn, { lo.X * c[1], lo.Y * c[2], lo.Z * c[3] }, { hi.X * c[1], hi.Y * c[2], hi.Z * c[3] },
          T.hold_roll[h.mesh:match("[^%.]+$") or ""])
        if long then r = Pose.turn_on({ 0, yaw, 0 }, long) end
      end
    end
    p.held:K2_SetWorldLocationAndRotation(at, { Pitch = r[1], Yaw = r[2], Roll = r[3] }, false, {}, true)
  end

  local function same(a, b)
    if not a or not b or a.mesh ~= b.mesh or a.sub ~= b.sub or (a.light == nil) ~= (b.light == nil) then return false end
    for i = 1, 3 do if math.abs(a.scale[i] - b.scale[i]) > 0.001 or math.abs(a.turn[i] - b.turn[i]) > 1 then return false end end
    if a.light then for i = 1, 6 do if math.abs(a.light[i] - b.light[i]) > 0.05 * math.max(1, math.abs(b.light[i])) then return false end end end
    return true
  end
  local function tell(peer) for id, h in pairs(M.has) do if S.peers[peer] ~= id then S.send_to(peer, H.write(id, h)) end end end
  local function forget() M.has, last = {}, nil end

  -- Every frame: p = a body here, h = what it holds.
  function M.show(p, h, now)
    if h and U.valid(p.actor) then
      if p.dressed_actor ~= p.actor then p.dressed, p.held, p.held_sub, p.torch, p.dressed_actor = nil, nil, nil, nil, p.actor end
      if p.dressed ~= h then p.dressed = h; U.try("hands", dress, p, h) end
      if h.mesh ~= "" and p.grip ~= "still" and U.valid(p.held) and p.pos then
        local still = p.pos.vx == 0 and p.pos.vy == 0 and p.pos.vz == 0
        p.still_at = still and (p.still_at or now) or nil
        local want = p.still_at and now - p.still_at > 400 and "still" or "moving"
        if p.grip == nil or want == "still" then p.grip = want; U.try("grip", grip, p, h) end
      end
      -- the beam goes where its owner looks
      if h.light and p.torch and p.pos and (p.torch_pitch ~= p.pos.pitch or p.torch_yaw ~= p.twist) then
        p.torch_pitch, p.torch_yaw = p.pos.pitch, p.twist
        p.torch:K2_SetRelativeRotation({ Pitch = p.pos.pitch, Yaw = p.twist or 0, Roll = 0 }, false, {}, true)
      end
    end
  end
  -- What this player holds, for the own body in third person view. The real flashlight is lit already.
  local own, own_at
  function M.mine(now)
    if not own_at or now - own_at >= LOOK_MS then
      own_at = now
      local h = mine()
      if h then h.light = nil; if not same(h, own) then own = h end else own = nil end
    end
    return own
  end

  S.add_feature({
    name = "hands",
    messages = { [H.HANDS] = {
      host = function(peer, player, data)
        local _, h = H.read(data)
        if h then M.has[player.id] = h; S.broadcast(H.write(player.id, h), peer) end
      end,
      client = function(data) local id, h = H.read(data); if h and id ~= S.my_id then M.has[id] = h end end,
    } },
    on_joined = forget, on_reset = forget,
    on_player_added = function(p) if S.mode == "host" and p.peer then tell(p.peer) end end,
    on_player_removed = function(p) M.has[p.id] = nil end,
    on_update = function(now, map)
      if now >= next_look and map ~= "" and map ~= T.menu_map then
        next_look = now + LOOK_MS
        local h = mine()
        if h and not same(h, last) then
          last = h
          if S.mode == "host" then M.has[1] = h; S.broadcast(H.write(1, h)) else S.send_host(H.write(S.my_id, h)) end
        end
      end
      for id, p in pairs(Puppets.list) do M.show(p, M.has[id], now) end
    end,
  })
  return M
end
