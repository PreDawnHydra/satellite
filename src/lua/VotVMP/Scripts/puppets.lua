-- Remote players: one puppet actor per other player, with interpolated movement and a name over the head.
local U = require("util")
local G = require("game")
local Skins = require("skins")
local T = G.tables
local Steps = require("steps")
local Turn = require("body_turn")
local M = { list = {} }     -- id -> puppet

local DELAY_MS, MOST_DELAY_MS = 100, 250            -- how far behind the others are shown: enough to always have the next step
local IDENT = { X = 0, Y = 0, Z = 0, W = 1 }
local ONE = { X = 1, Y = 1, Z = 1 }

local function spawn_actor(state)
  local gs = G.gameplay_statics()
  local ctx = G.controller()
  local cls = StaticFindObject("/Script/Engine.Character")
  local tr = { Rotation = IDENT, Translation = { X = state.x, Y = state.y, Z = state.z }, Scale3D = ONE }
  local a = gs:BeginDeferredActorSpawnFromClass(ctx, cls, tr, 1, nil)   -- 1 = AlwaysSpawn
  if not U.valid(a) then return nil end
  a = gs:FinishSpawningActor(a, tr)
  a.CapsuleComponent:SetCapsuleSize(T.capsule_radius, T.capsule_half_height, false)
  -- Players bump into this body, props do not: its owner's game decides what its owner pushes. If this copy
  -- pushed props with it too, two games would fight over the same furniture.
  a.CapsuleComponent:SetCollisionEnabled(1)    -- 1 = seen by traces and movement, but absent from physics
  a.CharacterMovement:SetMovementMode(0, 0)    -- no local simulation: the owner drives this body
  return a
end

local function apply_animation(p)
  local mesh = p.mesh or p.actor.Mesh
  local anim = StaticFindObject(T.body_anim_class)
  if not U.valid(anim) then U.try("load anim", LoadAsset, T.body_anim_class); anim = StaticFindObject(T.body_anim_class) end
  if not U.valid(anim) then return end
  mesh:SetAnimationMode(0)
  mesh:SetAnimClass(anim)
  -- The animation blueprint looks up its pawn and movement in its begin-play step, which the engine does not
  -- run when the class is set on an actor that has already begun play. Without it the body never walks.
  local build = VotVMPFit_Wear and Skins.fit(p.skin_missing and "" or p.skin) or ""
  U.try("anim begin", function()
    local ai = mesh:GetAnimInstance()
    if U.valid(ai) then ai:BlueprintBeginPlay(); ai.walkSpeedMultiplier = T.walk_pace * (VotVMPFit_Pace and VotVMPFit_Pace(build) or 1) end
  end)
  p.stance_of, p.chair_of = nil, nil
  if VotVMPFit_Wear then VotVMPFit_Wear(mesh:GetAddress(), build) end
end

-- Simple skin packs come with a plain texture and the game's own materials: the texture has to be put on. Packs with
-- materials of their own have everything they need already.
local function apply_skin_texture(mesh, skin)
  local texture = Skins.texture(skin)
  if not texture then return end
  for i = 0, mesh:GetNumMaterials() - 1 do
    local m = mesh:GetMaterial(i)
    if U.valid(m) and not m:GetFullName():find(T.skin_folder, 1, true) then
      local own = mesh:CreateDynamicMaterialInstance(i, m, FName("None"))
      if U.valid(own) then own:SetTextureParameterValue(FName("tex"), texture) end
    end
  end
end

local function apply_body(p)
  local mesh = p.mesh or p.actor.Mesh
  local asset
  if p.skin ~= "" then
    asset = Skins.mesh(p.skin)
    p.skin_missing = not U.valid(asset)
  end
  if not U.valid(asset) then
    asset = StaticFindObject(T.body_mesh)
    if not U.valid(asset) then U.try("load body", LoadAsset, T.body_mesh); asset = StaticFindObject(T.body_mesh) end
  end
  if U.valid(asset) then mesh:SetSkeletalMesh(asset, true) end
  if p.skin ~= "" and not p.skin_missing then U.try("skin texture", apply_skin_texture, mesh, p.skin) end
  apply_animation(p)
  if p.mesh then return end                    -- the player's own: the game has put it in its place
  mesh:K2_SetRelativeLocationAndRotation(T.body_offset, { Pitch = 0, Yaw = T.body_yaw, Roll = 0 }, false, {}, false)
  mesh:SetRelativeScale3D({ X = T.body_scale, Y = T.body_scale, Z = T.body_scale })
end

-- Sits down as on a vehicle, or stands up again. The body's own animation knows how; feeling for the ground would pull
-- the feet off the vehicle.
function M.sit(p, on)
  local mesh = p.actor.Mesh
  local a = mesh:GetAnimInstance()
  if not U.valid(a) then return end
  a.isOnAtv, a.useLegIK = on, not on
  if not on and VotVMPFit_Grips then VotVMPFit_Grips(mesh:GetAddress(), false) end
end
-- The hands hold a handlebar: a component of the vehicle, and where on it the grips are.
function M.hold_bar(p, bar)
  if not VotVMPFit_Grips or not U.valid(bar) then return end
  local math_lib, mesh, g = StaticFindObject("/Script/Engine.Default__KismetMathLibrary"), p.actor.Mesh, T.grips
  local on, body = bar:K2_GetComponentToWorld(), mesh:K2_GetComponentToWorld()
  local r = math_lib:InverseTransformLocation(body, math_lib:TransformLocation(on, { X = g[1], Y = g[2], Z = g[3] }))
  local l = math_lib:InverseTransformLocation(body, math_lib:TransformLocation(on, { X = g[1], Y = -g[2], Z = g[3] }))
  VotVMPFit_Grips(mesh:GetAddress(), true, r.X, r.Y, r.Z, l.X, l.Y, l.Z)
end

local function add_nameplate(p)
  local tr = { Rotation = IDENT, Translation = { X = 0, Y = 0, Z = T.nameplate_height }, Scale3D = ONE }
  local c = p.actor:AddComponentByClass(StaticFindObject("/Script/Engine.TextRenderComponent"), false, tr, false)
  if not U.valid(c) then return end
  c:SetHorizontalAlignment(1)      -- centered
  c:SetVerticalAlignment(2)
  c:SetWorldSize(14.0)
  c:SetTextRenderColor({ R = 255, G = 255, B = 255, A = 255 })
  c:SetCastShadow(false)
  -- The default text material is lit and unreadable in the dark; the engine's unlit one always shows.
  local unlit = StaticFindObject("/Engine/EngineMaterials/UnlitText.UnlitText")
  if not U.valid(unlit) then U.try("load text material", LoadAsset, "/Engine/EngineMaterials/UnlitText.UnlitText"); unlit = StaticFindObject("/Engine/EngineMaterials/UnlitText.UnlitText") end
  if U.valid(unlit) then c:SetTextMaterial(unlit) end
  c:K2_SetText(FText(p.name))
  p.nameplate = c
end

local function create(p, state)
  p.actor = spawn_actor(state)
  if not p.actor then return false end
  U.try("puppet body", apply_body, p)
  U.try("puppet nameplate", add_nameplate, p)
  U.log("spawned body for player %d (%s)", p.id, p.name)
  return true
end

M.dress = apply_body                            -- { actor =, mesh =, skin = }: that character on a mesh the game made

function M.add(id, name, skin)
  M.list[id] = { id = id, name = name, skin = skin or "", buffer = {}, map = "" }
end

-- A body that is not one of the other players: for the character menu and for seeing oneself (thirdperson.lua).
function M.body(skin, x, y, z)
  local p = { skin = skin }
  p.actor = spawn_actor({ x = x, y = y, z = z })
  if not p.actor then return nil end
  p.actor.CapsuleComponent:SetCollisionEnabled(0)
  apply_body(p)
  return p
end
function M.model(skin, at)
  local p = M.body(skin, at.X, at.Y, at.Z)
  if p then M.stand(p, at, 0) end
  return p
end

-- Turned like this, standing straight and looking ahead. There is no ground up there for the feet to feel for.
function M.stand(p, at, yaw)
  p.actor:K2_SetActorRotation({ Pitch = 0, Yaw = yaw, Roll = 0 }, false)
  local a = p.actor.Mesh:GetAnimInstance()
  if U.valid(a) then a.useLegIK = false end
  VotVMPBody_Look(p.actor:GetAddress(), M.ahead(at.X, at.Y, at.Z, yaw, 0))
end

-- Another skin for a player who is already here, or the same again now that its pack has arrived.
function M.set_skin(id, skin)
  local p = M.list[id]
  if not p or p.skin == skin and not p.skin_missing then return end
  p.skin, p.skin_missing = skin, nil
  if U.valid(p.actor) then
    U.try("puppet body", apply_body, p)
    p.grip, p.sits = nil, nil            -- hands.lua and ride.lua fit what is held and the pose to the new body
  end
end

function M.remove(id)
  local p = M.list[id]
  if p and U.valid(p.actor) then U.try("puppet destroy", function() p.actor:K2_DestroyActor() end) end
  M.list[id] = nil
end

function M.clear()
  for id in pairs(M.list) do M.remove(id) end
end

function M.set_map(id, map)
  local p = M.list[id]; if p then p.map = map; p.buffer = {} end
end

function M.rename(id, name)
  local p = M.list[id]; if not p then return end
  p.name = name
  if U.valid(p.nameplate) then p.nameplate:K2_SetText(FText(name)) end
end

-- New movement snapshot for a remote player (already ordered by sender time).
function M.push_state(id, s)
  local p = M.list[id]; if not p then return end
  local buf = p.buffer
  local last = buf[#buf]
  if last and ((s.t - last.t) & 0xFFFFFFFF) > 0x7FFFFFFF then return end   -- older than what we have
  -- Steps are played by the clock of whoever made them. That clock is known by the messages that came through quickest;
  -- how late the others are says how much time in hand is needed. So an uneven connection does not make anybody stutter.
  local late = U.now_ms() - s.t
  if not p.clock or math.abs(late - p.clock) > 3000 then p.clock, p.uneven, p.delay = late, 0, DELAY_MS; p.buffer = {}; buf = p.buffer end
  p.clock = late < p.clock and late or p.clock + (late - p.clock) * 0.005
  local by = late - p.clock
  p.uneven = by > p.uneven and by or p.uneven + (by - p.uneven) * 0.01
  p.delay = p.delay + (math.max(DELAY_MS, math.min(MOST_DELAY_MS, 60 + p.uneven)) - p.delay) * 0.05
  buf[#buf + 1] = s
  while #buf > 20 do table.remove(buf, 1) end
end

local function sample(buf, at)
  local n = #buf
  if n == 0 then return nil end
  if n == 1 or at >= buf[n].t then
    -- newer than everything we have: extrapolate briefly from the last snapshot
    local s = buf[n]
    local dt = math.min((at - s.t) / 1000.0, 0.25)
    if dt < 0 then dt = 0 end
    return { x = s.x + s.vx * dt, y = s.y + s.vy * dt, z = s.z + s.vz * dt, yaw = s.yaw, body = s.body, pitch = s.pitch, vx = s.vx, vy = s.vy, vz = s.vz, stoop = G.stoop(s.flags) }
  end
  for i = n - 1, 1, -1 do
    local a, b = buf[i], buf[i + 1]
    if at >= a.t then
      local span = b.t - a.t
      local t = span > 0 and (at - a.t) / span or 1
      return { x = U.lerp(a.x, b.x, t), y = U.lerp(a.y, b.y, t), z = U.lerp(a.z, b.z, t),
               yaw = U.lerp_angle(a.yaw, b.yaw, t), body = U.lerp_angle(a.body, b.body, t), pitch = U.lerp(a.pitch, b.pitch, t), vx = b.vx, vy = b.vy, vz = b.vz, stoop = U.lerp(G.stoop(a.flags), G.stoop(b.flags), t) }
    end
  end
  local s = buf[1]
  return { x = s.x, y = s.y, z = s.z, yaw = s.yaw, body = s.body, pitch = s.pitch, vx = s.vx, vy = s.vy, vz = s.vz, stoop = G.stoop(s.flags) }
end

-- A crouching player is a shorter one: their middle comes down while the feet stay. The body here keeps its height and is
-- bent instead, so its middle belongs higher.
function M.rise(stoop) return stoop * (T.capsule_half_height - T.crouched_half_height) end
-- Crouching players fit under things lower than a crouching figure is: there it makes itself smaller. -> 0 to 1
local SMALL, USUAL = 85, 118                 -- how high it is then, and otherwise
local function squeezed(p)
  local l = p.actor:K2_GetActorLocation()
  local floor = l.Z - T.capsule_half_height
  local top = Steps.ground(l.X, l.Y, floor + 40, 40 - USUAL, { p.actor, G.local_player() })       -- upwards
  return top and math.max(0, math.min(1, (USUAL - (top - floor)) / (USUAL - SMALL))) or 0
end
function M.stance(p, stoop, air)
  local now = U.now_ms()
  if stoop < 0.5 or not p.pos then p.low = 0
  elseif now - (p.low_at or 0) > 200 then p.low_at = now; p.low = U.try("room above", squeezed, p) or 0 end
  if p.stooped == stoop and p.in_air == air and p.was_low == p.low and p.stance_of == p.actor then return end
  p.stooped, p.in_air, p.was_low, p.stance_of = stoop, air, p.low, p.actor
  if VotVMPFit_Stance then VotVMPFit_Stance(p.actor.Mesh:GetAddress(), stoop, air and 1 or 0, p.low) end
end

-- On a ladder the body faces it and its hands and feet are on its rungs; the owner's copy only says "on a ladder", which
-- one can be seen from here. Swimming, it leans the way it goes.
local ladders, ladders_at
local function ladder_at(s, now)
  local best, near = nil, 120 ^ 2
  local function look()
    for _, l in ipairs(ladders or {}) do
      if U.valid(l.actor) then
        local d = (l.x - s.x) ^ 2 + (l.y - s.y) ^ 2
        if d < near and s.z > l.z - 60 and s.z < l.top + 250 then best, near = l, d end
      end
    end
  end
  look()
  if not best and (not ladders_at or now - ladders_at > 10000) then            -- the first one in this level, or one set up since
    ladders, ladders_at = {}, now
    for _, a in ipairs(FindAllOf(T.ladder_class) or {}) do
      if U.valid(a) then local l = a:K2_GetActorLocation(); ladders[#ladders + 1] = { actor = a, x = l.X, y = l.Y, z = l.Z, top = l.Z + (a.dist or 0), yaw = a:K2_GetActorRotation().Yaw + 180 } end
    end
    look()
  end
  return best
end
-- -> how the body is turned and how far it leans over
function M.way(p, s, flags, now)
  if not VotVMPFit_Way then return s.body, 0 end
  local mesh = p.actor.Mesh:GetAddress()
  if flags & G.CLIMB ~= 0 then
    if not p.ladder or not U.valid(p.ladder.actor) or (p.ladder.x - s.x) ^ 2 + (p.ladder.y - s.y) ^ 2 > 120 ^ 2 then p.ladder = ladder_at(s, now) end
    local l = p.ladder
    if l then
      p.way = 1
      VotVMPFit_Way(mesh, 1, (s.z + T.body_offset.Z - l.z - T.rung_offset) / T.rung_spacing, T.rung_spacing / T.body_scale)
      return l.yaw, 0
    end
  end
  p.ladder = nil
  if flags & G.SWIM ~= 0 then
    local a = math.rad(s.yaw)
    local ahead = s.vx * math.cos(a) + s.vy * math.sin(a)
    local fast = math.min(1, math.sqrt(s.vx ^ 2 + s.vy ^ 2 + s.vz ^ 2) / 250)
    p.way = 2
    p.lean = (p.lean or 0) + (math.max(-15, math.min(60, ahead / 250 * 60)) - (p.lean or 0)) * 0.06
    VotVMPFit_Way(mesh, 2, 0.35 + 0.5 * fast, math.max(0, p.lean / 60))
    return s.body, -p.lean
  end
  if p.way then p.way = nil; VotVMPFit_Way(mesh, 0, 0, 0) end
  p.lean = 0
  return s.body, 0
end

-- The place a body here looks at, turned and with its head raised like this.
function M.ahead(x, y, z, yaw, pitch)
  local a, b = math.rad(yaw), math.rad(((pitch or 0) + 180) % 360 - 180) * T.head_share
  return x + math.cos(a) * math.cos(b) * 1000, y + math.sin(a) * math.cos(b) * 1000, z + T.eye_height + math.sin(b) * 1000
end

-- The feet: they stay where they are put, step after a body that turns, and tell when they land. yaw = how the body is turned,
-- look = where it looks. Not on seats, ladders and vehicles, not swimming and not lying down.
function M.feet(p, mesh, on, x, y, yaw, look, vx, vy, scale)
  if not VotVMPFit_Gait then return end
  local at = mesh:GetAddress()
  p.twist = on and Turn.wrap(look - yaw) or 0
  if not on and p.feet_off == at then return end
  p.feet_off = not on and at or nil
  local n, side, loud = VotVMPFit_Gait(at, on, x, y, yaw + T.body_yaw, scale or T.body_scale, vx, vy, p.twist)
  if not n then return end
  local landed = p.landed_of == at and p.landings ~= n
  p.landed_of, p.landings = at, n
  if landed and on then return side, loud end
end
-- How loud a step is: running, walking, creeping, or only putting a foot elsewhere.
function M.loudness(vx, vy, stoop, loud) return math.min(1, 0.25 + math.sqrt(vx * vx + vy * vy) / 600) * loud * (stoop > 0.5 and 0.3 or 1) end

-- Somebody has sat down: where the seat and the floor before it really are, from what is there.
local function feel_seat(p)
  local a = math.rad(p.seat_yaw)
  local ax, ay = math.cos(a), math.sin(a)
  local l, o = p.actor.Mesh:GetSocketLocation(FName("pelvis")), p.actor.Mesh:K2_GetComponentLocation()
  local m = o.Z
  local player = G.local_player()
  local others = { p.actor }; if player then others[2] = player end
  for _, q in pairs(M.list) do if U.valid(q.actor) and q ~= p then others[#others + 1] = q.actor end end
  local seat = Steps.ground(l.X + ax * 8, l.Y + ay * 8, l.Z + 35, 90, others, true)
  -- the edge: going forward, where it drops
  local edge
  if seat then for far = 16, 96, 8 do
    local h = Steps.ground(l.X + ax * far, l.Y + ay * far, seat + 12, 140, others, true)
    if not h or h < seat - 15 then edge = far - 4; break end
  end end
  local out = (edge or 47) + 15
  local floor = Steps.ground(l.X + ax * out, l.Y + ay * out, l.Z, 140, others, true)
  local told = p.floor
  if seat and told and (told > seat - 20 or told < seat - 90) then told = nil end           -- got on it from a table or by jumping: says nothing
  if floor and told and math.abs(floor - told) > 25 then floor = nil end                     -- something stands there
  if not floor and not told and seat then floor = seat - 45 end
  return seat and (seat - m) / T.body_scale, floor and (floor - m) / T.body_scale, edge and ((l.X - o.X) * ax + (l.Y - o.Y) * ay + edge) / T.body_scale
end

-- Where the figure of somebody stands who is there, with this turn: crouching ones are shorter, seated ones hang on their
-- seat (p.seat_yaw, from features/ride.lua). -> x, y, z, yaw, how far crouched
function M.figure(p, x, y, z, yaw, stoop)
  if p.seat_yaw then
    local a, at = math.rad(p.seat_yaw), T.seat_place
    -- the mesh hangs below the figure's middle, and is a little smaller than made
    local floor = ((p.floor or z - 125) - (z + at[2] + T.body_offset.Z)) / T.body_scale
    if p.chair ~= floor or p.chair_of ~= p.actor then
      p.chair, p.chair_of, p.seat_felt = floor, p.actor, U.now_ms() + 350                 -- felt once it has arrived there
      if VotVMPFit_Chair then VotVMPFit_Chair(p.actor.Mesh:GetAddress(), true, floor, -1000, -1000) end
    elseif p.seat_felt and U.now_ms() > p.seat_felt then
      p.seat_felt = nil
      local seat, ground, edge = nil, nil, nil
      U.try("seat", function() seat, ground, edge = feel_seat(p) end)
      if VotVMPFit_Chair then VotVMPFit_Chair(p.actor.Mesh:GetAddress(), true, ground or floor, seat or -1000, edge or -1000) end
    end
    return x + math.cos(a) * at[1], y + math.sin(a) * at[1], z + at[2], p.seat_yaw, 0
  end
  if p.chair then p.chair = nil; if VotVMPFit_Chair then VotVMPFit_Chair(p.actor.Mesh:GetAddress(), false, 0, -1000, -1000) end end
  return x, y, z + M.rise(stoop), yaw, stoop
end

-- Called every frame on the game thread.
function M.update(local_map)
  local now = U.now_ms()
  local cam = G.camera_location()
  for _, p in pairs(M.list) do
    local same_map = p.map == local_map and local_map ~= ""
    local at = now - (p.clock or 0) - (p.delay or DELAY_MS)
    local s = same_map and sample(p.buffer, at) or nil
    if not s then
      if U.valid(p.actor) then p.actor:K2_DestroyActor() end
      p.actor = nil
    else
      if not U.valid(p.actor) then
        p.actor, p.nameplate, p.lying = nil, nil, nil
        if not G.controller() or not create(p, s) then goto continue end
      end
      if M.lift_shift then s.z = s.z + M.lift_shift(p.id, s.x, s.y, s.z) end
      local flags = p.buffer[#p.buffer].flags
      local lying = (flags & G.LYING) ~= 0
      local lx, ly, lz = M.ahead(s.x, s.y, s.z + (p.seat_yaw and T.seated_eyes or 0), s.yaw, s.pitch)
      local body_yaw, nx, ny, nz = nil, s.x, s.y, s.z + (p.seat_yaw and 70 or lying and 50 or T.nameplate_height - 8 * s.stoop)
      local yaw_now, lean = M.way(p, s, flags, now)
      s.x, s.y, s.z, body_yaw, s.stoop = M.figure(p, s.x, s.y, s.z, yaw_now, s.stoop)
      M.stance(p, s.stoop, flags & G.AIR ~= 0 and not p.riding)
      local side, loud = M.feet(p, p.actor.Mesh, not (lying or p.seat_yaw or p.riding or p.way), s.x, s.y, body_yaw, s.yaw, s.vx, s.vy)
      -- close by they move also while nobody looks: their steps are heard from behind, too
      local near = cam and (cam.X - s.x) ^ 2 + (cam.Y - s.y) ^ 2 < 3000 ^ 2 or false
      if p.near ~= near or p.near_of ~= p.actor then p.near, p.near_of = near, p.actor; p.actor.Mesh.VisibilityBasedAnimTickOption = near and 0 or 1 end
      if side and near then U.try("step", Steps.play, p, side, M.loudness(s.vx, s.vy, s.stoop, loud)) end
      if lying ~= p.lying then
        p.lying = lying
        p.actor.CapsuleComponent:SetCollisionEnabled(lying and 0 or 1)      -- nobody trips over a body
      end
      -- somebody standing still needs nothing but a name plate that keeps facing the camera
      local o = p.pos
      local still = o and p.placed == p.actor and o.x == s.x and o.y == s.y and o.z == s.z and o.yaw == s.yaw and o.body == s.body and o.pitch == s.pitch and s.vx == 0 and s.vy == 0 and s.vz == 0 and lean == 0
      if p.riding and (not o or o.yaw ~= s.yaw or o.pitch ~= s.pitch or s.vx ~= 0 or s.vy ~= 0) then
        local l = p.actor:K2_GetActorLocation()
        VotVMPBody_Look(p.actor:GetAddress(), M.ahead(l.X, l.Y, l.Z, s.yaw, s.pitch))
      end
      if p.riding then                          -- hangs on a vehicle (features/ride.lua): only the name plate is turned
        still = true
      end
      if p.riding and cam and U.valid(p.nameplate) and now - (p.placed_at or 0) > 100 then
        p.placed_at = now
        local l = p.actor.Mesh:GetSocketLocation(FName(T.head_bone))
        VotVMPBody_Place(0, 0, 0, 0, 0, 0, 0, 0, 0, p.nameplate:GetAddress(), l.X, l.Y, l.Z + 50, math.deg(math.atan(cam.Y - l.Y, cam.X - l.X)), 0, 0, 0, true)
      elseif p.riding then
      elseif not still or now - (p.placed_at or 0) > 100 then
        p.placed, p.placed_at = p.actor, now
        local yaw = cam and math.deg(math.atan(cam.Y - s.y, cam.X - s.x)) or 0
        VotVMPBody_Place(p.actor:GetAddress(), s.x, s.y, s.z, lying and 90 or lean, body_yaw, s.vx, s.vy, s.vz,
          cam and U.valid(p.nameplate) and p.nameplate:GetAddress() or 0, nx, ny, nz, yaw,
          lx, ly, lz, not o or (o.x - s.x) ^ 2 + (o.y - s.y) ^ 2 + (o.z - s.z) ^ 2 > 200 ^ 2)
      end
      p.pos = s
    end
    ::continue::
  end
end

return M
