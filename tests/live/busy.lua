-- For SECONDS s: this player keeps picking up loose things around it and dropping them again, walking about.
local core = VotVMP.session.objects.core
local n, stop, took, dropped = 0, require("util").now_ms() + (SECONDS or 60) * 1000, 0, 0
local home = G.local_player():K2_GetActorLocation()
BUSY = "running"
DEV_LOOP(function() n = n + 1
  if require("util").now_ms() > stop then
    local c = FindFirstOf("mainGamemode_C").playerContainer
    if #c.nameData > 0 then if n % 10 == 0 then c:extract(0) end return false end
    BUSY = "done took=" .. took .. " dropped=" .. dropped; return true end
  local p = G.local_player()
  if n % 200 < 60 then p:AddMovementInput({ X = math.cos(n // 200 * 2.4), Y = math.sin(n // 200 * 2.4), Z = 0 }, 1.0, false) end
  if n % 40 ~= 0 then return false end
  local c = FindFirstOf("mainGamemode_C").playerContainer
  if #c.nameData > 3 or (#c.nameData > 0 and math.random() < 0.4) then c:extract(0); dropped = dropped + 1; return false end
  local l = p:K2_GetActorLocation(); local best, bd
  for id, o in pairs(core.by_id) do if o.mode == "rest" and o.sim and not o.items then local q = o.pose; local d = (q[1] - l.X) ^ 2 + (q[2] - l.Y) ^ 2 + (q[3] - l.Z) ^ 2
    if d < 350 ^ 2 and math.random() < 0.3 and (not bd or d < bd) then best, bd = id, d end end end
  if best then local r = {}; p:putObjectInventory2(actor_of(best), true, r); if r["return"] then took = took + 1 end end
  return false end)
P("busy")
