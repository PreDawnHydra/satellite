-- Puts a drive in a drive box the way a player does: in the hand, looking at a free slot, left click. player.lua first.
-- BOX, DRIVE = shared numbers.  Tells what is in the box before and after.
local core = VotVMP.session.objects.core; local p, pc = G.local_player(), G.controller(); local mv = p.CharacterMovement
local b = actor_of(BOX); local d = DRIVE and actor_of(DRIVE)
local function filled() local n = 0 b.drives_in:ForEach(function(_, v) if v:get() then n = n + 1 end end) return n end
local function hover(q, r, ang) p:K2_SetActorLocation({ X = q.X + math.cos(ang) * r, Y = q.Y + math.sin(ang) * r, Z = q.Z + 5 }, false, {}, true) mv:SetMovementMode(5, 0) mv.Velocity = { X = 0, Y = 0, Z = 0 } end
if math.abs(b:K2_GetActorRotation().Roll) > 20 or math.abs(b:K2_GetActorRotation().Pitch) > 20 then local l = b:K2_GetActorLocation() b:K2_SetActorLocationAndRotation({ X = l.X, Y = l.Y, Z = l.Z + 25 }, { Pitch = 0, Yaw = 0, Roll = 0 }, false, {}, true) end      -- upright
local slot; do local i, free = 0, nil b.drives_in:ForEach(function(_, v) i = i + 1 if not free and not v:get() then free = i end end) slot = b.boxesTr[free or 1] end
local home = p:K2_GetActorLocation()
local n, state, turn, seen = 0, "begin", 0, false
local function aim_slot() local q = slot:K2_GetComponentLocation() local e = p.Camera:K2_GetComponentLocation() local x, y, z = q.X - e.X, q.Y - e.Y, q.Z - e.Z
  pc:SetControlRotation({ Pitch = math.deg(math.atan(z, math.sqrt(x * x + y * y))), Yaw = math.deg(math.atan(y, x)), Roll = 0 }) return q end
P("D box", BOX, "opened", b.opened, "in it", filled(), "holding", p.holding_actor:IsValid())
DEV_LOOP(function() n = n + 1
  if state == "begin" then hover(slot:K2_GetComponentLocation(), 70, 0)
    if n == 5 and not b.opened then b:actionOptionIndex(p, {}, 4, b.StaticMesh) end
    if n == 30 then P("D opened", b.opened) if d then local r = {} p["Hold Object"](p, false, d, r) end end
    if n == 70 then local h = p.holding_actor P("D in hand", h:IsValid() and h:GetFName():ToString(), "data", h:IsValid() and h.data_0 and h.data_0.size_4_C0BC00CB4E2BC1C588F54A9817B305BC, "of", d and d:IsValid() and d.data_0.size_4_C0BC00CB4E2BC1C588F54A9817B305BC) state, n = "look", 0 end
  elseif state == "look" then local q = slot:K2_GetComponentLocation() hover({ X = q.X, Y = q.Y, Z = q.Z - 45 + turn % 4 * 20 }, 35 + turn % 3 * 15, turn * 0.7) aim_slot()
    local c = p.lookAtComponent
    if n % 12 == 11 then if c:IsValid() and c:GetAddress() == slot:GetAddress() then state, n = "click", 0 else SAWC = (c:IsValid() and c:GetFName():ToString() or "-") .. " of " .. look() turn = turn + 1 end end
    if turn > 40 then P("D never saw the slot, last", SAWC) mv:SetMovementMode(1, 0) return true end
  elseif state == "click" then aim_slot() mv.Velocity = { X = 0, Y = 0, Z = 0 }
    if n == 5 then P("D clicks on", look(), p.lookAtComponent:IsValid() and p.lookAtComponent:GetFName():ToString(), "slot", slot:GetFName():ToString()) key("InpActEvt_fire_K2Node_InputActionEvent_58", "LeftMouseButton") end
    if n == 9 then key("InpActEvt_fire_K2Node_InputActionEvent_59", "LeftMouseButton") end
    if n == 90 then P("D after the click: in it", filled(), "still in hand", p.holding_actor:IsValid()) p:K2_SetActorLocation(home, false, {}, true) mv:SetMovementMode(1, 0) return true end
  end
  return false end)
