-- Stacks things on a table the way a player does: takes hold of each, holds it over the table, lets go. Source player.lua first.
-- TABLE_ID (shared number), COUNT, DROP = height over the table top at which it lets go, SWING = still moving when let go.  Ids of the things end up in STACKED.
local G = VotVMP.game; local core = VotVMP.session.objects.core; local tb
tb = core.by_id[TABLE_ID]
if not tb then P("T no table") return end
local ta = actor_of(tb.id); local c, e = {}, {}; ta:GetActorBounds(true, c, e, false); local top = c.Z + e.Z
local list = {}
for id, o in pairs(core.by_id) do if o.h and o.mode == "rest" and o.sim and o.class:find("^/Game/objects/prop") and not o.class:find("container") and not o.class:find("[Tt]able") and not o.class:find("hinge") then
  local d = (o.pose[1] - c.X) ^ 2 + (o.pose[2] - c.Y) ^ 2 + (o.pose[3] - c.Z) ^ 2 list[#list + 1] = { id, d } end end
table.sort(list, function(a, b) return a[2] < b[2] end)
STACKED, TOP, TABLE_AT = STACKED or {}, top, c; local used = {} for _, i in ipairs(STACKED) do used[i] = true end
P("T table", tb.class:match("[^%.]+$"), "top", top // 1, "half size", e.X // 1, e.Y // 1, "at", c.X // 1, c.Y // 1, c.Z // 1)
local p = G.local_player(); local yaw = 0
local side = math.min(e.X, e.Y) + 75; local sx, sy = (e.X < e.Y) and side or 0, (e.X < e.Y) and 0 or side
local state, n, i, a, id, done = "next", 0, 0, nil, nil, 0
local function hold_at(x, y, z) p:K2_SetActorLocation({ X = c.X + sx, Y = c.Y + sy, Z = (FLOOR or c.Z - e.Z) + 92 }, false, {}, true)
  local q = p.Camera:K2_GetComponentLocation(); local dx, dy, dz = x - q.X, y - q.Y, z - q.Z
  G.controller():SetControlRotation({ Pitch = math.deg(math.atan(dz, math.sqrt(dx * dx + dy * dy))), Yaw = math.deg(math.atan(dy, dx)), Roll = 0 }) end
DEV_LOOP(function() n = n + 1
  if state == "next" then
    if done >= (COUNT or 8) or i >= #list or i > 60 then P("T stacked", done, "things") return true end
    i = i + 1; id = list[i][1]; a = not used[id] and actor_of(id)
    if a and a:IsValid() then
      local b, x = {}, {}; a:GetActorBounds(true, b, x, false)
      if x.X < 25 and x.Y < 25 and x.Z < 25 and x.X > 2 then
        hold_at(c.X, c.Y, top + 40); a:K2_SetActorLocation({ X = c.X, Y = c.Y, Z = top + 70 }, false, {}, true); grab_direct(a); state, n = "hold", 0 end
    end
  elseif state == "hold" then
    local w = SWING and math.sin(n / 4) * 12 or 0
    hold_at(c.X + ((done % 3) - 1) * e.X * 0.4 + w, c.Y + ((done // 3 % 3) - 1) * e.Y * 0.4, top + (DROP or 30))
    if n == 50 then let_go(); STACKED[#STACKED + 1] = id; done = done + 1; state, n = "wait", 0 end
  elseif state == "wait" and n > 25 then state = "next" end
  return false end)
