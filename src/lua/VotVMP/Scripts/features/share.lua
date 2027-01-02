-- Feature: what belongs to everybody besides the objects in the world: money, mail, orders, upgrades, tasks, collected
-- signals. The list is in the sync table (shared_values), the logic in share_core.lua.
local U = require("util")
local P = require("proto")
local Sh = require("share_core")
local G = require("game")
local Drift = require("drift")
local T = G.tables

return function(S)
  if not VotVMPValue_Get then return nil end
  local M = { core = nil, level = nil }
  local ASK_AGAIN_MS = 5000
  local US = "\31"
  local where = {}
  for _, f in ipairs(T.shared_values) do where[f.name] = f.where end

  local function holder(name)
    local gm = G.gamemode()
    if not gm then return nil end
    local w = where[name]
    if w == "sky" and not U.valid(M.sky) then M.sky = FindFirstOf(T.sky_class) end
    local o = w == "mode" and gm or w == "sky" and M.sky or w == "desk" and gm.analogPanels or gm.saveSlot
    return U.valid(o) and o:GetAddress() or nil
  end

  local W = {}
  function W.get(name)
    local o = holder(name)
    if not o then return nil end
    if where[name] == "desk" then return W.desk(o) end
    local kind, text = VotVMPValue_Get(o, name)
    if not kind then return nil end
    if kind == "one" then return { text } end
    local t = {}
    for e in text:gmatch("([^" .. US .. "]*)" .. US) do t[#t + 1] = e end
    return t
  end
  -- The desk works by itself on every copy (downloading, processing); only what somebody does to it counts.
  local desk, told = {}, {}                -- field -> what drift.lua remembers of it; what it was last set to from outside
  local function field_of(e) return e:match("^([%w_ ]+)=") or "" end
  function W.desk(o)
    local text, now, t = VotVMPValue_Ask(o, T.desk_get), U.now_ms(), {}
    if not text then return nil end
    for e in text:gmatch("([^" .. US .. "]*)" .. US) do
      local k = field_of(e)
      local lane = false                         -- how far what runs has come: features/desk.lua tells, one of both is enough
      for _, pat in ipairs(S.desk and T.desk_running or {}) do lane = lane or k:find(pat) ~= nil end
      if not lane then
        if not desk[k] then desk[k] = Drift.new(e, now, Drift.split_any) end
        t[#t + 1] = Drift.look(desk[k], e, now)
      end
    end
    return t
  end
  -- "(a=1,b=(x=2,y=3))" -> the same as entries, each followed by US
  local function parts(text)
    local t, depth, from, quoted = {}, 0, 2, false
    for i = 2, #text - 1 do
      local c = text:sub(i, i)
      if c == '"' and text:sub(i - 1, i - 1) ~= "\\" then quoted = not quoted
      elseif not quoted then
        if c == "(" then depth = depth + 1 elseif c == ")" then depth = depth - 1
        elseif c == "," and depth == 0 then t[#t + 1] = text:sub(from, i - 1); from = i + 1 end
      end
    end
    t[#t + 1] = text:sub(from, #text - 1)
    -- names and texts are in quotes inside a record, but not when they are set one by one
    for i, e in ipairs(t) do t[i] = e:gsub('^([%w_ ]+=)"(.*)"$', "%1%2") end
    return table.concat(t, US) .. US
  end
  local function set_desk(o, entries)
    local text = VotVMPValue_Ask(o, T.desk_get)
    local new, any = {}, false
    for _, e in ipairs(entries) do
      local k = field_of(e)
      if told[k] ~= e then
        if desk[k] and desk[k].text ~= e then new[k] = e; any = true end          -- otherwise it is how it stands here already
        told[k] = e
      end
    end
    if any then
      local all = {}
      for e in text:gmatch("([^" .. US .. "]*)" .. US) do all[#all + 1] = new[field_of(e)] or e end      -- what runs goes on from where it is
      -- The game takes over such a record as if it loaded a save: it would go on processing what has just been finished,
      -- and download a signal the dishes are still turning to. Both are kept from it and set afterwards.
      local later, progress = {}, nil
      for i = #all, 1, -1 do
        local k, v = all[i]:match("^([%w_ ]+)=(.*)$")
        if k and k:find("^comp_progress") then progress = tonumber(v); table.remove(all, i)
        elseif k and k:find("^coord_signalData") then later.signal = v; later.at = i
        elseif k and k:find("^DL_SignalDownloadDLData") then later.idle = not v:find(T.signal_fields.object .. '="?[%w_]') or v:find(T.signal_fields.object .. '="?None') ~= nil end
      end
      if later.idle and later.signal then table.remove(all, all[later.at] and field_of(all[later.at]):find("^coord_signalData") and later.at or later.at - 1) end
      all = table.concat(all, US)
      VotVMPValue_Tell(o, T.desk_set, all, #all)
      local d = G.gamemode().analogPanels
      if progress then d.comp_progress = progress end
      if later.idle and later.signal then 
        local record = parts(later.signal)
        VotVMPValue_Set(o, "coord_signalData", record, #record)
        d:downloadTexts()
      end
      for k in pairs(new) do desk[k] = nil end
    end
    return W.desk(o)
  end

  -- features/desk.lua has set these numbers itself: not somebody's doing
  function M.desk_set(fields) for k in pairs(desk) do for _, f in ipairs(fields) do if k:find(f, 1, true) == 1 then desk[k] = nil end end end end

  function W.set(name, entries)
    if where[name] == "desk" then return set_desk(holder(name), entries) end
    local text = table.concat(entries, US)
    if not VotVMPValue_Set(holder(name), name, text, #text) then U.log("share: could not take over %s", name) end
    return W.get(name)
  end

  -- Screens that show these values are told, as the game itself does it.
  local show = {}
  local function computer() local l = G.gamemode().laptop; return U.valid(l) and l or nil end
  function show.Points(gm) gm.playerInterface.text_points:SetText(FText(tostring(gm.saveSlot.Points))); local c = computer(); if c then c:upd() end end
  function show.emails() local c = computer(); if c then c:updEmails() end end
  function show.orders() local c = computer(); if c then c:genStoreCart() end end
  function show.upgrades(gm) gm:upgraded(); local c = computer(); if c then c:upd() end end
  function show.advancements() local c = computer(); if c then c:updAdvs() end end
  function show.savedSignals_0(gm)
    if U.valid(gm.analogPanels) and U.valid(gm.analogPanels.widget) then gm.analogPanels.widget["Create Signal List"](gm.analogPanels.widget) end
    local c = computer(); if c then c:genSignalList() end
  end
  function show.signals() M.sky:generate() end
  function W.refresh(name) if show[name] then U.try("show " .. name, show[name], G.gamemode()) end end
  function W.happened(name, steps, from)
    if name ~= "orders" or from == S.my_id or not S.keeps(G.map_name()) then return end
    -- somebody else ordered: the delivery is flown on the copy that keeps the main world
    local drone, first = G.gamemode().drone, W.get("orders")[1]
    if not U.valid(drone) then return end
    for _, s in ipairs(steps) do
      if s[1] == "+" and first then U.try("order", function() VotVMPValue_Call(drone:GetAddress(), "sendShop", "order=" .. first) end); return end
    end
  end

  -- Most of it is the same for everybody wherever they are, and the host puts the changes in order (M.core). What only
  -- exists in a level, or is changed by the level's own clock, goes by the keeper of that level (M.level).
  local everywhere, in_level = {}, {}
  for _, f in ipairs(T.shared_values) do table.insert((f.where or f.kind == "host") and in_level or everywhere, f) end
  local level = { fields = in_level }           -- kept: the keeper it was started with
  local all = { fields = everywhere }
  local queue = {}                              -- host: what came while a level was being loaded here

  local function clear() for k in pairs(desk) do desk[k] = nil end for k in pairs(told) do told[k] = nil end end
  local function stop_level() M.level, M.sky, level.kept, level.ready = nil, nil, nil, nil; clear() end
  local function stop() stop_level(); M.core, all.map, all.ready = nil, nil, nil; queue = {} end

  local function send_all(to, data)
    if S.mode ~= "host" then return S.send_host(data) end
    if to == "all" then S.broadcast(data) else local p = S.players[to]; if p and p.peer then S.send_to(p.peer, data) end end
  end
  local function send_level(to, data)
    if not level.host then S.to_keeper(data) elseif to == "all" then S.to_level(data) else S.to_player(to, data) end
  end
  local ASK, ASK_LEVEL = string.char(Sh.ASK), string.char(Sh.LEVEL + 2)

  local messages = {}
  for i, kind in ipairs({ Sh.OP, Sh.FULL, Sh.ASK }) do
    messages[kind] = {
      host = function(_, player, data)
        if not M.core then return end
        if all.away then queue[#queue + 1] = { player.id, data } else M.core:receive(player.id, data, U.now_ms()) end
      end,
      client = function(data)
        if not M.core then return end
        if kind == Sh.ASK then all.ready = true; U.log("share: %d values in step", #everywhere) else M.core:receive(nil, data, U.now_ms()) end
      end,
    }
    messages[Sh.LEVEL + i - 1] = {
      world = true,
      host = function(_, player, data) if M.level and level.host then M.level:receive(player.id, data, U.now_ms()) end end,
      client = function(data)
        if not M.level or level.host then return end
        if kind == Sh.ASK then level.ready = true; U.log("share: %d values of this level in step", #in_level) else M.level:receive(nil, data, U.now_ms()) end
      end,
    }
  end

  local function update_all(now, map)
    if M.core and map ~= all.map then
      if S.mode == "client" then M.core = nil
      else
        M.core:renew()
        all.map, all.away = map, false
        local waiting = queue
        queue = {}
        for _, m in ipairs(waiting) do M.core:receive(m[1], m[2], now) end
      end
    end
    if not M.core then
      all.map, all.asked_at, all.ready, all.away = map, now, S.mode == "host", false
      M.core = Sh.new({ host = all.ready, me = S.my_id, world = W, send = send_all, fields = everywhere, log = U.log })
      if not all.ready then S.send_host(ASK)
      else for id, p in pairs(S.players) do if p.peer then M.core:receive(id, ASK, now) end end end
      return
    end
    if not all.ready and now - all.asked_at > ASK_AGAIN_MS then all.asked_at = now; S.send_host(ASK) end
    M.core:update(now)
  end
  local function update_level(now, map)
    if M.level and S.keeper(map) ~= level.kept then stop_level() end
    if not M.level then
      level.kept = S.keeper(map)
      if not level.kept then return end
      level.host = level.kept.id == S.my_id
      level.asked_at, level.ready = now, level.host
      M.level = Sh.new({ base = Sh.LEVEL, host = level.host, me = S.my_id, world = W, send = send_level, fields = in_level, log = U.log })
      if not level.host then S.to_keeper(ASK_LEVEL) end
      return
    end
    if not level.ready and now - level.asked_at > ASK_AGAIN_MS then level.asked_at = now; S.to_keeper(ASK_LEVEL) end
    M.level:update(now)
  end

  S.add_feature({
    name = "share", messages = messages, on_leaving = stop, on_reset = stop,
    on_keeper = function() if M.level and S.keeper(G.map_name()) ~= level.kept then stop_level() end end,
    on_update = function(now, map)
      local gm = G.gamemode()
      if not G.local_player() or map == T.menu_map or map == "" or not gm or not U.valid(gm.saveSlot) then
        if map == T.menu_map then stop() end                -- another save may be loaded next
        if M.level then stop_level() end
        if M.core and S.mode == "host" then all.away, all.map = true, nil end
        return
      end
      update_all(now, map)
      update_level(now, map)
    end,
  })
  return M
end
