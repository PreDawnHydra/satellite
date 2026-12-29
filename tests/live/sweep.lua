-- Uses one of every kind of thing of the level or lying about, as a player: aims at it and taps use. Writes what happened to sweep.txt.
-- FROM, TO: which of the sorted kinds. SKIP: pattern of kinds left alone, besides those nobody can use.
local NEVER = { "^ticker_", "^trigger", "^grime", "Spawner", "Volume", "^ai_", "^nav", "^eff", "^NewBlueprint", "^sitBox", "^dirthole_item", "^ambient", "^indoor", "Path_C$", "Zone", "^mainPlayer", "^mainGame", "^portal", "^spline", "^decal", "^light", "Master", "^ladder", "^actorChip", "^trashBits", "^pryingCrowbar", "^subArea", "^collision", "^clutter", "^mesh", "^atm", "^panel_radar", "^ATV", "^birch" }
local function never(n) for _, w in ipairs(NEVER) do if n:find(w) then return true end end return SKIP ~= "" and n:find(SKIP) end
local G = VotVMP.game; local p, pc = G.local_player(), G.controller(); local move = p.CharacterMovement
local kinds, by = {}, {}
for _, a in ipairs(FindAllOf("Actor")) do if a:IsValid() and not a:IsChildActor() then
  local n = a:GetClass():GetFName():ToString()
  if a:GetClass():GetFullName():find(" /Game/") and not never(n) and not by[n] then by[n] = a; kinds[#kinds + 1] = n end end end
table.sort(kinds)
local f = io.open(require("util").mod_dir .. "sweep.txt", FROM == 1 and "w" or "a")
local home = p:K2_GetActorLocation(); home = { X = home.X, Y = home.Y, Z = home.Z + 2 }
local i, spot, wait, n, state = (FROM or 1) - 1, 0, 0, 0, "next"; local a, q
local function float() move:SetMovementMode(5, 0); move.Velocity = { X = 0, Y = 0, Z = 0 } end
DEV_LOOP(function()
  n = n + 1; SWEEP_AT = i
  if state == "next" then
    i = i + 1; if i > math.min(TO or 1e9, #kinds) then f:write("END ", #kinds, "\n"); f:close(); p:K2_SetActorLocation(home, false, {}, true); float(); move:SetMovementMode(1, 0); SWEEP_DONE = true return true end
    a = by[kinds[i]]; if not a:IsValid() then return false end
    local o, e = {}, {}; a:GetActorBounds(false, o, e, false); q = o.X and { X = o.X, Y = o.Y, Z = o.Z } or nil; if not q or math.abs(q.X) > 1e6 or q.Z < -1e5 then return false end
    R = math.min(200, math.max(e.X or 0, e.Y or 0)); spot, state = 0, "move"
  elseif state == "move" then
    spot = spot + 1; if spot > 8 then state = "next" return false end
    local ang, r = math.rad(spot * 90 + (a:IsValid() and a:K2_GetActorRotation().Yaw or 0)), R + (spot > 4 and 40 or 75)
    float(); p:K2_SetActorLocation({ X = q.X + math.cos(ang) * r, Y = q.Y + math.sin(ang) * r, Z = q.Z - (spot % 2 == 0 and 60 or 25) }, false, {}, true); state, wait = "look", n + 14
  elseif state == "look" then
    if not a:IsValid() then state = "next" return false end
    local e = p.Camera:K2_GetComponentLocation(); local x, y, z = q.X - e.X, q.Y - e.Y, q.Z - e.Z; move.Velocity = { X = 0, Y = 0, Z = 0 }
    pc:SetControlRotation({ Pitch = math.deg(math.atan(z, math.sqrt(x * x + y * y))), Yaw = math.deg(math.atan(y, x)), Roll = 0 })
    if n >= wait then local l = p.lookAtActor
      if l:IsValid() and l:GetAddress() == a:GetAddress() then p["InpActEvt_use_K2Node_InputActionEvent_42"](p, { KeyName = FName("E") }); f:write(kinds[i], " ", a:GetFName():ToString(), "\n"); f:flush(); state, wait = "release", n + 3
      else state = "move" end end
  elseif state == "release" and n >= wait then
    p["InpActEvt_use_K2Node_InputActionEvent_41"](p, { KeyName = FName("E") }); state, wait = "stay", n + 45
  elseif state == "stay" then if p.isRagdoll then f:write("DIED ", kinds[i], "\n"); f:close(); SWEEP_DONE = "died" return true end move.Velocity = { X = 0, Y = 0, Z = 0 }
    if n >= wait then
      p.isActiveINterface3D = false; 
      if p.sittingOn:IsValid() then p:unsit() end; if p.atv:IsValid() then p.atv:dismount() end
      if p.grabbing_actor:IsValid() then p["InpActEvt_use_K2Node_InputActionEvent_41"](p, { KeyName = FName("E") }) end
            state = "next" end
  end
  return false
end)
