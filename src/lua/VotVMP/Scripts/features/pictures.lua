-- Feature: photos, printed photos and drawings are the same for everybody, wherever they are. See pictures_core.lua.
local U = require("util")
local P = require("proto")
local Pc = require("pictures_core")
local G = require("game")
local T = G.tables

return function(S)
  if not VotVMPPic_Count then return nil end
  local M = { core = nil }
  local kinds = T.pictures
  local of                                       -- address of the save the lists are in
  local photos_changed_at
  local mine_till = {}                           -- place of a drawing -> until when this player's changes to it count
  local W = {}

  function W.count(k) return VotVMPPic_Count(of, kinds[k].name) or 0 end
  function W.sum(k, i) return VotVMPPic_Sum(of, kinds[k].name, i) end
  function W.get(k, i) return VotVMPPic_Get(of, kinds[k].name, i) end
  function W.users(k, i)
    local t = {}
    for _, kind in ipairs(kinds) do
      if kind.shown_by and (kind == kinds[k] or kind.goes_with == k) then
        for _, a in ipairs(FindAllOf(kind.shown_by) or {}) do if U.valid(a) and a.index == i then t[#t + 1] = { a = a, kind = kind } end end
      end
    end
    return t
  end
  local function show(u)
    if not U.valid(u.a) then return end
    if u.kind.show then u.a[u.kind.show](u.a) else u.a[u.kind.run](u.a, u.kind.from) end
  end
  local to_show = {}                             -- drawings that have to wait: the game paints only one thing at a time
  function M.page_open()
    for _, kind in ipairs(kinds) do
      local page = kind.page and G.gamemode()[kind.page] or nil
      if page and U.valid(page) and U.valid(page[kind.page]) then return true end
    end
    return false
  end
  local function show_soon(u)
    if u.kind.page and (S.windows and S.windows.painting() or M.page_open()) then to_show[#to_show + 1] = u else U.try("showing a picture", show, u) end
  end
  function W.move(users, i) for _, u in ipairs(users) do if U.valid(u.a) then u.a.index = i; show_soon(u) end end end
  function W.set(k, i, bytes)
    local kind = kinds[k]
    if not VotVMPPic_Set(of, kind.name, i, bytes, #bytes) then return end
    if kind.textures then
      VotVMPPic_Texture(of, kind.name, i, G.gamemode():GetAddress(), kind.textures)
      photos_changed_at = U.now_ms()
    end
    if kind.shown_by then
      for _, a in ipairs(FindAllOf(kind.shown_by) or {}) do if U.valid(a) and a.index == i then show_soon({ a = a, kind = kind }) end end
    end
  end
  function W.mine(k, i) return not kinds[k].page or (mine_till[i] or 0) > U.now_ms() end

  local function stop() M.core, of, mine_till, photos_changed_at, to_show = nil, nil, {}, nil, {} end
  local function send(to, d) if to then S.send_to(to, d, P.CH_FILE) else S.send_host(d, P.CH_FILE) end end

  local looked = 0
  local function drawing(now)
    if now - looked < 300 then return end
    looked = now
    for k, kind in ipairs(kinds) do
      local page = kind.page and G.gamemode()[kind.page] or nil
      local paper = U.valid(page) and page[kind.page] or nil
      if U.valid(paper) then
        mine_till[paper.index] = now + 4000
        local h = VotVMPObj_FromAddress(paper:GetAddress())
        if h ~= 0 then VotVMPObj_GetData(h) end            -- the game puts the drawing into the save when it is asked for the record
      end
      if kind.page then for i, till in pairs(mine_till) do if till > now then M.core:hurry(k, i, now) else mine_till[i] = nil end end end
    end
  end

  local early = {}                               -- host: said by players before this copy was ready
  local messages = {}
  for n = Pc.BEGIN, Pc.HELLO do
    messages[n] = {
      host = function(peer, _, d)
        if M.core then M.core:receive(peer, d, U.now_ms()) elseif #early < 4096 then early[#early + 1] = { peer, d } end
      end,
      client = function(d) if M.core then M.core:receive(nil, d, U.now_ms()) end end,
    }
  end
  S.add_feature({
    name = "pictures", messages = messages, on_reset = function() stop(); early = {} end, on_leaving = stop,
    on_player_removed = function(p)
      if M.core and p.peer then M.core:player_gone(p.peer) end
      for i = #early, 1, -1 do if early[i][1] == p.peer then table.remove(early, i) end end
    end,
    on_update = function(now, map)
      local gm = map ~= "" and map ~= T.menu_map and G.local_player() and G.gamemode()
      local ss = gm and U.valid(gm) and gm.saveSlot
      if not ss or not U.valid(ss) or not S.keeper(map) then return end
      local at = ss:GetAddress()
      if at ~= of or not M.core then
        local peers = M.core and M.core.peers
        of = at
        M.core = Pc.new({ host = S.mode == "host", kinds = kinds, world = W, send = send, log = U.log })
        M.core.peers = peers or M.core.peers
        local n = {}
        for k, kind in ipairs(kinds) do n[k] = #M.core.base[k] .. " " .. kind.name end
        U.log("pictures: %s", table.concat(n, ", "))
        for _, e in ipairs(early) do M.core:receive(e[1], e[2], now) end
        early = {}
      end
      M.core:update(now)
      drawing(now)
      if to_show[1] then local l = to_show; to_show = {}; for _, u in ipairs(l) do show_soon(u) end end
      if photos_changed_at and now - photos_changed_at > 300 then
        photos_changed_at = nil
        if U.valid(gm.laptop) then gm.laptop:genPhotos() end
      end
    end,
  })
  return M
end
