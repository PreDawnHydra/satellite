-- How long the object sync takes per frame, over 200 frames, and which objects keep it busy.
local c = VotVMP.session.objects.core
local real, n, t, frames0, clock = c.update, 0, 0, require("util").now_ms(), os.clock
c.update = function(self, now) local a = clock(); real(self, now); t = t + (clock() - a); n = n + 1
  if n == 60 then c.update = nil
    local act = {}; for id, o in pairs(self.active) do act[#act + 1] = id .. ":" .. o.mode end
    P(string.format("sync %.2f ms per frame, frame time %.1f ms, active: %s", t / n * 1000, (require("util").now_ms() - frames0) / n, table.concat(act, " "))) end end
