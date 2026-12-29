-- Uses one part of a thing as a player does: CLASS (name), COMP (component name, or nil for the thing itself), NTH.
-- ACTION = which entry of the menu to pick, from 0 (hold use long enough for it to show, 40 frames).
-- (Stays there for STAY frames: only somebody close by reports what changed.) Stands around it until the game says it looks at the thing, then taps use. HOLD_FRAMES = how long the key is held.
local G = VotVMP.game; local p, pc = G.local_player(), G.controller(); local a
do local n = 0 for _, x in ipairs(FindAllOf(CLASS) or {}) do if x:IsValid() then n = n + 1 if n == (NTH or 1) then a = x end end end end
if not a then P("T no", CLASS) return end
local c = COMP and a[COMP] or nil
if c and c:IsA("/Script/Engine.Actor") then c = c.StaticMesh end
local function target() if c and c:IsValid() then return c:K2_GetComponentLocation() end local o, e = {}, {}; a:GetActorBounds(false, o, e, false) return o.X and o or a:K2_GetActorLocation() end
-- floating, so that nobody falls out of the world on the way; back to where they were afterwards
local home = p:K2_GetActorLocation(); local move = p.CharacterMovement; home = { X = home.X, Y = home.Y, Z = home.Z + 2 }
local function still() move:SetMovementMode(5, 0); move.Velocity = { X = 0, Y = 0, Z = 0 } end
local function go_home() p:K2_SetActorLocation(home, false, {}, true); move.Velocity = { X = 0, Y = 0, Z = 0 }; move:SetMovementMode(1, 0) end
still()
local q = target(); local n, spot, state, wait = 0, 0, "move", 0
local function aim_at() q = target(); local e = p.Camera:K2_GetComponentLocation(); local x, y, z = q.X - e.X, q.Y - e.Y, q.Z - e.Z
  pc:SetControlRotation({ Pitch = math.deg(math.atan(z, math.sqrt(x * x + y * y))), Yaw = math.deg(math.atan(y, x)), Roll = 0 }) end
DEV_LOOP(function()
  n = n + 1
  if state == "move" then
    spot = spot + 1; if spot > 48 then P("T could not reach", CLASS, COMP or "", "saw", SAW or "nothing") go_home() return true end
    local ang, r = math.rad(a:K2_GetActorRotation().Yaw + ({ 90, 0, -90, 180 })[(spot - 1) // 2 % 4 + 1]), ({ 85, 125, 60 })[(spot - 1) // 8 % 3 + 1]      -- in front of it first
    p:K2_SetActorLocation({ X = q.X + math.cos(ang) * r, Y = q.Y + math.sin(ang) * r, Z = q.Z - ({ 30, 55 })[spot % 2 + 1] }, false, {}, true); still(); state, wait = "look", n + 20
  elseif state == "look" then
    aim_at()
    if n >= wait then
      local l = p.lookAtActor; SAW = l:IsValid() and l:GetFName():ToString() or SAW
      local comp = p.lookAtComponent
      if l:IsValid() and l:GetAddress() == a:GetAddress() and (not (COMP and c and c:IsValid()) or spot > 24 or comp:IsValid() and comp:GetAddress() == c:GetAddress()) then state, wait = "press", n + 4 else state = "move" end
    end
  elseif state == "press" then aim_at()
    if n == wait then p["InpActEvt_use_K2Node_InputActionEvent_42"](p, { KeyName = FName("E") }) end
    if ACTION and n == wait + (HOLD_FRAMES or 3) - 1 then p.actionIndex = ACTION; p:useSelectedAction() end        -- picks from the menu that holding use shows
    if n >= wait + (HOLD_FRAMES or 3) then p["InpActEvt_use_K2Node_InputActionEvent_41"](p, { KeyName = FName("E") }); P("T used", CLASS, COMP or "", "from spot", spot, "part", p.lookAtComponent:IsValid() and p.lookAtComponent:GetFName():ToString()); state, wait = "home", n + (STAY or 200) end
  elseif state == "home" and n >= wait then go_home() return true end
  return false
end)
