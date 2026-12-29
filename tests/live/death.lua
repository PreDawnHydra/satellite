-- Logs what happens to the local player from now on, one line per change. Results in DEATHLOG.
DEATHLOG = {}
local last, t0 = "", require("util").now_ms()
DEV_LOOP(function()
  local G = VotVMP.game; local gm = G.gamemode(); local p = G.local_player()
  local s = "map=" .. G.map_name()
  if p and gm then
    local ss = gm.saveSlot
    s = s .. string.format(" dead=%s rag=%s input=%s health=%.0f/%.0f red=%s paused=%s pawn=%s", tostring(p.dead), tostring(p.isRagdoll), tostring(p.bIsCrouched ~= nil and p:IsActorTickEnabled()),
      ss.health, ss.maxHealth, tostring(gm.redScreen:IsValid() and gm.redScreen:IsInViewport()), tostring(G.gameplay_statics():IsGamePaused(p)), tostring(G.controller().Pawn:IsValid()))
  end
  if s ~= last then last = s; if #DEATHLOG < 200 then DEATHLOG[#DEATHLOG + 1] = string.format("%6.2f %s", (require("util").now_ms() - t0) / 1000, s) end end
  return false end)
P("logging")
