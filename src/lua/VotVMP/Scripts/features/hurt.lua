-- Feature: players can hurt each other. What the game itself lets hurt a player does so between players too: blows with whatever is in
-- the hand are passed on here; shots and blasts are run by every copy for its own player (stage_echo in the sync table).
-- The copy of whoever strikes says who was hit, as it is what they saw; the copy of whoever is hit does the hurting, the game's own way.
local U = require("util")
local P = require("proto")
local H = require("hurt_core")
local G = require("game")
local Puppets = require("puppets")
local T = G.tables
local FAR = 1000                                 -- host: nobody reaches further than this, give or take their way since

return function(S)
  local M = { given = 0, taken = 0 }

  local function strike(p)
    local cam = G.gameplay_statics():GetPlayerCameraManager(p, 0)
    if not U.valid(cam) then return end
    local c, f = cam:K2_GetActorLocation(), cam:GetActorForwardVector()
    local from, dir, reach = { c.X, c.Y, c.Z }, { f.X, f.Y, f.Z }, p[T.blow.reach]
    local figures = {}
    for id, q in pairs(Puppets.list) do
      if q.pos and U.valid(q.actor) and S.players[id] and S.players[id].map == S.players[S.my_id].map and not S.life.dead[id] then
        local low = Puppets.rise(q.stooped or 0)
        figures[#figures + 1] = { id = id, at = { q.pos.x, q.pos.y, q.pos.z - low }, half = T.capsule_half_height - low }
      end
    end
    local hit, far = H.first(from, dir, reach, figures)
    if not hit then return end
    -- not through a wall
    local wall, quiet = {}, { R = 0, G = 0, B = 0, A = 0 }
    if far > 1 and StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):LineTraceSingle(G.controller(), { X = c.X, Y = c.Y, Z = c.Z },
      { X = c.X + f.X * far, Y = c.Y + f.Y * far, Z = c.Z + f.Z * far }, 0, false, { p, Puppets.list[hit.id].actor }, 0, wall, true, quiet, quiet, 0) then return end
    local w = p[T.blow.with]
    local force = w[T.blow.force]
    local d = H.pack(hit.id, math.min(w[T.blow.damage], H.MOST), { f.X * force, f.Y * force, f.Z * force })
    if not H.unpack(d) then return end                                        -- does no harm
    M.given = M.given + 1
    if S.mode == "host" then M.pass(S.my_id, d) else S.send_host(d, P.CH_STATE) end
  end

  local function hurt(by, damage, push)
    local p, q = G.local_player(), Puppets.list[by]
    if not p or S.life.dead[S.my_id] or S.life.is_down() then return end
    M.taken = M.taken + 1
    p:addDamage(q and U.valid(q.actor) and q.actor or p, damage, {}, { X = push[1], Y = push[2], Z = push[3] }, false)
  end

  -- Host: from whoever strikes to whoever is hit. Who struck is put where the other one's number was.
  function M.pass(by, d)
    local id, damage, push = H.unpack(d)
    local a, b = S.players[by], id and S.players[id]
    if not a or not b or id == by or a.map ~= b.map or S.life.dead[by] or S.life.dead[id] then return end
    if a.state and b.state and (a.state.x - b.state.x) ^ 2 + (a.state.y - b.state.y) ^ 2 + (a.state.z - b.state.z) ^ 2 > FAR ^ 2 then return end
    if id == S.my_id then hurt(by, damage, push) elseif b.peer then S.send_to(b.peer, H.pack(by, damage, push), P.CH_STATE) end
  end

  S.add_feature({
    name = "hurt",
    messages = { [H.HURT] = {
      host = function(_, player, d) M.pass(player.id, d) end,
      client = function(d) local by, damage, push = H.unpack(d); if by then hurt(by, damage, push) end end } },
    on_update = function(_, map)
      local n = S.life.swung()
      if n == 0 or map == "" or map == T.menu_map or S.life.is_down() then return end
      local p = G.local_player()
      if p then for _ = 1, math.min(n, 3) do strike(p) end end
    end,
  })
  return M
end
