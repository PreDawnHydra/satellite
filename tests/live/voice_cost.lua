-- What voice chat costs per frame, over 300 frames: all of it on the game's thread, and the rays alone
local S = VotVMP.session; local f; for _, x in ipairs(S.features) do if x.name == "voice" then f = x end end
local real, us = f.on_update, VotVMPNet_TimeUs; local all, rays, most, t, n = 0, 0, 0, {}, 0; local t0 = us()
f.on_update = function(now, map) local a = us(); real(now, map); local d = us() - a; n = n + 1; t[n] = d; all = all + d; rays = rays + (S.voice.cost or 0)
  if n == 300 then f.on_update = real; table.sort(t); P(string.format("voice: %.2f ms per frame (rays %.2f, %d of them), worst of a hundred %.2f, worst %.2f, frame %.1f ms, voices %d", all / n / 1000, rays / n / 1000, S.voice.rays or 0, t[297] / 1000, t[300] / 1000, (us() - t0) / n / 1000, #VotVMPVoice_Active() // 2)) end end
