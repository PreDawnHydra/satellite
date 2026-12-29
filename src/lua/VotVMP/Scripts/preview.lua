-- A character drawn into a picture for the character menu: small and turning by itself, or large, to be looked at from all
-- sides. The model stands high above the world with lamps of its own and is drawn alone. Nothing of it exists while the menu
-- is closed. In a world the menu is the pause menu: everything here has to go on while the game stands still.
local U = require("util")
local G = require("game")
local Puppets = require("puppets")
local M = {}
local PLACE = { X = 0, Y = 0, Z = 400000 }
local FOV, LIGHT = 30, { 2.0, 1.2, 1.2, 2.4 }
M.SIZE = 260                               -- as large as the menu shows it
M.poses = { "Standing", "Walking", "Crouching" }
local model, camera, target, lamps, skin, size
local since = 0
local half, middle, wide = 90, PLACE.Z, 1   -- half the model's height, its middle, the picture's width by its height
local eye                                  -- large only: { yaw, pitch, zoom, aside, up, pose }
local IDENT, ONE = { X = 0, Y = 0, Z = 0, W = 1 }, { X = 1, Y = 1, Z = 1 }

local function spawn(class, at)
  local gs, tr = G.gameplay_statics(), { Rotation = IDENT, Translation = at, Scale3D = ONE }
  local a = gs:BeginDeferredActorSpawnFromClass(G.controller(), StaticFindObject(class), tr, 1, nil)
  return U.valid(a) and gs:FinishSpawningActor(a, tr) or nil
end
local function lamp(x, y, z, strength)
  local a = spawn("/Script/Engine.PointLight", { X = PLACE.X + x, Y = PLACE.Y + y, Z = PLACE.Z + z })
  if not U.valid(a) then return end
  local c = a.PointLightComponent
  c:SetMobility(2)
  c.bUseInverseSquaredFalloff = false
  c:SetLightFalloffExponent(2); c:SetAttenuationRadius(900); c:SetIntensity(strength); c:SetCastShadows(false)
  lamps[#lamps + 1] = a
end

function M.close()
  U.try("preview close", function()
    if model and U.valid(model.actor) then model.actor:K2_DestroyActor() end
    if U.valid(camera) then camera:K2_DestroyActor() end
    for _, l in ipairs(lamps or {}) do if U.valid(l) then l:K2_DestroyActor() end end
  end)
  model, camera, target, lamps, skin, size, eye = nil, nil, nil, nil, nil, nil, nil
end

local function picture(width, height)
  -- twice as fine as it is on screen: shrunk to half it comes out smooth, shrunk further it would flicker
  local scale = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary"):GetViewportScale(G.controller()) * 2
  scale = math.min(scale, 2048 / math.max(width, height))
  return StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary"):CreateRenderTarget2D(G.controller(), math.floor(width * scale), math.floor(height * scale), 3,
    { R = 0.012, G = 0.012, B = 0.012, A = 1 }, false)
end

-- Shows this character, small, or as large as { width, height }. Returns the picture to put on screen, or nil when it cannot
-- be drawn.
function M.show(name, large)
  local w, h = large and large[1] or M.SIZE, large and large[2] or M.SIZE
  local want = w .. "x" .. h
  if skin == name and size == want and model and U.valid(model.actor) and U.valid(target) then return target end
  return U.try("preview", function()
    if not U.valid(target) or not U.valid(camera) or size ~= want then
      M.close()
      lamps = {}
      target, size, wide = picture(w, h), want, w / h
      camera = spawn("/Script/Engine.SceneCapture2D", { X = PLACE.X + 260, Y = PLACE.Y, Z = PLACE.Z + 6 })
      local c = camera.CaptureComponent2D
      c.TextureTarget = target
      c.CaptureSource = 2                    -- the finished picture
      c.PrimitiveRenderMode = 2              -- only what is on the list
      c.bCaptureEveryFrame, c.bCaptureOnMovement = false, false      -- asked for below: by itself it stops when the game is paused
      c.FOVAngle = math.deg(math.atan(math.tan(math.rad(FOV / 2)) * wide)) * 2      -- the engine means the width
      -- the picture goes through the screen's brightness curve a second time on its way into the menu: undone here
      local pp = c.PostProcessSettings
      pp.bOverride_ColorGamma = true; pp.ColorGamma = { X = 1, Y = 1, Z = 1, W = 1.5 }
      lamp(300, 60, 70, LIGHT[1]); lamp(150, 240, 90, LIGHT[2]); lamp(150, -240, 30, LIGHT[2]); lamp(260, 0, -120, LIGHT[3]); lamp(-220, 60, 160, LIGHT[4])
      if large then lamp(-300, -120, 40, LIGHT[1]) end         -- the back is looked at too
    end
    if model and U.valid(model.actor) then model.actor:K2_DestroyActor() end
    model = Puppets.model(name, PLACE)
    if not model then return nil end
    model.actor:SetTickableWhenPaused(true); model.actor.Mesh:SetTickableWhenPaused(true)
    model.actor.Mesh.VisibilityBasedAnimTickOption = 0                         -- moves although the engine believes nobody sees it
    skin, since = name, U.now_ms()
    if large then eye = eye or { yaw = 0, pitch = 0, zoom = 1, aside = 0, up = 0, pose = 1 } else eye = nil end
    -- the whole of it in the picture, ears and all
    local o, e = {}, {}
    StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):GetComponentBounds(model.actor.Mesh, o, e, {})
    local top, feet = (o.Z or 0) + (e.Z or 0), PLACE.Z + G.tables.body_offset.Z - 4
    half, middle = (top - feet) / 2, (top + feet) / 2
    if not (half > 40 and half < 300) then half, middle = 90, PLACE.Z end
    camera.CaptureComponent2D:ClearShowOnlyComponents()
    camera.CaptureComponent2D:ShowOnlyActorComponents(model.actor, true)
    M.turn(since)
    return target
  end)
end

-- Large only. All of these are told in shares of the picture's height.
function M.drag(x, y) if eye then eye.yaw = (eye.yaw - x * 220) % 360; eye.pitch = math.max(-85, math.min(85, eye.pitch + y * 160)) end end
function M.move(x, y)
  if not eye then return end
  local far = half * 2.2 * eye.zoom
  eye.aside = math.max(-half, math.min(half, eye.aside + x * far)); eye.up = math.max(-half * 1.2, math.min(half * 1.2, eye.up + y * far))
end
function M.zoom(steps) if eye then eye.zoom = math.max(0.08, math.min(2, eye.zoom * 0.85 ^ steps)) end end
function M.reset() if eye then eye.yaw, eye.pitch, eye.zoom, eye.aside, eye.up = 0, 0, 1, 0, 0 end end
function M.pose() if eye then eye.pose = eye.pose % #M.poses + 1; return M.poses[eye.pose] end return M.poses[1] end
function M.pose_name() return M.poses[eye and eye.pose or 1] end
function M.eye() return eye end

-- Every frame: draws the next picture.
function M.turn(now)
  if not (model and U.valid(model.actor) and U.valid(camera)) then return end
  local yaw = eye and eye.yaw or math.max(0, now - since - 1500) / 1000 * 25 % 360
  Puppets.stand(model, PLACE, yaw)
  local far = half * 1.06 / math.tan(math.rad(FOV / 2)) + 20
  if eye then
    local a = math.rad(yaw)
    local walks = eye.pose == 2 and 180 or 0
    local v = model.actor.CharacterMovement.Velocity
    v.X, v.Y, v.Z = math.cos(a) * walks, math.sin(a) * walks, 0
    Puppets.stance(model, eye.pose == 3 and 1 or 0, false)
    far = far * eye.zoom
    -- the camera goes round over and under it; what it aims at is moved with the picture
    local b = math.rad(eye.pitch)
    local at = { X = PLACE.X - math.sin(b) * eye.up, Y = PLACE.Y + eye.aside, Z = middle + math.cos(b) * eye.up }
    camera:K2_SetActorLocationAndRotation({ X = at.X + math.cos(b) * far, Y = at.Y, Z = at.Z + math.sin(b) * far }, { Pitch = -eye.pitch, Yaw = 180, Roll = 0 }, false, {}, true)
  else
    camera:K2_SetActorLocationAndRotation({ X = PLACE.X + far, Y = PLACE.Y, Z = middle }, { Pitch = 0, Yaw = 180, Roll = 0 }, false, {}, true)
  end
  camera.CaptureComponent2D:CaptureScene()
end
return M
