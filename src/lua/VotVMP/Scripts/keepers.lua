-- Who runs which world. Players can be in different levels at the same time (a separate area is a level of its own).
-- For each level with somebody in it one player is the keeper: that copy's world is the one that counts there, its
-- dice are rolled, and everybody else in that level follows it. Pure logic, run by the host, tested offline.
--   * The keeper is whoever has been in the level longest. It stays the keeper until it leaves; being the host counts for nothing.
--   * When the keeper leaves, the next one takes over with the world as it stands on its copy.
--   * Each change has a number (turn). Everything about a level's world carries it, so that a message from before the
--     change is never taken for one from after it.
--   * When a level is left empty, whoever kept it last has the only current copy of it (`held`).
local M = {}
local Keepers = {}
Keepers.__index = Keepers

function M.new() return setmetatable({ of = {}, held = {}, turn = 0, order = 0, since = {} }, Keepers) end

-- players: id -> { id, map }. ignore(map) -> true for what is not a world (the main menu).
-- claims: a player who takes a level over from whoever has it (the host, after loading a save from the main menu).
-- Returns the list of levels whose keeper changed: { map, id (0 = nobody), turn, before }
function Keepers:look(players, ignore, claims)
  local here = {}
  for id, p in pairs(players) do
    local s = self.since[id]
    if not s or s.map ~= p.map then self.since[id] = { map = p.map } end
    if p.map ~= "" and not ignore(p.map) then here[p.map] = here[p.map] or {}; table.insert(here[p.map], id) end
  end
  for id in pairs(self.since) do if not players[id] then self.since[id] = nil end end
  -- several who came in the same look (the first look): in the order of their numbers
  local ids = {}
  for id, s in pairs(self.since) do if not s.at then ids[#ids + 1] = id end end
  table.sort(ids)
  for _, id in ipairs(ids) do self.order = self.order + 1; self.since[id].at = self.order end

  local news = {}
  local function set(map, id)
    local before = self.of[map]
    self.turn = self.turn % 65535 + 1
    self.of[map] = id ~= 0 and { map = map, id = id, turn = self.turn } or nil
    self.held[map] = id == 0 and before.id or nil
    news[#news + 1] = { map = map, id = id, turn = self.turn, before = before and before.id }
  end
  local maps = {}
  for map in pairs(here) do maps[#maps + 1] = map end
  for map in pairs(self.of) do if not here[map] then maps[#maps + 1] = map end end
  table.sort(maps)
  for _, map in ipairs(maps) do
    local k, first, stays = self.of[map], nil, false
    for _, id in ipairs(here[map] or {}) do
      if id == claims then first, stays = id, k and k.id == id and k.at == self.since[id].at; break end
      if k and k.id == id and k.at == self.since[id].at then stays = true end
      if not first or self.since[id].at < self.since[first].at then first = id end
    end
    if not stays then set(map, first or 0); if first then self.of[map].at = self.since[first].at end end
  end
  return news
end

return M
