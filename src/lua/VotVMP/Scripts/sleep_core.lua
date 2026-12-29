-- Who sleeps, and what follows from it. No game calls, so that it can be tested offline.
-- The night goes by faster only while every living player sleeps. Until then a sleeper rests as quickly as in the game
-- alone, but the time of day goes on as always, and nobody is woken by being rested: that waits for the others too.
local M = { MSG = 93, AWAKE = 0, ASLEEP = 1, RESTED = 2 }

function M.pack(states)                      -- { [player number] = state }
  local ids = {}
  for id, s in pairs(states) do if s ~= M.AWAKE then ids[#ids + 1] = id end end
  table.sort(ids)
  local t = { string.char(M.MSG, #ids) }
  for _, id in ipairs(ids) do t[#t + 1] = string.char(id, states[id]) end
  return table.concat(t)
end
function M.read(d)
  local n = d:byte(2)
  if not n or #d ~= 2 + 2 * n then return nil end
  local t = {}
  for i = 1, n do
    local id, s = d:byte(1 + 2 * i, 2 + 2 * i)
    if s ~= M.ASLEEP and s ~= M.RESTED then return nil end
    t[id] = s
  end
  return t
end
function M.pack_mine(s) return string.char(M.MSG, s) end
function M.read_mine(d) local s = d:byte(2); if #d == 2 and s <= M.RESTED then return s end end

-- living = { player number, ... } of those who are in the world and alive.
-- -> how many of them sleep, whether that is everybody, whether everybody has had enough
function M.count(living, states)
  local asleep, rested = 0, 0
  for _, id in ipairs(living) do
    local s = states[id] or M.AWAKE
    if s ~= M.AWAKE then asleep = asleep + 1 end
    if s == M.RESTED then rested = rested + 1 end
  end
  return asleep, #living > 0 and asleep == #living, #living > 0 and rested == #living
end

-- The sleeper's need for sleep in the next moment. v = now, gained = what the game itself added since the last look,
-- fast = the game's speed while sleeping. all = the time runs fast (the game adds enough by itself then). free = may wake up
-- by being rested.
function M.rest(v, gained, fast, all, free, full)
  if not all and gained > 0 and gained < 1 then v = v + gained * (fast - 1) end
  if not free and v > full then v = full end
  return v
end
return M
