-- AT = how far up a ladder (0 to 1): gets onto the ladder named LADDER there and stays; nil = lets go
local p, pc = VotVMP.game.local_player(), VotVMP.game.controller(); local a for _, x in ipairs(FindAllOf("ladder_C")) do if x:GetFName():ToString() == LADDER then a = x end end
local l, f = a:K2_GetActorLocation(), a:GetActorForwardVector()
if not AT then a:drop() CLIMBING = false P("T off") return end
if not p.ladder:IsValid() then p.CharacterMovement:SetMovementMode(5, 0); p:K2_SetActorLocation({ X = l.X + f.X * 80, Y = l.Y + f.Y * 80, Z = l.Z + 120 }, false, {}, true) end
CLIMBING, CLIMB_AT = true, AT; local n = 0
DEV_LOOP(function() n = n + 1; if not CLIMBING or CLIMB_AT ~= AT then return true end
  if n == 20 and not p.ladder:IsValid() then VotVMPValue_Call(a:GetAddress(), "actionOptionIndex", "action=NewEnumerator4\31player=" .. p:GetFullName():gsub("^(%S+) (.*)$", "%1'\"%2\"'") .. "\31"); P("T on", p.ladder:IsValid()) end
  if n > 25 and p.ladder:IsValid() then a.Alpha = AT; VotVMPValue_Call(a:GetAddress(), "seLoc", "") end return false end)
