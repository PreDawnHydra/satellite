-- Feature: nobody falls out of the world for good. Below a certain depth the engine removes whatever falls, and a player
-- without a body can do nothing any more, not even die and come back the next morning. Shortly before that they are put
-- back where they last stood.
local U = require("util")
local G = require("game")
local MARGIN = 3000                  -- further than anybody falls between two looks
local EVERY_MS = 1000

return function(S)
  local depth, of_map, stood, looked_at = nil, nil, nil, 0
  S.add_feature({
    name = "rescue",
    on_reset = function() depth, of_map, stood = nil, nil, nil end,
    on_update = function(now, map)
      if map ~= of_map then depth, of_map, stood = nil, map, nil end
      local p = G.local_player()
      if not p then return end
      local at = G.my_place()
      if not at then return end
      if not depth then
        local settings = p:GetWorld().PersistentLevel.WorldSettings
        depth = U.valid(settings) and settings.KillZ or -1048575
      end
      if at[3] < depth + MARGIN and stood then
        U.log("rescue: fell out of the world, back to where they last stood")
        p.CharacterMovement:StopMovementImmediately()
        p:K2_SetActorLocation({ X = stood[1], Y = stood[2], Z = stood[3] + 5 }, false, {}, true)
      elseif now - looked_at > EVERY_MS then
        looked_at = now
        if p.CharacterMovement.MovementMode == 1 and at[3] > depth + 2 * MARGIN then stood = at end      -- 1 = walking
      end
    end,
  })
end
