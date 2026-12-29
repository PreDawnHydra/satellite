-- Listener: seven more players around, all bodies walking in circles; on the host (HOST = true) everything said is said by them too.
local S = VotVMP.session; local Pup = require("puppets"); local U = require("util"); local P_ = require("proto")
if HOST then
  local real = S.send_to
  S.send_to = function(peer, data, ch, rel) if data:byte(1) == 92 then for id = 3, 9 do real(peer, data:sub(1, 1) .. string.char(id) .. data:sub(3), ch, rel) end end return real(peer, data, ch, rel) end
  P("host repeats every voice seven times"); return
end
local l = VotVMP.game.local_player():K2_GetActorLocation(); local map = VotVMP.game.map_name(); local n = 0
for id = 3, 9 do S.players[id] = { id = id, name = "Extra" .. id, skin = "", map = map }; Pup.add(id, "Extra" .. id, ""); Pup.set_map(id, map) end
DEV_LOOP(function() n = n + 1; if n % 3 ~= 0 then return end
  for id = 3, 9 do local a = n / 200 + id; Pup.push_state(id, { t = U.now_ms(), x = l.X + math.cos(a) * id * 60, y = l.Y + math.sin(a) * id * 60, z = l.Z, yaw = 0, pitch = 0, vx = 0, vy = 0, vz = 0, flags = 0, body = 0 }) end end)
P("seven more")
