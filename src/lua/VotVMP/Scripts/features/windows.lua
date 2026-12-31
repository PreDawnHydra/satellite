-- Feature: dirt on the big window, and wiping it off. The window is a picture that is painted on: a sponge or mop paints clean
-- strokes, and every two minutes the game adds a splash of dirt at a random place. Every stroke of a player goes through the
-- keeper of the level to the others, who paint the same one. The random splashes are made by the keeper alone.
local U = require("util")
local P = require("proto")
local G = require("game")
local T = G.tables
local STROKES, ASK = 107, 108
local EVERY_MS, REMEMBER_MS, MOST = 100, 120000, 64

return function(S)
  if not VotVMPDraw_Watch then return nil end
  local K = T.windows
  local M = { painted = 0 }
  local list, watched                            -- name -> window; the keeper this was set up for
  local sent_at, splash_at, asked = 0, nil, false
  local late, past = {}, {}                      -- cannot be painted right now; keeper: strokes of the last minutes, for who joins
  local rnd = math.random

  local function pack(name, s) return string.pack("<s1s1ffffff", name, s[1], table.unpack(s, 2, 7)) end
  -- The game paints only one thing at a time: not while a signal is played, and not while this player draws on a sheet of paper.
  local function busy()
    local a = G.gamemode()[K.busy[1]]
    return U.valid(a) and a[K.busy[2]] or S.pictures and S.pictures.page_open()
  end
  local function paint(name, s)
    local w = list[name]
    if not w or not U.valid(w) or not G.asset(s[1]) then return end
    if VotVMPDraw_Stroke(w:GetAddress(), table.unpack(s, 1, 7)) then M.painted = M.painted + 1 end
  end
  local function timer(w, on)
    local lib = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    if on then lib:K2_SetTimer(w, K.splash, K.splash_every, true, 0, 0) else lib:K2_ClearTimer(w, K.splash) end
  end
  local function stop()
    if list then
      VotVMPDraw_Watch("", "")
      for _, w in pairs(list) do if U.valid(w) then U.try("window", timer, w, true) end end
    end
    list, watched, splash_at, asked, late, past = nil, nil, nil, false, {}, {}
  end
  local function start()
    list = {}
    for _, w in ipairs(FindAllOf(K.class) or {}) do
      if U.valid(w) then local n = w:GetFName():ToString(); if not n:find("^Default__") then list[n] = w; timer(w, false) end end
    end
    if next(list) then G.asset((K.brush:gsub(":.*", ""))) end                  -- there may be no sponge in the world yet
    if next(list) and not VotVMPDraw_Watch(K.brush, K.canvas) then U.log("windows: wiping cannot be seen in this version of the game") end
  end

  local function remember(d, now)
    past[#past + 1] = { at = now, d = d }
    while past[1] and now - past[1].at > REMEMBER_MS do table.remove(past, 1) end
  end
  -- count u8, then the strokes
  local function read(d)
    local ok, t = pcall(function()
      local n, pos = d:byte(2), 3
      local t = {}
      for i = 1, math.min(n, MOST) do
        local name, s = nil, {}
        name, s[1], s[2], s[3], s[4], s[5], s[6], s[7], pos = string.unpack("<s1s1ffffff", d, pos)
        for k = 2, 7 do if s[k] ~= s[k] or math.abs(s[k]) > 1e5 then error("number") end end
        if not s[1]:match("^/Game/[%w_/%-]+%.[%w_%-]+$") then error("brush") end
        t[i] = { name, s }
      end
      return t
    end)
    return ok and t or {}
  end
  local function take(d)
    if not list or not G.local_player() then return end
    for _, e in ipairs(read(d)) do if #late < 2000 then late[#late + 1] = e end end
  end

  S.add_feature({
    name = "windows",
    messages = {
      [STROKES] = { world = true,
        host = function(_, player, d) if list and #read(d) > 0 then take(d); remember(d, U.now_ms()); S.to_level(d, player.id, P.CH_STATE) end end,
        client = take },
      [ASK] = { world = true, host = function(_, player) for _, e in ipairs(past) do S.to_player(player.id, e.d, P.CH_STATE) end end },
    },
    on_reset = stop, on_leaving = stop,
    on_update = function(now, map)
      local keeper = map ~= "" and map ~= T.menu_map and G.local_player() and S.keeper(map) or nil
      if watched and keeper ~= watched then stop() end
      if not keeper then return end
      if not list then watched = keeper; start() end
      if not next(list) then return end
      local keeps = S.keeps(map)
      if not keeps and not asked then asked = true; S.to_keeper(string.char(ASK), P.CH_STATE) end
      if late[1] and not busy() then
        for _ = 1, 8 do local e = table.remove(late, 1); if not e then break end paint(e[1], e[2]) end
      end
      if now - sent_at >= EVERY_MS then
        sent_at = now
        local t = {}
        while #t < MOST do
          local at, material, col, opac, x, y, size = VotVMPDraw_Take()
          if not at then break end
          for name, w in pairs(list) do if U.valid(w) and w:GetAddress() == at then t[#t + 1] = pack(name, { material, col, opac, x, y, size, 0 }) end end
        end
        if #t > 0 then
          local d = string.char(STROKES, #t) .. table.concat(t)
          if keeps then remember(d, now); S.to_level(d, nil, P.CH_STATE) else S.to_keeper(d, P.CH_STATE) end
        end
      end
      if keeps then
        splash_at = splash_at or now + K.splash_every * 1000
        if now >= splash_at and not busy() then
          splash_at = now + K.splash_every * 1000
          for name, w in pairs(list) do
            local size = 10 + rnd() * 190
            local s = { K.dirt, 0, -1, rnd() * (w.size.X + 200) - size / 2, rnd() * (w.size.Y + 200) - size / 2, size, rnd() * 360 }
            paint(name, s)
            local d = string.char(STROKES, 1) .. pack(name, s)
            remember(d, now); S.to_level(d, nil, P.CH_STATE)
          end
        end
      else splash_at = nil end
    end,
  })
  -- A window is open for painting (the game closes it a moment after the last stroke).
  function M.painting()
    for _, w in pairs(list or {}) do if U.valid(w) and w[K.open] then return true end end
    return false
  end
  function M.splash_now() splash_at = 0 end      -- for tests
  return M
end
