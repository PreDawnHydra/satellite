local S = VotVMP.session; local G = VotVMP.game
P("me", S.my_id, "talking", tostring(S.voice.talking()), "rays", S.voice.rays, "us", S.voice.cost)
P("state", VotVMPVoice_State())
local l = G.local_player():K2_GetActorLocation(); P(string.format("at %.0f %.0f %.0f", l.X, l.Y, l.Z))
for id, q in pairs(require("puppets").list) do
  local s, clear, g, cut, ga, len, ring, room = VotVMPVoice_Story(id)
  P(id, q.pos and string.format("@%.0f %.0f %.0f", q.pos.x, q.pos.y, q.pos.z) or "nowhere", string.format("clear %.2f straight %.3f/%.0f Hz round %.3f/%.0f m ring %.2f s room %.3f", clear or 0, g or 0, cut or 0, ga or 0, len or 0, ring or 0, room or 0), s)
end
