-- The local player's own body: which way it is turned (body_turn.lua), what is seen of it when looking down, in mirrors and
-- through cameras - the chosen character instead of the default one - and when its steps are heard. In third person view the
-- figure of thirdperson.lua takes its place. Works alone too.
local U = require("util")
local G = require("game")
local C = require("config")
local Turn = require("body_turn")
local Puppets = require("puppets")
local Steps = require("steps")
local T = G.tables
local M = {}
local NOW = 1e6                              -- more than the game ever counts to between two steps

local player, turn, at, dressed, bodies = nil, nil, 0, nil, {}

-- Puts the chosen character on the bodies the game has for the player.
local function dress(p)
  dressed, bodies = C.get("skin"), {}
  for i, name in ipairs(T.own_bodies) do
    local mesh = p[name]
    if U.valid(mesh) then
      local before = mesh:GetAnimInstance()
      local arms = U.valid(before) and before.removeArms
      local b = { actor = p, mesh = mesh, skin = dressed }
      Puppets.dress(b)
      local a = mesh:GetAnimInstance()
      if U.valid(a) and type(arms) == "boolean" then a.removeArms = arms end
      if i == 1 then
        if U.valid(a) then p.animInst_playerView = a end                -- the game tells it how fast the player is
        -- hair, ears and hats of a head that is right behind the eyes would hang into the picture
        if dressed ~= "" and not b.skin_missing then mesh:HideBoneByName(FName(T.head_bone), 0) else mesh:UnHideBoneByName(FName(T.head_bone)) end
        -- The game does not take the arms off this body, it only makes them a hundredth as thick: two threads that swing beside
        -- the legs. This takes them off, for every model.
        for _, bone in ipairs(T.arm_bones) do if arms then mesh:HideBoneByName(FName(bone), 0) else mesh:UnHideBoneByName(FName(bone)) end end
      end
      bodies[i] = b
    end
  end
end

local function forget() M.low = nil; player, turn, dressed, bodies, G.body_yaw = nil, nil, nil, {}, nil end

-- Every frame, before anybody is told where the player is.
function M.update(now)
  local p, pc = G.local_player(), G.controller()
  if not p or not pc or G.map_name() == T.menu_map then if player then forget() end return end
  if not player or not U.valid(player) or player:GetAddress() ~= p:GetAddress() then forget(); player = p end
  local free = not (p.isRagdoll or U.valid(p.sittingOn) or U.valid(p[T.riding_field]) or U.valid(p.ladder))
  local look, v = pc:GetControlRotation().Yaw, p:GetVelocity()
  if free then
    turn = turn or Turn.new(look)
    G.body_yaw = Turn.update(turn, look, v.X, v.Y, now - at)
  else turn, G.body_yaw = nil, nil end
  at = now
  if dressed ~= C.get("skin") then U.try("own body", dress, p) end
  local pivot = p[T.own_pivot]
  if U.valid(pivot) then
    local yaw = free and Turn.wrap(G.body_yaw - look) or 0
    if M.pivot ~= yaw then M.pivot = yaw; pivot:K2_SetRelativeRotation({ Pitch = 0, Yaw = yaw, Roll = 0 }, false, {}, true) end
  end
  -- Creeping, the game sinks this body into the ground and then lifts its feet back out, one higher than the other.
  local low = p.CapsuleComponent:GetScaledCapsuleHalfHeight() < 60
  if M.low ~= low then
    M.low = low
    for _, b in pairs(bodies) do local a = U.valid(b.mesh) and b.mesh:GetAnimInstance(); if U.valid(a) then a.useLegIK = not low end end
  end
  local outside = M.figure and M.figure()                                -- third person view shows another body
  local side, loud
  for i, b in pairs(bodies) do
    if U.valid(b.mesh) then
      local c = b.mesh:K2_GetComponentLocation()
      local s, w = Puppets.feet(b, b.mesh, free, c.X, c.Y, G.body_yaw or look, look, v.X, v.Y, b.mesh:K2_GetComponentScale().X)
      if i == 1 then side, loud = s, w end
    end
  end
  if outside then side, loud = outside.stepped, outside.stepped_loud; outside.stepped = nil end
  -- The game makes a sound whenever the player has come far enough. It is told so when a foot comes down, and never otherwise.
  -- Creeping, one's own legs are below the floor, where nobody sees them, and hardly lift: the game counts by itself then.
  if free and bodies[1] and bodies[1].landings and (outside or not low) then
    -- Standing it does not count at all: a foot that is only put elsewhere is heard from here.
    local walks = v.X * v.X + v.Y * v.Y > Turn.WALKS ^ 2
    if side and not walks then U.try("own step", Steps.play, { actor = p, mesh = outside and outside.actor.Mesh or bodies[1].mesh }, side, Puppets.loudness(0, 0, p.CapsuleComponent:GetScaledCapsuleHalfHeight() < 60 and 1 or 0, loud)) end
    if side and walks then p.step = NOW elseif not walks or p.step < NOW then p.step = 0 end
  end
end
return M
