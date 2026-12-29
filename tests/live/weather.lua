-- One line with everything about the weather on this copy.
local gm = VotVMP.game.gamemode(); local c = gm.daynightCycle; local w = gm.directionalWind
local fogs = {}
for _, f in ipairs(FindAllOf("weatherFogController_C") or {}) do if f:IsValid() and f:IsActorTickEnabled() then
  fogs[#fogs + 1] = string.format("{t=%.1f a=%.3f d=%.0f ph=%.2f perm=%s/%s s=%.2f}", f.Time, f.Alpha, f.Duration, f.fogPhase, tostring(f.permanent), tostring(f.permafog), f.Strength) end end
local l = w:IsValid() and w.windTarget:K2_GetComponentLocation() or { X = 0, Y = 0, Z = 0 }
local r = w:IsValid() and w:K2_GetActorRotation() or { Yaw = 0 }
P(string.format("WX raining=%s rain=%.2f strength=%.2f lightning=%.2f stop=%.2f windspeed=%.2f snow=%s season=%d prob=%.2f/%.2f permanent=%s/%s thick=%.3f density=%.5f clouds=%.1f wind yaw=%.0f speed=%.1f str=%.2f fog=%s",
  tostring(c.isRaining), c.rain, c.rainStrength, c.rainLightningChance, c.rainDeactivateChance, c.rainWindSpeed, tostring(c.isSnow), gm.currentSeason,
  c.rainProbability, c.fogProbability, tostring(c.permanentRain), tostring(c.permanentFog), c.thickFog, c.finalFogDensity, c.cloudsTimer, r.Yaw,
  w:IsValid() and w.windSpeed_total or -1, w:IsValid() and w.windStrength_total or -1, #fogs > 0 and table.concat(fogs) or "none"))
