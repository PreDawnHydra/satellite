-- Third person view: the own character from outside, exactly as the others see it, with the camera where one likes.
-- Works alone too. The player's real body stays where it is and does everything; only the picture is another.
-- The game reaches for things from where the camera is, and only while the player's own view is on. So the picture comes
-- from a camera on the own body's figure, held at the very start of an endless change-over back to the player: for the
-- game the player is being looked through already. And where the camera is, is told to be the player's eyes until the
-- next picture is made.
local U = require("util")
local G = require("game")
local C = require("config")
local Puppets = require("puppets")
local Turn = require("body_turn")
local T = G.tables
local M = { on = false }

-- What can be set, each with its choices: { value, what the menu says }
M.settings = {
  { key = "view_camera", title = "Camera", choices = {
    { "behind", "Behind" }, { "free", "Free look" }, { "front", "Front" },
    { "left", "Left" }, { "right", "Right" }, { "circle", "Orbit" } } },
  { key = "view_distance", title = "Distance", choices = { { "150", "Close" }, { "250", "Medium" }, { "400", "Far" }, { "700", "Very far" } }, normal = 2 },
  { key = "view_height", title = "Height", choices = { { "-20", "Low" }, { "0", "Level" }, { "20", "High" }, { "45", "Very high" } }, normal = 2 },
  { key = "view_shoulder", title = "Framing", choices = { { "0", "Center" }, { "45", "Left" }, { "-45", "Right" } } },
}
local by_key = {}
for _, s in ipairs(M.settings) do by_key[s.key] = s end
local function chosen(s)
  local v = C.get(s.key)
  for i, c in ipairs(s.choices) do if c[1] == v then return i end end
  return s.normal or 1
end
function M.says(key) return by_key[key].choices[chosen(by_key[key])][2] end
function M.next(key) local s = by_key[key]; C.set(key, s.choices[chosen(s) % #s.choices + 1][1]) end
local function value(key) local s = by_key[key]; return s.choices[chosen(s)][1] end

local me, arm, camera, player, heading, angle, since, eyes
local mine, mine_at, room                    -- actors that belong to the player; how long the arm is just now
local parts = {}                             -- what the player sees of themself in first person: { component, how it was }

local function part(class, parent, socket)
  local c = me.actor:AddComponentByClass(StaticFindObject("/Script/Engine." .. class), true,
    { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = 0, Y = 0, Z = 0 }, Scale3D = { X = 1, Y = 1, Z = 1 } }, false)
  c:K2_AttachToComponent(parent, FName(socket), 2, 2, 2, false)
  return c
end

-- The thing in hand hangs in front of the player's eyes; here the body holds it instead.
local held
local function hide_held(actor)
  if held and U.valid(held) and not (actor and held:GetAddress() == actor:GetAddress()) then held:SetActorHiddenInGame(false); held = nil end
  if actor and (not held or not U.valid(held)) then held = actor; actor:SetActorHiddenInGame(true) end
end

-- Whose picture is on screen (not who the game believes is looked through).
local function looks_through(pc)
  local t = pc.PlayerCameraManager.ViewTarget.Target
  return me and U.valid(t) and U.valid(me.actor) and t:GetAddress() == me.actor:GetAddress()
end

-- What the engine remembers as the camera's place. While the game is paused it does not work it out again: this is the picture then.
local function remember(cm, at, turn)
  local pov = cm.CameraCachePrivate.POV
  pov.Location.X, pov.Location.Y, pov.Location.Z = at.X, at.Y, at.Z
  pov.Rotation.Pitch, pov.Rotation.Yaw, pov.Rotation.Roll = turn.Pitch, turn.Yaw, turn.Roll
end
local function paused(pc) return G.gameplay_statics():IsGamePaused(pc) end

-- How far back the camera can go from here before something is in the way. The engine's own arm can do that too, but it
-- takes what the player holds, wears, drags or drives for a wall and is then stuck inside the figure.
local QUIET, NEAR, HIDE = { R = 0, G = 0, B = 0, A = 0 }, 110, 60
local function belongs(p, now)
  if mine and now - mine_at < 300 then return mine end
  mine, mine_at = { p, me.actor }, now
  local function add(a)
    if not U.valid(a) then return end
    mine[#mine + 1] = a
    local hanging = {}
    a:GetAttachedActors(hanging, true)
    for _, h in ipairs(hanging) do
      if type(h) == "userdata" and h.get then h = h:get() end
      if U.valid(h) then mine[#mine + 1] = h end
    end
  end
  U.try("camera ignores", function()
    add(p); add(p.holding_actor); add(p.grabbing_actor); add(p[T.riding_field]); add(p.sittingOn)
    for _, q in pairs(Puppets.list) do add(q.actor) end
  end)
  return mine
end
local function reach(p, to, far, aside, now, lifted)
  local o, a, b, c = arm:K2_GetComponentLocation(), math.rad(to.Yaw), math.rad(to.Pitch), nil
  o.Z = o.Z - lifted                          -- always felt for from the same height, or going up would change the answer
  local x, y, z = -math.cos(a) * math.cos(b), -math.sin(a) * math.cos(b), -math.sin(b)
  local off, hit = aside / 250, {}
  local at = function(len) return { X = o.X + (x - math.sin(a) * off) * len, Y = o.Y + (y + math.cos(a) * off) * len, Z = o.Z + z * len } end
  local ks, long = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"), math.sqrt(1 + off * off)
  if ks:SphereTraceSingle(p, o, at(far), 10, 1, false, belongs(p, now), 0, hit, false, QUIET, QUIET, 0) then       -- 1 = what stops cameras
    c = math.max(0, math.min(far, (hit.Distance or 0) / long))
  else c = far end
  room = (not room or c <= room) and c or room + (c - room) * (1 - math.exp(-(now - (since or now)) / 120))         -- in at once, out gently
  o.Z = o.Z + lifted
  return room, at(room)
end

local function stop()
  hide_held(nil)
  for _, c in ipairs(parts) do if U.valid(c[1]) then c[1]:SetOwnerNoSee(c[2]) end end
  local pc = G.controller()
  if U.valid(player) then
    local on = player[T.riding_field]
    if pc and looks_through(pc) then
      local own = U.valid(on) and on or player
      -- first end the endless change-over: while one to the player is under way, the engine ignores being asked for the player
      pc:SetViewTargetWithBlend(me.actor, 0, 0, 0, false)
      pc:SetViewTargetWithBlend(own, 0, 0, 0, false)
      if paused(pc) and U.valid(own.Camera) then remember(pc.PlayerCameraManager, own.Camera:K2_GetComponentLocation(), own.Camera:K2_GetComponentRotation()) end
    end
  end
  if me and U.valid(me.actor) then me.actor:K2_DestroyActor() end
  me, arm, camera, player, parts, mine, room = nil, nil, nil, nil, {}, nil, nil
end

local function start(p, s)
  player = p
  me = Puppets.body(C.get("skin"), s.x, s.y, s.z)
  if not me then return false end
  me.actor:SetActorEnableCollision(false)
  arm = part("SpringArmComponent", me.actor.CapsuleComponent, "None")
  arm.bUsePawnControlRotation = false
  arm.bDoCollisionTest = false                 -- see reach()
  camera = part("CameraComponent", arm, "SpringEndpoint")
  camera.bConstrainAspectRatio = false
  camera:SetFieldOfView(p.Camera.FieldOfView)
  for _, k in ipairs(T.first_person) do
    local c = p[k]
    if U.valid(c) then parts[#parts + 1] = { c, c.bOwnerNoSee } end
  end
  heading, since = s.yaw, nil
  return true
end

local function follow(S, p, pc, s, now)
  local look_yaw, look_pitch = G.look(p, pc)
  local control = { Yaw = look_yaw, Pitch = look_pitch }
  local how, fast = value("view_camera"), s.vx * s.vx + s.vy * s.vy > 900
  local yaw, look, tilt = s.body, s.yaw, s.pitch
  if how == "free" then
    -- the camera goes round alone: the figure turns to where it walks, and its eyes follow the camera as far as a neck allows
    if fast then heading = Turn.wrap(heading + Turn.wrap(math.deg(math.atan(s.vy, s.vx)) - heading) * (1 - math.exp(-(now - (since or now)) / 100))) end
    yaw = me.seat_yaw or heading
    local aside = Turn.wrap(look - yaw)
    if math.abs(aside) > 110 then aside, tilt = 0, 0 end
    eyes = (eyes or 0) + (math.max(-80, math.min(80, aside)) - (eyes or 0)) * (1 - math.exp(-(now - (since or now)) / 150))
    look = Turn.wrap(yaw + eyes)
  end
  if S.ride then S.ride.place_me(me, p) end
  local lx, ly, lz = Puppets.ahead(s.x, s.y, s.z + (me.seat_yaw and T.seated_eyes or 0), look, tilt)
  local stoop, lean
  local turned
  turned, lean = Puppets.way(me, s, s.flags, now)
  if me.way == 1 then yaw = turned end
  s.x, s.y, s.z, yaw, stoop = Puppets.figure(me, s.x, s.y, s.z, yaw, G.stoop(s.flags))
  Puppets.stance(me, stoop, s.flags & G.AIR ~= 0 and not me.riding)
  local side, loud = Puppets.feet(me, me.actor.Mesh, not (me.seat_yaw or me.riding or me.way), s.x, s.y, yaw, look, s.vx, s.vy)
  if side then me.stepped, me.stepped_loud = side, loud end
  local before = me.pos
  me.pos = { x = s.x, y = s.y, z = s.z, yaw = yaw, pitch = tilt, vx = s.vx, vy = s.vy, vz = s.vz }
  if me.riding then
    local l = me.actor:K2_GetActorLocation()
    VotVMPBody_Look(me.actor:GetAddress(), Puppets.ahead(l.X, l.Y, l.Z, control.Yaw, control.Pitch))
    yaw = me.actor:K2_GetActorRotation().Yaw
  else
    VotVMPBody_Place(me.actor:GetAddress(), s.x, s.y, s.z, lean, yaw, s.vx, s.vy, s.vz, 0, 0, 0, 0, 0, lx, ly, lz,
      not before or (before.x - s.x) ^ 2 + (before.y - s.y) ^ 2 + (before.z - s.z) ^ 2 > 200 ^ 2)
  end
  if S.hands then S.hands.show(me, S.hands.mine(now), now) end
  -- The flashlight shines from this figure's own eyes: it must not stand in its own light. Others see no shadows of it at all.
  local lamp = p[T.flashlight_component]
  local lit = U.valid(lamp) and lamp.bVisible or false
  if me.lit ~= lit or me.lit_for ~= me.dressed then
    me.lit, me.lit_for = lit, me.dressed
    for _, c in ipairs({ me.actor.Mesh, me.held or false, me.held_sub or false }) do if c and U.valid(c) then c:SetCastShadow(not lit) end end
  end
  hide_held(U.valid(p.holding_actor) and p.holding_actor or nil)

  local above, to = tonumber(value("view_height")), nil
  if how == "behind" or how == "free" then to = { Pitch = ((control.Pitch + 180) % 360 - 180) - above, Yaw = control.Yaw, Roll = 0 }
  else
    angle = how == "circle" and ((angle or 180) + (now - (since or now)) * 0.03) % 360 or nil
    to = { Pitch = -above, Yaw = yaw + (angle or how == "front" and 180 or how == "left" and 90 or -90), Roll = 0 }
  end
  for _, c in ipairs(parts) do if U.valid(c[1]) and not c[1].bOwnerNoSee then c[1]:SetOwnerNoSee(true) end end      -- taking something in hand resets it
  to.Pitch = math.max(-85, math.min(85, to.Pitch))
  local far, aside = tonumber(value("view_distance")), tonumber(value("view_shoulder"))
  local seated = (me.seat_yaw or me.riding) and true or false
  -- With no room behind, the camera would be in the figure's chest: it goes up to the eyes then and the figure is not drawn.
  local close = 1 - math.max(0, math.min(1, ((room or far) - HIDE) / (NEAR - HIDE)))
  local s, up = T.seated_middle, T.eye_height - 20 - 55 * stoop + 20 * close                -- a seated figure is far behind and above its own place
  if me.up ~= up or me.seated ~= seated then
    me.up, me.seated = up, seated
    arm:K2_SetRelativeLocation(seated and { X = s[1], Y = 0, Z = s[2] } or { X = 0, Y = 0, Z = up }, false, {}, true)
  end
  local len, at = reach(p, to, far, aside, now, seated and 0 or 20 * close)
  since = now
  if me.len ~= len or me.aside ~= aside then
    me.len, me.aside = len, aside
    arm.TargetArmLength = len
    arm.SocketOffset = { X = 0, Y = aside * len / 250, Z = 0 }
  end
  if me.gone ~= (len < HIDE) then me.gone = len < HIDE; me.actor.Mesh:SetHiddenInGame(me.gone, true) end
  arm:K2_SetWorldRotation(to, false, {}, true)

  -- the player's own view, or on a vehicle the vehicle's
  local cm, on = pc.PlayerCameraManager, p[T.riding_field]
  local own = U.valid(on) and on or p
  if not looks_through(pc) or me.own ~= own:GetAddress() then
    -- a screen, a scene or something else of the game has the view: wait until the player has it back
    local t = cm.ViewTarget.Target
    if not looks_through(pc) and (not U.valid(t) or t:GetAddress() ~= own:GetAddress()) then return end
    me.own = own:GetAddress()
    pc:SetViewTargetWithBlend(me.actor, 0, 0, 0, false)
    pc:SetViewTargetWithBlend(own, 1e9, 0, 0, false)
  end
  local from = own.Camera
  if not U.valid(from) then return end
  if paused(pc) then remember(cm, at, to) else remember(cm, from:K2_GetComponentLocation(), from:K2_GetComponentRotation()) end
end

function M.figure() return me and U.valid(me.actor) and me or nil end
function M.toggle() M.on = not M.on; U.log("third person view %s", M.on and "on" or "off") end

-- Every frame, whether playing with others or alone.
function M.update(S)
  if not M.on and not me then return end
  local p, pc = G.local_player(), G.controller()
  local s = M.on and p and pc and G.map_name() ~= T.menu_map and not (S.life and S.life.is_down()) and G.local_state() or nil
  if not s or s.flags & G.LYING ~= 0 then if me then stop() end return end
  if me and (not U.valid(me.actor) or not U.valid(camera) or player:GetAddress() ~= p:GetAddress() or me.skin ~= C.get("skin")) then stop() end
  if not me and not U.try("third person", start, p, s) then stop(); M.on = false; return end
  U.try("third person", follow, S, p, pc, s, U.now_ms())
end
M.next_camera = function() if M.on then M.next("view_camera") end end
return M
