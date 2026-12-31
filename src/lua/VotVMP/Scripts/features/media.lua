-- Feature: TVs and radios play the same for everybody. See media_core.lua. The videos and songs themselves are not sent: every
-- player needs the file (or the link) in their own folder, as for the game itself. Who does not have it is told its name.
local U = require("util")
local P = require("proto")
local Mc = require("media_core")
local G = require("game")
local T = G.tables

return function(S)
  if not VotVMPMedia_Get then return nil end
  local M = { core = nil }
  local sets, by_name = {}, {}                   -- every TV and radio; name of what plays -> those that use it
  local radios, look_at, page_till, told = {}, 0, {}, {}
  local W = {}

  local function objects() return S.objects and S.objects.core end
  -- What a TV or radio is called on every copy: its shared number, or that of the vehicle it is built into.
  local function number(a)
    local c = objects()
    local o = c and c.by_h[VotVMPObj_FromAddress(a:GetAddress())]
    return o and tostring(o.id)
  end
  local function id_of(x)
    if not U.valid(x.a) then return "" end
    if number(x.a) then return number(x.a) end
    local on = x.a:GetAttachParentActor()
    return U.valid(on) and number(on) and "on" .. number(on) or ""
  end
  local function find(name, who)
    local l = by_name[name] or {}
    for _, x in ipairs(l) do if id_of(x) == who then return x end end
    return l[1]
  end
  local function channel_of(player) return U.valid(player) and tonumber(player:GetFName():ToString():match(T.media_channel)) or -1 end

  -- The channel is part of what the game saves, but it is only tuned in when the TV is made.
  local function tune(x)
    if not U.valid(x.a[x.kind.screen]) then return end                         -- not set up yet
    local want, have = x.a[x.kind.channel], channel_of(x.a.mediaPlayer)
    if want == have then return end
    for _, o in ipairs(sets) do if o ~= x and o.kind.channel and U.valid(o.a) and want >= 0 and channel_of(o.a.mediaPlayer) == want then return end end
    if have >= 0 then x.a:removeChannel(have) end
    x.a[x.kind.channel] = want
    if want >= 0 then x.a:useChannel(want) end
  end

  function W.list()
    local now = U.now_ms()
    -- The game keeps a list of its TVs. Searching for the radios takes 30 ms: only when one may have come.
    if look_at and now >= look_at then
      look_at, radios = nil, {}
      for _, kind in ipairs(T.media) do
        for _, a in ipairs(not kind.all and FindAllOf(kind.class) or {}) do
          if U.valid(a) and a:GetFullName():find("PersistentLevel", 1, true) then radios[#radios + 1] = { a = a, kind = kind } end
        end
      end
    end
    sets = {}
    for _, kind in ipairs(T.media) do
      local l = kind.all and G.gamemode()[kind.all]
      for i = 1, l and #l or 0 do if U.valid(l[i]) then sets[#sets + 1] = { a = l[i], kind = kind } end end
    end
    for _, x in ipairs(radios) do if U.valid(x.a) and not x.a.bActorIsBeingDestroyed then sets[#sets + 1] = x end end
    local names = {}
    by_name = {}
    for _, x in ipairs(sets) do
      if U.valid(x.a) then
        if x.kind.channel then U.try("TV channel", tune, x) end
        local p = x.a.mediaPlayer
        if U.valid(p) then
          local n = p:GetFName():ToString()
          if not by_name[n] then by_name[n] = {}; names[#names + 1] = n end
          table.insert(by_name[n], x)
          x.player = p
          local page = G.gamemode()[x.kind.page]
          if U.valid(page) and page:GetVisibility() ~= 1 and U.valid(page.radio) and page.radio:GetAddress() == x.a:GetAddress() then
            page_till[n] = { at = now + 3000, x = x }
          end
        end
      end
    end
    return names
  end
  function W.own(name) return page_till[name] ~= nil and page_till[name].at > U.now_ms() end
  function W.read(name)
    local l = by_name[name]
    if not l or not U.valid(l[1].a) or not U.valid(l[1].player) then return nil end
    local url, play, preparing, t, dur = VotVMPMedia_Get(l[1].player:GetAddress())
    if not url or preparing then return nil end
    local file = url:match("^file://(.*)$")
    local x = page_till[name] and W.own(name) and U.valid(page_till[name].x.a) and page_till[name].x
    for _, y in ipairs(x and {} or l) do                                      -- several radios play the same: the one it was started on
      if U.valid(y.a) and (file or url):find(y.a.data[T.media_name]:ToString(), 1, true) and y.a.data[T.media_name]:ToString() ~= "" then x = y end
    end
    x = x or l[1]
    local sound = x.kind.volume and x.a[x.kind.volume].AudioComponent
    return { file = file and file:match("[^/\\]*$") or url, url = file == nil and url ~= "", play = play, t = t, dur = dur, who = id_of(x),
      mode = x.a.playmode, vol = sound and U.valid(sound) and sound.VolumeMultiplier or -1 }
  end
  function W.apply(name, s, what)
    local x = find(name, s.who)
    if not x or not U.valid(x.a) then return false end
    if x.kind.powered and not x.a[x.kind.powered] and (what == "open" or what == "play" and s.play) then return false end
    if what == "settings" then
      x.a.playmode = s.mode
      if x.kind.volume and s.vol >= 0 then x.a[x.kind.volume]:SetVolumeMultiplier(s.vol) end
    elseif what == "play" then
      if s.play then x.player:Play() else x.player:Pause() end
    elseif what == "seek" then
      VotVMPMedia_Seek(x.player:GetAddress(), s.t + (s.play and (U.now_ms() - s.at) / 1000 or 0))
    elseif what == "open" then
      local list = G.gamemode()[x.kind.list]
      for i = 1, #list do
        local e = list[i]
        if e[T.media_is_url] == s.url and e[s.url and T.media_link or T.media_name]:ToString() == s.file then
          x.a:openLink(e, not s.play)
          return true
        end
      end
      if told[name] ~= s.file then
        told[name] = s.file
        G.toast("Not in your folder: " .. s.file:sub(1, 80))
      end
      return false
    end
    return true
  end

  function M.came(class)                         -- from object_states.lua: a new thing
    local name = class:match("([^%.]+)$")
    for _, k in ipairs(T.media) do if k.with and (name:find(k.with[1]) or name:find(k.with[2])) then look_at = look_at or U.now_ms() + 1000 end end
  end
  local function stop() M.core, sets, by_name, page_till, told, radios, look_at = nil, {}, {}, {}, {}, {}, 0 end
  local function send(d, to, except)
    local map = S.players[S.my_id] and S.players[S.my_id].map
    if S.keeps(map) then S.to_level(d, except, P.CH_STATE) else S.to_keeper(d, P.CH_STATE) end
  end
  local current
  S.add_feature({
    name = "media", on_reset = stop, on_leaving = stop,
    messages = { [Mc.STATE] = { world = true,
      host = function(_, player, d) if M.core then M.core:receive(player.id, d, U.now_ms()) end end,
      client = function(d) if M.core then M.core:receive(nil, d, U.now_ms()) end end } },
    on_update = function(now, map)
      if map ~= current then stop(); current = map end
      if map == "" or map == T.menu_map or not G.local_player() or not S.keeper(map) then return end
      if not objects() or not objects().ready then return end
      if not M.core then M.core = Mc.new({ world = W, send = send, keeps = function() return S.keeps(current) end }) end
      M.core:update(now)
    end,
  })
  return M
end
