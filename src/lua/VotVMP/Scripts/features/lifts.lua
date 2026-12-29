-- Feature: lifts. The game's lift is a platform held by springs to a point that goes up or down; when the platform falls
-- behind that point, the game takes it for blocked and turns it round. So only one copy may run a lift: the one where the button
-- was pressed. It also takes over everything that lies on it (object_core.lua, `lifts`), so that platform and load are moved by
-- the same computer. On all others the lift does not run at all: the point is put where the running copy says, and the platform
-- comes along like any other thing somebody moves (the table's `hinges`). While nobody uses it the platform is held still
-- everywhere: on its springs it gives way under a load, differently on every copy, and thin things end up below its floor.
-- The keeper of the level puts the presses in order and tells those who come later.
local U = require("util")
local G = require("game")
local T = G.tables
local LIFT, EVERY_MS = 102, 100
local LAG_MS = 100              -- how far behind others are shown (object_core.lua, puppets.lua)

return function(S)
  if not VotVMPObj_Track then return nil end
  local M = { list = nil }
  local K = T.lifts
  local map_of_list, asked_at, told
  local pack, unpack = string.pack, string.unpack

  local function keeping() return S.keeps(G.map_name()) end
  local function forget() M.list, map_of_list, asked_at, told = nil, nil, nil, nil; S.lifts = nil end
  local function platform(l) local c = l.a[K.platform]; c = U.valid(c) and c.ChildActor; return U.valid(c) and c or nil end
  local keep_trail, shift
  local function on_springs(l, on)
    local p = platform(l)
    if p then
      local h, core = VotVMPObj_FromAddress(p:GetAddress()), S.objects and S.objects.core
      VotVMPObj_SetSim(h, on)
      if core and core.by_h[h] then core.by_h[h].sim = on end
    end
    l.springs = on
  end
  local function behind(l)
    local p = platform(l)
    return p and math.abs(p:K2_GetActorLocation().Z - l.a.attach:K2_GetComponentLocation().Z) or 0
  end
  local function find()
    M.list = {}
    for _, a in ipairs(FindAllOf(K.class) or {}) do
      if U.valid(a) then
        local name = a:GetFName():ToString()
        if not name:find("_21474%d+$") then
          local l = { a = a, name = name, turn = 0, runner = 0, was = false }
          M.list[#M.list + 1] = l; M.list[name] = l
        end
      end
    end
  end
  local function message(l)
    return pack("<Bs1BI2BBff", LIFT, l.name, l.runner, l.turn, l.a.dir and 1 or 0, l.a.moving and 1 or 0, l.a.alpha, l.a.attach.RelativeLocation.Z)
  end
  local function tell(l, reliable)
    if keeping() then S.to_level(message(l), nil, 1, reliable) else S.to_keeper(message(l), 1, reliable) end
  end

  -- The copy that ran it is gone: this one goes on with it from where it is.
  local function carry_on(l)
    l.runner, l.turn = S.my_id or 1, (l.turn + 1) & 0xFFFF
    if l.a.moving and not l.looping then
      l.a.moving = false; l.a.dir = not l.a.dir          -- pressing turns it round once more
      VotVMPValue_Call(l.a:GetAddress(), "actionOptionIndex", "action=" .. K.press .. "\31")
      l.looping = true
    end
    l.was = l.a.moving
  end

  local function take_news(l, runner, turn, dir, moving, alpha, z)
    local a = l.a
    l.runner, l.turn = runner, turn
    if l.looping and a.moving then                         -- both pressed: ours runs out by itself, in step with theirs
      a.dir = dir; a.alpha = moving and alpha or (dir and 1 or 0)
    else
      l.looping = false
      a.moving, a.dir, a.alpha = moving, dir, alpha
      a.attach:K2_SetRelativeLocation({ X = 0, Y = 0, Z = z }, false, {}, true)
    end
    l.was = a.moving
  end

  local function receive(from, data)
    local map = G.map_name()
    if not M.list or map_of_list ~= map then return end
    local ok, _, name, runner, turn, dir, moving, alpha, z = pcall(unpack, "<Bs1BI2BBff", data)
    if not ok then return end
    if name == "" then                                     -- somebody who just came
      if from then for _, l in ipairs(M.list) do if U.valid(l.a) then S.to_player(from, message(l), 1, true) end end end
      return
    end
    local l = M.list[name]
    if not l or not U.valid(l.a) or alpha ~= alpha or alpha < -0.1 or alpha > 1.1 or z ~= z or math.abs(z) > 5000 then return end
    if from then
      runner = from
      local newer = (turn - l.turn) & 0xFFFF
      if not (newer > 0 and newer < 0x8000 or newer == 0 and l.runner == from) then S.to_player(from, message(l), 1, true); return end
    elseif runner == S.my_id and turn == l.turn then return end
    take_news(l, runner, turn, dir == 1, moving == 1, alpha, z)
    if from then S.to_level(message(l), from, 1, true) end
  end

  -- Players and things on a lift come over with the height they had on their own copy, where the platform was at another height
  -- than here. How much further the platform is here -> added to what others show.
  function keep_trail(l, now, at)
    local t = l.trail
    if not t or now - t[#t].t > 1500 then t = {}; l.trail = t end
    t[#t + 1] = { t = now, z = at.Z }; l.x, l.y = at.X, at.Y
    if #t > 200 and now - t[100].t > 1000 then l.trail = table.move(t, 101, #t, 1, {}) end
  end
  function shift(id, x, y, z)
    if id == 0 then id = keeping() and S.my_id or S.keeper(map_of_list) and S.keeper(map_of_list).id end        -- things the keeper moves
    for _, l in ipairs(M.list or {}) do
      local t = l.trail
      if t and l.runner ~= id and math.abs(x - l.x) < K.wide and math.abs(y - l.y) < K.wide then
        local now = U.now_ms()
        if now - t[#t].t > 1500 then return 0 end
        local p = S.players[S.mode == "host" and id or 1]
        local _, rtt = VotVMPNet_PeerInfo(S.mode == "host" and p and p.peer or 0)
        local then_ = now - (l.runner == S.my_id and 2 or 1) * LAG_MS - (rtt or 30)
        local was = t[1].z
        for i = #t, 1, -1 do
          if t[i].t <= then_ then
            local a, b = t[i], t[i + 1]
            was = b and a.z + (b.z - a.z) * (then_ - a.t) / math.max(1, b.t - a.t) or a.z
            break
          end
        end
        if z - was > K.low and z - was < K.high then return t[#t].z - was end
      end
    end
    return 0
  end
  require("puppets").lift_shift = shift

  S.add_feature({
    name = "lifts",
    messages = { [LIFT] = { world = true, host = function(_, player, data) receive(player.id, data) end, client = function(data) receive(nil, data) end } },
    on_player_removed = function(p) if M.list then for _, l in ipairs(M.list) do if l.runner == p.id and U.valid(l.a) and keeping() then carry_on(l); tell(l, true) end end end end,
    on_player_map = function(p) if M.list and p.map ~= map_of_list then for _, l in ipairs(M.list) do if l.runner == p.id and U.valid(l.a) and keeping() then carry_on(l); tell(l, true) end end end end,
    on_leaving = forget,
    on_reset = function()
      for _, l in ipairs(M.list or {}) do
        if U.valid(l.a) and G.map_name() == map_of_list then
          if l.a.moving and not l.looping then U.try("lift goes on", carry_on, l) end
          U.try("lift springs", on_springs, l, true)
        end
      end
      forget()
    end,
    on_update = function(now, map)
      if map == "" or map == T.menu_map or not G.local_player() then return end
      if map_of_list ~= map then forget(); map_of_list = map end
      if not M.list then find(); S.lifts = { shift = shift } end
      if #M.list == 0 then return end
      if not keeping() and S.keeper(map) and not told then told = true; S.to_keeper(pack("<Bs1BI2BBff", LIFT, "", 0, 0, 0, 0, 0, 0), 1, true) end
      local n = 0
      for _, l in ipairs(M.list) do
        if not U.valid(l.a) then return forget() end
        local moving, dir = l.a.moving, l.a.dir
        if moving and not l.was then                       -- pressed here
          l.runner, l.turn, l.looping, l.dir, l.next_at = S.my_id, (l.turn + 1) & 0xFFFF, true, dir, now + EVERY_MS
          tell(l, true)
        elseif l.runner == S.my_id then
          if l.was and not moving then l.looping = false; tell(l, true)
          elseif moving and dir ~= l.dir then l.dir = dir; tell(l, true)
          elseif moving and now >= (l.next_at or 0) then l.next_at = now + EVERY_MS; tell(l, false) end
        end
        l.was = moving
        local ours = l.runner == S.my_id
        local springs = moving and l.looping and ours or false
        if l.springs and not springs and ours and not moving and behind(l) > 8 then springs = true end      -- held up by something: it gets there once that is gone
        if l.springs ~= springs and S.objects and S.objects.core and S.objects.core.ready and #S.objects.core.place == 0 then on_springs(l, springs) end
        if moving or now - (l.moved or -1e9) < K.after_ms then
          if moving then l.moved = now end
          local p = platform(l)
          if p then
            local at = p:K2_GetActorLocation()
            keep_trail(l, now, at)
            local h = VotVMPObj_FromAddress(p:GetAddress())
            n = n + 1
            S.lifts[n] = { h = h, moving = moving, mine = l.runner == S.my_id, at = { at.X, at.Y, at.Z }, wide = K.wide, low = K.low, high = K.high }
            -- Something here that another copy moves (in somebody's hands, say) comes a moment behind and holds the platform up: no reason to turn round.
            if moving and l.looping and (not ours or behind(l) < K.behind and S.objects and S.objects.core and S.objects.core.lift_foreign) then l.a.ignoreCheck = true end
          end
        end
      end
      for i = n + 1, #S.lifts do S.lifts[i] = nil end
    end,
  })
  return M
end
