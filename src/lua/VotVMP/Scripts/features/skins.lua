-- Feature: everybody sees everybody's skin. Tells who wears what, and offers packs somebody lacks for download from
-- whoever has them (skin_transfer.lua). Nothing is ever downloaded without a yes.
local U = require("util")
local P = require("proto")
local C = require("config")
local X = require("skin_transfer")
local Skins = require("skins")
local Puppets = require("puppets")

return function(S)
  if not VotVMPPack_Files then return nil end
  local M = { worn = {}, asking = nil, progress = nil }        -- worn: player number -> { id, name, hash, size }
  local core

  local function mine()
    local name = C.get("skin")
    if Skins.is_bundled(name) then return { id = S.my_id or 0, name = name, hash = "", size = 0 } end       -- everybody has the game
    if name ~= "" and not (X.name_ok(name) and Skins.has(name)) then name = "" end
    return { id = S.my_id or 0, name = name, hash = name ~= "" and Skins.hash(name) or "", size = name ~= "" and Skins.list[name].size or 0 }
  end
  local function list() local t = {}; for _, s in pairs(M.worn) do t[#t + 1] = s end table.sort(t, function(a, b) return a.id < b.id end) return t end
  local function send(to, d) if S.mode == "host" then S.send_to(to, d, P.CH_FILE) else S.send_host(d, P.CH_FILE) end end

  local queue, on_done = {}, nil
  local function next_one(now)
    local want = table.remove(queue, 1)
    if want then return core:fetch(want.peer, want, now) end
    local f = on_done
    M.progress, on_done = nil, nil
    if f then f() end
  end
  local function renew()
    core = X.new({ send = send, file = Skins.open,
      owner = function(name) for id, s in pairs(M.worn) do local p = S.players[id]; if s.name == name and p and p.peer then return p.peer end end end,
      progress = function(name, got, size) M.progress = { name = name, got = got, size = size, left = #queue } end,
      done = function(name, bytes, why, t)
        local ok = false
        if bytes then ok, why = Skins.store(name, bytes, t.hash) end
        if ok then
          U.log("skins: got %s", name)
          for id, s in pairs(M.worn) do if s.name == name then Puppets.set_skin(id, name) end end
        else S.say("Could not download " .. name .. ": " .. tostring(why) .. ".") end
        next_one(U.now_ms())
      end })
    queue, on_done, M.progress = {}, nil, nil
  end
  renew()

  -- Packs worn by somebody else that are not on this computer: list, bytes all together.
  function M.missing(from)
    local t, all, seen = {}, 0, {}
    for _, s in ipairs(from or list()) do
      if s.id ~= S.my_id and s.name ~= "" and s.size > 0 and not seen[s.name] and not Skins.has(s.name) then
        seen[s.name] = true
        local p = S.mode == "host" and S.players[s.id]
        t[#t + 1] = { name = s.name, hash = s.hash, size = s.size, peer = p and p.peer or nil }
        all = all + s.size
      end
    end
    return t, all
  end
  function M.download(wanted, done)
    if core:busy() then return end
    queue, on_done = { table.unpack(wanted) }, done
    next_one(U.now_ms())
  end
  function M.stop() queue, on_done, M.progress = {}, nil, nil; core:cancel() end
  function M.busy() return core:busy() end

  -- Before joining: is there anything we lack? carry_on() is called when that is settled, whatever the answer was.
  local function skipped() local t = {}; for n in (C.get("skins_skipped") or ""):gmatch("[^,]+") do t[n] = true end return t end
  function M.before_joining(carry_on)
    M.offer = function(l)
      M.offer = nil
      local no, wanted, all = skipped(), {}, 0
      for _, s in ipairs((M.missing(l))) do if not no[s.name] then wanted[#wanted + 1] = s; all = all + s.size end end
      if #wanted == 0 then return carry_on() end
      M.asking = { wanted = wanted, bytes = all,
        yes = function() M.asking.running = true; M.download(wanted, function() M.asking = nil; carry_on() end) end,
        no = function()
          if M.asking.running then M.stop() end
          for _, s in ipairs(wanted) do no[s.name] = true end                  -- not asked about these again
          local t = {}; for n in pairs(no) do t[#t + 1] = n end table.sort(t); C.set("skins_skipped", table.concat(t, ",", math.max(1, #t - 99)))
          M.asking = nil; carry_on()
        end }
      if M.on_ask then M.on_ask() end
    end
    S.send_host(string.char(X.ASK))
  end
  -- While not in a game yet nothing else calls this feature.
  function M.tick(now)
    if S.mode ~= "query" then return end
    if M.asking then S.touch_query() end
    core:update(now)
  end

  local function put_on(s)
    M.worn[s.id] = s
    local p = S.players[s.id]
    if p and s.id ~= S.my_id then p.skin = s.name; Puppets.set_skin(s.id, s.name) end
  end
  local told = {}
  local function mention(s)
    if s.id ~= S.my_id and Skins.is_bundled(s.name) and not Skins.may_show() and not told[s.id] then
      told[s.id] = true
      local p = S.players[s.id]
      S.say((p and p.name or "A player") .. " is using a built-in character. It is hidden to avoid spoilers.")
    end
    if s.id ~= S.my_id and s.name ~= "" and s.size > 0 and not Skins.has(s.name) and not told[s.name] and not skipped()[s.name] then
      told[s.name] = true
      local p = S.players[s.id]
      S.say((p and p.name or "A player") .. " is using a character you do not have. Download it under Multiplayer > Character.")
    end
  end
  -- After agreeing to see the game's own characters.
  function M.reveal() for id, s in pairs(M.worn) do if Skins.is_bundled(s.name) then Puppets.set_skin(id, s.name) end end end
  -- After choosing another skin.
  function M.changed()
    if not S.joined then return end
    local s = mine()
    M.worn[s.id] = s
    if S.mode == "host" then S.broadcast(X.have({ s })) else S.send_host(X.have({ s })) end
  end

  local pass = {
    host = function(peer, _, d) core:receive(peer, d, U.now_ms()) end,
    prejoin = function(peer, d) core:receive(peer, d, U.now_ms()) end,
    client = function(d) core:receive(nil, d, U.now_ms()) end,
    query = function(d) S.touch_query(); core:receive(nil, d, U.now_ms()) end,
  }
  S.add_feature({
    name = "skins",
    messages = {
      [X.HAVE] = {
        host = function(peer, player, d)
          local l = X.read_have(d)
          if not l or #l ~= 1 then return end
          l[1].id = player.id
          put_on(l[1]); mention(l[1])
          S.broadcast(X.have(l), peer)
        end,
        client = function(d) for _, s in ipairs(X.read_have(d) or {}) do if s.id ~= S.my_id then put_on(s); mention(s) end end end,
        query = function(d) local l = X.read_have(d); if l and M.offer then M.offer(l) end end,
      },
      [X.ASK] = { prejoin = function(peer) S.send_to(peer, X.have(list())) end },
      [X.GET] = pass, [X.DATA] = pass, [X.ACK] = pass, [X.STOP] = pass,
    },
    on_joined = function() M.worn, told = {}, {}; renew(); M.changed() end,
    on_player_added = function(p) if S.mode == "host" and p.peer then S.send_to(p.peer, X.have(list())) end end,
    on_player_removed = function(p) M.worn[p.id] = nil end,
    on_peer_gone = function(peer) core:gone(peer) end,
    on_reset = function() if core then queue, on_done = {}, nil; core:gone(nil) end; M.worn, M.asking, M.offer, M.progress = {}, nil, nil, nil end,
    on_update = function(now) core:update(now) end,
  })
  return M
end
