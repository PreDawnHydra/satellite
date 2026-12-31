-- What TVs and radios play, the same for everybody. Pure logic, tested in tests/lua/test_media.lua.
-- What plays belongs to the player inside the game that plays it (a TV channel, the radios), so that is what is shared here,
-- by its name. The keeper of the level knows how it really is and says so when it changes and every few seconds. What
-- a player does on the page of a TV or radio goes to the keeper. What comes next after the end of a video or song is chosen by
-- the game at random on every copy: the keeper's choice counts.
--
-- A state: { file, url (it is a link), play, t, dur, who (the thing it was started on), mode (what comes next), vol }
-- world: list() -> names; read(name) -> state, or nil while it is getting ready; own(name) -> this player has its page open;
--        apply(name, state, what) -> false when this copy cannot (what: "open", "play", "seek", "settings")
local M = {}
M.__index = M
M.STATE = 109
local LOOK_MS, TELL_MS, SETTLE_MS, OWN_MS = 300, 5000, 2000, 2500
local GONE_MS = 20000                            -- a channel no TV is on any more is forgotten; a TV may be a moment late, too
local STILL_MS = 2500                            -- plays but stands still: see frozen()
local AWAY, NEAR_END = 2.0, 3.0                  -- seconds: too far apart; not worth starting any more

function M.new(o)
  return setmetatable({ world = o.world, send = o.send, keeps = o.keeps, state = {}, seen = {}, quiet = {}, mine = {}, there = {}, still = {}, sought = {}, looked = 0, told = 0 }, M)
end

function M.pack(name, s)
  return string.pack("<Bs1s1s2BBBfff", M.STATE, name, s.who or "", s.file, s.url and 1 or 0, s.play and 1 or 0, s.mode or 0, s.vol or -1, s.t, s.dur)
end
function M.unpack(d)
  local ok, name, s = pcall(function()
    local s = {}
    local _, name, url, play
    _, name, s.who, s.file, url, play, s.mode, s.vol, s.t, s.dur = string.unpack("<Bs1s1s2BBBfff", d)
    s.url, s.play = url == 1, play == 1
    for _, k in ipairs({ "vol", "t", "dur" }) do if s[k] ~= s[k] or math.abs(s[k]) > 1e6 then error("number") end end
    if #s.file > 2048 or s.file:find("%c") or s.t < 0 or s.mode > 3 or s.vol > 10 then error("text") end
    return name, s
  end)
  if ok then return name, s end
end

-- Where it is by now.
local function at(s, now)
  local t = s.t + (s.play and (now - s.at) / 1000 or 0)
  return s.dur > 0 and math.min(t, s.dur) or t
end
local function settings_differ(a, b) return a.mode ~= b.mode or math.abs((a.vol or -1) - (b.vol or -1)) > 0.01 end
local function changed(a, b, now)
  return a.file ~= b.file or a.play ~= b.play or settings_differ(a, b) or b.dur > 0 and math.abs(at(a, now) - b.t) > AWAY
end

function M:tell(name, now, to, except)
  local s = self.state[name]
  if not s then return end
  local c = {}
  for k, v in pairs(s) do c[k] = v end
  c.t = at(s, now)
  self.send(M.pack(name, c), to, except)
end

local function set(self, name, want, now)
  local w = self.world
  local have = w.read(name)
  if not have then return end                    -- getting ready; it is told again in a moment
  local function act(what) self.quiet[name] = now + SETTLE_MS; return w.apply(name, want, what) end
  local ending = want.dur > 0 and want.dur - at(want, now) < NEAR_END
  if have.file ~= want.file then
    if want.file == "" or ending or not want.play and want.t == 0 then return end
    act("open")                                  -- the right place in it comes with the next word from the keeper
    self.again = now + SETTLE_MS + 200
    return
  end
  if want.file == "" then return end
  if settings_differ(have, want) then act("settings") end
  if have.play ~= want.play and not (want.play and ending) then act("play") end
  if have.dur > 0 and math.abs(have.t - at(want, now)) > AWAY and not ending and not self.no_seek and not self.still[name] then
    self.sought[name] = now
    act("seek")
  end
end

-- On Linux the game's own player stands still for good after a jump, though it says that it plays. That must not hold up the others:
-- such a time is not told. If it was our jump that did it the file is started again, and this copy does not jump any more.
local function frozen(self, name, before, s, now)
  if not (before and s.play and before.play and s.file == before.file and s.t == before.t) then self.still[name] = nil; return false end
  self.still[name] = self.still[name] or now
  local by_us = self.sought[name] and self.still[name] - self.sought[name] < 5000
  if by_us and now - self.still[name] > STILL_MS and not (s.dur > 0 and s.dur - s.t < NEAR_END) then
    self.no_seek, self.sought[name], self.still[name] = true, nil, nil
    self.quiet[name] = now + SETTLE_MS
    self.world.apply(name, s, "open")
  end
  return true
end

-- from: the player it came from, on the keeper's copy
function M:receive(from, d, now)
  local name, s = M.unpack(d)
  if not name then return end
  s.at = now
  self.there[name] = now
  if self.keeps() then
    self.state[name] = s
    set(self, name, s, now)
    self:tell(name, now)
  elseif (self.mine[name] or 0) <= now then
    self.state[name] = s
    set(self, name, s, now)
  end
end

function M:update(now)
  if self.again and now >= self.again then
    self.again = nil
    for name, s in pairs(self.state) do if (self.mine[name] or 0) <= now then set(self, name, s, now) end end
  end
  if now - self.looked < LOOK_MS then return end
  self.looked = now
  local keeps = self.keeps()
  local here = {}
  for _, name in ipairs(self.world.list()) do
    here[name], self.there[name] = true, now
    local s = self.world.read(name)
    if s then
      s.at = now
      local before = self.seen[name]
      if not before and self.state[name] then set(self, name, self.state[name], now) end
      local own = self.world.own(name)
      local shared = self.state[name]
      -- not a choice of the game, only the file that was asked for being open at last (and maybe not able to play here)
      local asked_for = not own and shared and before and before.file ~= s.file and shared.file == s.file
      local stands = frozen(self, name, before, s, now)
      if stands or asked_for then
      elseif (self.quiet[name] or 0) <= now and before and changed(before, s, now) and (own or keeps) then
        self.state[name] = s
        if keeps then self:tell(name, now) else self.mine[name] = now + OWN_MS; self:tell(name, now) end
      elseif not before and keeps and not self.state[name] and s.file ~= "" then self.state[name] = s end
      if not stands then self.seen[name] = s end
    end
  end
  for name, last in pairs(self.there) do
    if not here[name] then
      self.seen[name] = nil
      if now - last > GONE_MS then self.there[name], self.state[name], self.mine[name], self.quiet[name] = nil, nil, nil, nil end
    end
  end
  if keeps and now - self.told >= TELL_MS then
    self.told = now
    for name, s in pairs(self.state) do
      if s.play and s.dur > 0 and at(s, now) >= s.dur and self.seen[name] and self.seen[name].file ~= s.file then s.t, s.at, s.play = s.dur, now, false end
      if here[name] then self:tell(name, now) end
    end
  end
end
return M
