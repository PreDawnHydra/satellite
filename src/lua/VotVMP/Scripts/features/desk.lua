-- Feature: the signal desk while somebody uses it. What is shared and how is in desk_core.lua; this is the game's side.
-- What is set on the desk (filters, data, modules) is part of the shared values (features/share.lua).
local U = require("util")
local G = require("game")
local D = require("desk_core")
local T = G.tables

return function(S)
  if not VotVMPValue_Get then return nil end
  local M = { core = nil }
  local F = T.signal_fields
  local desk, view, sky, dishes                     -- the desk, the picture of the sky on it, the sky, the big dishes

  local function num(x) return x and 1 or 0 end
  local function near(a, b, far) return math.abs(a - b) <= far end
  local lanes = {}

  -- 1. Where the view is, and the three marks on it
  local target
  local POINTS = { "Coordinate_0", "Coordinate_1", "Coordinate_2", "viewCoordinate" }
  lanes[1] = {
    name = "view", fmt = "<ffffffffB", pace = 80, keys = { 0.05, 0.05, 0.05, 0.05, 0.05, 0.05, 0.05, 0.05, 0.5 },
    read = function()
      local v = {}
      for i, p in ipairs(POINTS) do local at = view[p]; v[2 * i - 1], v[2 * i] = at.X, at.Y end
      v[9] = view.selected
      return v
    end,
    fits = function(v) for i = 1, 8 do if math.abs(v[i]) > 1e6 then return false end end return v[9] <= 3 end,
    apply = function(v, old)
      target = { v = v, from = old, at = U.now_ms() }
      if view.selected ~= v[9] then view.selected = v[9]; view:setCursorOpacity() end
      old[9] = v[9]
      return old
    end,
    follow = function(known)                        -- glides there, instead of jumping from message to message
      if not target then return end
      local k = math.min(1, (U.now_ms() - target.at) / 110)
      for i, p in ipairs(POINTS) do
        local x, y = 2 * i - 1, 2 * i
        known[x] = target.from[x] + (target.v[x] - target.from[x]) * k
        known[y] = target.from[y] + (target.v[y] - target.from[y]) * k
        local at = view[p]
        at.X, at.Y = known[x], known[y]
      end
      if k == 1 then target = nil end
    end,
  }

  -- 2. The scan. Only the copy it was started on carries it out; the others must never get to its end by themselves.
  local NEARLY = 0.8
  lanes[2] = {
    name = "scan", fmt = "<BBffff", pace = 200, keys = { 0.5 },
    read = function() return { num(desk.coord_isPing), desk.coord_pingStage, desk.coord_ping_outer, desk.coord_ping_inner, desk.coord_ping_ping, desk.coord_cooldown } end,
    acts = function(v, old) return v[6] > old[6] + 0.3 end,
    runs = function(v) return v[1] == 1 end,
    fits = function(v) return v[1] <= 1 and v[2] <= 3 and v[6] >= 0 and v[6] < 3600 end,
    apply = function(v)
      v[3], v[4], v[5] = U.clamp(v[3], 0, 1), U.clamp(v[4], 0, 1), U.clamp(v[5], 0, v[2] == 2 and NEARLY or 1)
      if v[1] == 0 then v[2], v[3], v[4], v[5] = 0, 0, 0, 0 end
      desk.coord_pingStage, desk.coord_ping_outer, desk.coord_ping_inner, desk.coord_ping_ping = v[2], v[3], v[4], v[5]
      desk.coord_isPing = v[1] == 1
      if not near(desk.coord_cooldown, v[6], 0.3) then desk.coord_cooldown = v[6] end
    end,
    follow = function(known)
      known[6] = desk.coord_cooldown
      if known[1] == 1 and desk.coord_pingStage == 2 and desk.coord_ping_ping > NEARLY then desk.coord_ping_ping = NEARLY end
    end,
    take_over = function(v) v[1] = 0; lanes[2].apply(v); return v end,
  }

  -- 3. Processing a signal. What its end sets off happens once, on the copy it was started on.
  local want_on, tried_at
  local function start_processing(progress)
    local d = desk.comp_data_0
    if d[F.size] <= 0 or d[F.level] >= 3 then return end       -- what is to be processed has not arrived here yet
    desk:comp_start(progress, {})
  end
  lanes[3] = {
    name = "processing", fmt = "<Bf", pace = 400, keys = { 0.5 },
    read = function() return { num(desk.comp_isDecodeActive), desk.comp_progress } end,
    runs = function(v) return v[1] == 1 end,
    fits = function(v) return v[1] <= 1 and v[2] >= 0 and v[2] <= 100 end,
    apply = function(v)
      local on = desk.comp_isDecodeActive
      want_on, tried_at = nil, U.now_ms()
      if v[1] == 1 and not on then start_processing(math.min(v[2], 98))
      elseif v[1] == 0 and on then desk:comp_stop() end
      desk.comp_progress = v[1] == 1 and math.min(v[2], 98) or v[2]
      S.share.desk_set({ "comp_progress" })
      on = desk.comp_isDecodeActive
      if not on then U.try("progress text", function() desk.widget.text_comp_progress:SetText(FText(string.format("%07.3f%%", v[2]))) end) end      -- the game writes it only while it runs
      if num(on) ~= v[1] then want_on = v[2] end
      return { num(on), v[2] }
    end,
    follow = function(known)
      if want_on and U.now_ms() - tried_at > 500 then
        tried_at = U.now_ms()
        start_processing(math.min(want_on, 98))
        known[1] = num(desk.comp_isDecodeActive)
        if known[1] == 1 then want_on = nil end
      end
      if known[1] == 1 and desk.comp_progress > 98 then desk.comp_progress = 98 end
    end,
  }

  -- 4. Playing what was collected: which one, how loud, with which picture
  lanes[4] = {
    name = "playing", fmt = "<BHBB", pace = 100, keys = { 0.5, 0.5, 0.5, 0.5 },
    read = function() return { num(desk.signalSound:IsPlaying() or desk.isPlayingSignal), math.max(0, desk.play_selectIndex), desk.play_volume, num(desk.visualizerMode) } end,
    fits = function(v) return v[1] <= 1 and v[3] <= 50 and v[4] <= 1 end,
    ends = function(v, old) return v[1] == 0 and old[1] == 1 and v[2] == old[2] and v[3] == old[3] and v[4] == old[4] and desk.play_alpha > 0.9 end,
    apply = function(v, old)
      if v[2] ~= old[2] then desk.play_selectIndex = v[2]; desk.widget:setSignalListPosition() end
      if v[3] ~= old[3] then desk.widget:setSignalVolume(v[3] - old[3]); desk:updVolume() end
      if v[4] ~= old[4] then desk.visualizerMode = v[4] == 1; desk:setCanvas(v[4] == 1); desk:endCanvas() end
      if v[1] ~= old[1] or v[1] == 1 and v[2] ~= old[2] then
        if old[1] == 1 then desk:stopSound() end
        if v[1] == 1 then desk:playSignal() end
      end
      return lanes[4].read()
    end,
  }

  -- 5. The download runs on every copy; where it has got to is what the keeper's copy says.
  local LOADING = { "DL_resDetecPercent", "DL_frData", "DL_poData", "DL_poFilterOffset", "DL_FrFilterOffset" }
  lanes[5] = {
    name = "download", fmt = "<s1ffffff", pace = 1000, keys = {}, keeper_only = true,
    read = function()
      local d = desk.DL_SignalDownloadDLData
      local v = { d[F.object]:ToString(), d[F.decoded] }
      for i, f in ipairs(LOADING) do v[i + 2] = desk[f] end
      return v
    end,
    runs = function(v) return v[1] ~= "None" end,
    apply = function(v, old)
      if v[1] ~= old[1] or v[1] == "None" then return end
      local d = desk.DL_SignalDownloadDLData
      if not near(v[2], old[2], 0.002 * d[F.size]) or v[2] >= d[F.size] then d[F.decoded] = v[2] end
      for i, f in ipairs(LOADING) do if not near(v[i + 2], old[i + 2], 0.01) then desk[f] = v[i + 2] end end
      S.share.desk_set({ "DL_SignalDownloadDLData", "DL_resPercent", "DL_poFilterOffset", "DL_FrFilterOffset" })
    end,
  }

  -- 6. Turning the big dishes after a scan. They take a little longer or shorter on every copy; what was found is
  -- taken over when those of whoever scanned have stopped.
  local turning, aim = false, nil
  local function looks()
    local at, l = dishes[1]:K2_GetActorLocation(), dishes[1].lookAt
    return { l.X - at.X, l.Y - at.Y, l.Z - at.Z }
  end
  local function any_moving() for _, d in ipairs(dishes) do if d.isMoving then return true end end return false end
  local function turn()
    for _, d in ipairs(dishes) do d:startMovingTo({ X = aim[1], Y = aim[2], Z = aim[3] }) end
    local l = looks()
    if near(l[1], aim[1], 5) and near(l[2], aim[2], 5) and near(l[3], aim[3], 5) then aim = nil end
  end
  local function found()
    turning = false
    VotVMPStage_Bypass(true); U.try("dishes stopped", function() desk:dishesStop() end); VotVMPStage_Bypass(false)
  end
  lanes[6] = {
    name = "dishes", fmt = "<Bfff", pace = 100, keys = { 0.5, 5, 5, 5 },
    read = function()
      if not dishes[1] then return nil end
      local l = aim or looks()
      return { num(turning), l[1], l[2], l[3] }
    end,
    fits = function(v) return v[1] <= 1 and math.abs(v[2]) < 1e7 and math.abs(v[3]) < 1e7 and math.abs(v[4]) < 1e7 end,
    apply = function(v, old)
      turning = v[1] == 1
      if not (near(v[2], old[2], 5) and near(v[3], old[3], 5) and near(v[4], old[4], 5)) then aim = { v[2], v[3], v[4] }; turn() end
    end,
    follow = function() if aim and not any_moving() then turn() end end,
    take_over = function(v) if turning and not any_moving() then found(); v[1] = 0 end return v end,
  }
  function M.dishes_stopped()
    local l = M.core and M.core:lane("dishes")
    if not l or M.core:leads(l) then found() end
  end

  -- 7. How well the dishes are set. They get worse by themselves: that counts on the keeper's copy. Somebody sets one right.
  local set_now, set_at = nil, -1e9
  lanes[7] = {
    name = "settings", fmt = "", pace = 1000, keys = {}, keeper_only = true,
    read = function()
      local now = U.now_ms()
      if set_now and now - set_at < 500 then return set_now end
      set_now, set_at = {}, now
      for i, d in ipairs(dishes) do set_now[i] = math.floor(U.clamp(d.calibration, 0, 1) * 200 + 0.5) end
      return set_now
    end,
    up = function(v, old) for i, x in ipairs(v) do if x > old[i] + 1 then return true end end return false end,
    apply = function(v, old)
      for i, d in ipairs(dishes) do if math.abs(v[i] - old[i]) > 1 then d.calibration = math.min(1, v[i] / 200) end end
      set_now = nil
    end,
  }

  -- 8. The log. During a scan and while the desk cools down after it, every copy writes the progress into it by itself:
  -- then that of whoever scanned counts.
  local shown, covered
  local function write_log(text)
    local before, last = text:match("^(.*\r\n)([^\r\n]*)\r\n$")
    desk.coord_coordLog2Text = before or ""
    desk:writeToCoordLog_2(last or text:gsub("[\r\n]+$", ""))
    shown = desk.coord_coordLog2Text:ToString()
  end
  lanes[8] = {
    name = "log", fmt = "<s2", pace = 500, keys = { 0 },
    read = function()
      if shown and (desk.coord_isPing or desk.coord_cooldown > 0) and not M.core:leads(M.core:lane("scan")) then covered = true; return { shown } end
      if covered then covered = false; write_log(shown) end            -- without what this copy wrote meanwhile
      return { desk.coord_coordLog2Text:ToString() }
    end,
    fits = function(v) return #v[1] <= 4000 end,
    apply = function(v)
      write_log(v[1])
      return { shown }
    end,
  }

  local function collect(gm)
    desk = gm.analogPanels
    sky = gm.master_spaceRenderer
    if not U.valid(desk) or not U.valid(desk.widget) or not U.valid(sky) or not U.valid(desk.signalSound) then return false end
    view = desk.widget.ui_coordinates
    if not U.valid(view) then return false end
    dishes, target, want_on, aim, turning, set_now, shown, covered = {}, nil, nil, nil, false, nil, nil, nil
    gm.dishs:ForEach(function(_, e) local d = e:get(); if U.valid(d) then dishes[#dishes + 1] = d end end)
    lanes[7].fmt, lanes[7].keys = "<" .. ("B"):rep(#dishes), {}
    for i = 1, #dishes do lanes[7].keys[i] = 1 end
    return true
  end

  local map_of_core, kept, keeping
  local function stop() M.core, map_of_core, kept, desk, view, sky, dishes = nil, nil, nil, nil, nil, nil, nil end
  local function send(to, data, except)
    if not keeping then S.to_keeper(data) elseif to == "all" then S.to_level(data, except) else S.to_player(to, data) end
  end
  local messages = {}
  for _, kind in ipairs({ D.LANE, D.ASK }) do
    messages[kind] = {
      world = true,
      host = function(_, player, data) if M.core then M.core:receive(player.id, data, U.now_ms()) end end,
      client = function(data)
        if not M.core then return end
        if kind == D.ASK and not keeping then M.core:answered() else M.core:receive(nil, data, U.now_ms()) end
      end,
    }
  end

  S.add_feature({
    name = "desk", messages = messages, on_leaving = stop, on_reset = stop,
    on_keeper = function(map) if map == map_of_core then stop() end end,
    on_player_removed = function(p) if M.core then M.core:player_gone(p.id) end end,
    on_player_map = function(p) if M.core and p.map ~= map_of_core then M.core:player_gone(p.id) end end,
    on_update = function(now, map)
      local gm = G.gamemode()
      if M.core and (S.keeper(map) ~= kept or map ~= map_of_core or not gm or not U.valid(desk)) then stop() end
      if not G.local_player() or map == T.menu_map or map == "" or not gm or not S.keeper(map) then return end
      if not M.core then
        if now - (M.looked_at or -1e9) < 1000 then return end
        M.looked_at = now
        if not collect(gm) then return end
        map_of_core, kept = map, S.keeper(map)
        keeping = kept.id == S.my_id
        M.core = D.new({ me = S.my_id, keeper = keeping, world = { lanes = lanes }, send = send, log = U.log })
      end
      M.core:update(now)
      -- a scan started here sounds here and there alike, to its end
      if VotVMPStage_Sounding and desk.coord_isPing and now - (M.sounded or 0) > 500 and M.core:leads(M.core:lane("scan")) then
        M.sounded = now
        VotVMPStage_Sounding(desk:GetAddress(), G.local_player():GetAddress(), 1500)
      end
    end,
  })
  return M
end
