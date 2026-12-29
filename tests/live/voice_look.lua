-- what a voice's rays meet around this player: distance and thing for every 15 degrees at ear height
local G = VotVMP.game; local p = G.local_player(); local l = p:K2_GetActorLocation(); local z = l.Z + G.tables.eye_height
P(string.format("at %.0f %.0f %.0f", l.X, l.Y, l.Z)); local n, t0 = 0, VotVMPNet_TimeUs()
for a = 0, 345, 15 do
  local r = math.rad(a); local d, what = VotVMPVoice_Ray(p:GetAddress(), l.X, l.Y, z, l.X + math.cos(r) * 5000, l.Y + math.sin(r) * 5000, z); n = n + 1
  P(a, d and string.format("%.0f %s", d, what:match("([^%.:]+%.[^%.]+)$")) or "free")
end
P("us each", (VotVMPNet_TimeUs() - t0) // n)
