-- Host: a grid of plain items to play with. NX, NY, STEP and CLASSES may be set by a line before this file.
NX, NY, STEP = NX or 6, NY or 5, STEP or 90
CLASSES = CLASSES or { "prop_bucket", "prop_hammer", "prop_shovel", "prop_container_cardboardBox2" }
local G = VotVMP.game; local gs = G.gameplay_statics()
local l = G.local_player():K2_GetActorLocation()
OX, OY = OX or math.floor(l.X) + 300, OY or math.floor(l.Y) - 200
local n = 0
for x = 0, NX - 1 do for y = 0, NY - 1 do
  n = n + 1
  local name = CLASSES[n % #CLASSES + 1]
  local path = "/Game/objects/" .. name .. "." .. name .. "_C"
  local cls = StaticFindObject(path); if not (cls and cls:IsValid()) then pcall(LoadAsset, path); cls = StaticFindObject(path) end
  local tr = { Rotation = { X = 0, Y = 0, Z = 0, W = 1 }, Translation = { X = OX + x * STEP, Y = OY + y * STEP, Z = l.Z + 20 }, Scale3D = { X = 1, Y = 1, Z = 1 } }
  local a = gs:BeginDeferredActorSpawnFromClass(G.controller(), cls, tr, 1, nil); gs:FinishSpawningActor(a, tr)
end end
P("spawned", n, "at", OX, OY)
