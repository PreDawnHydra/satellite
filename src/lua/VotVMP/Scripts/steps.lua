-- The sound of a foot coming down, at the foot, from what it comes down on. For bodies here; the player's own steps are left to
-- the game, which is only told when (own_body.lua).
local U = require("util")
local G = require("game")
local T = G.tables
local M = {}
local sounds, falloff = {}, nil                -- by address of the ground's material: its sound, or false
local QUIET = { R = 0, G = 0, B = 0, A = 0 }

local function asset(path)
  local a = StaticFindObject(path)
  if not U.valid(a) then U.try("load sound", LoadAsset, path); a = StaticFindObject(path) end
  return U.valid(a) and a or nil
end
-- What is below a place: height and the hit itself, or nil. ignored = list of actors
function M.ground(x, y, z, deep, ignored, exact)
  local hit = {}
  local ok = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):LineTraceSingle(G.controller(), { X = x, Y = y, Z = z }, { X = x, Y = y, Z = z - deep }, 0, exact or false, ignored, 0, hit, true, QUIET, QUIET, 0)
  if not ok or not hit.ImpactPoint then return nil end
  return hit.ImpactPoint.Z, hit
end
-- p = a body here; side 0 = right; loud 0 to 1
function M.play(p, side, loud)
  local mesh = p.mesh or p.actor.Mesh
  local at = mesh:GetSocketLocation(FName(T.foot_bones[side + 1]))
  local _, hit = M.ground(at.X, at.Y, at.Z + 20, 60, { p.actor })
  if not hit then return end
  local mat = hit.PhysMaterial:Get()
  local key = U.valid(mat) and mat:GetAddress() or 0
  if sounds[key] == nil or sounds[key] and not U.valid(sounds[key]) then
    local r = {}
    G.lib():physSound(U.valid(mat) and mat or nil, G.controller(), r, {})
    for k, v in pairs(r) do if type(k) == "string" and k:find("^step_") and type(v) == "userdata" and U.valid(v) then sounds[key] = v end end
    if not sounds[key] or not U.valid(sounds[key]) then sounds[key] = false end
  end
  if not sounds[key] then return end
  if not U.valid(falloff) then falloff = asset(T.sound_falloff) end
  local c = G.gameplay_statics():SpawnSoundAtLocation(G.controller(), sounds[key], { X = at.X, Y = at.Y, Z = at.Z }, { Pitch = 0, Yaw = 0, Roll = 0 }, loud, 0.95 + math.random() * 0.1, 0, falloff, nil, true)
  local snow = G.gamemode().isSnowyFootsteps
  if U.valid(c) and type(snow) == "boolean" then c:SetBoolParameter(FName("isSnow"), snow) end
end
return M
