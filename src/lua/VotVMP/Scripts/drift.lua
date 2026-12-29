-- Tells a change that somebody made from numbers that just run: timers, ripening, cooling down. Those run on every
-- copy anyway, a little apart, and must not be passed around all the time. A number that keeps moving at the speed
-- it had is running; one that suddenly does something else was changed. Pure logic, tested offline.
local M = {}
local FLOATS = "floats_31_%x+=(%b())"

-- State text -> text without the running numbers, list of the numbers
function M.split(text)
  local part = text:match(FLOATS)
  if not part then return text, {} end
  local a, b = text:find(part, 1, true)
  local v = {}
  for x in part:gsub("floats_%d+_%x+", ""):gmatch("%-?%d+%.%d+") do v[#v + 1] = tonumber(x) end
  return text:sub(1, a - 1) .. text:sub(b + 1), v
end

-- The same for any text: every number with decimals may be a running one.
function M.split_any(text)
  local v = {}
  local rest = text:gsub("%-?%d+%.%d+", function(x) v[#v + 1] = tonumber(x); return "~" end)
  return rest, v
end

function M.new(text, now, split)
  local rest, v = (split or M.split)(text)
  return { text = text, rest = rest, v = v, at = now, split = split or M.split }
end

-- The text to report for this state: the same one as before while nothing was changed.
-- others_only: the numbers do not count as a change, they only go along with one, except for those listed in it:
-- place of the number = how far it has to go up (or down, if negative) from where it was to count
function M.look(m, text, now, others_only)
  local rest, v = m.split(text)
  local dt = (now - m.at) / 1000
  local changed = rest ~= m.rest or #v ~= #m.v
  if not changed and dt > 0 and not others_only then
    m.rate = m.rate or {}
    for i, x in ipairs(v) do
      local rate = m.rate[i]
      if rate then
        local off = math.abs(x - (m.v[i] + rate * dt))
        if off > math.max(0.05, 0.01 * math.abs(x), 0.5 * math.abs(rate) * dt) then changed = true end
      end
      m.rate[i] = (x - m.v[i]) / dt
    end
  end
  if others_only and not changed then
    m.from = m.from or { table.unpack(m.v) }
    for i, far in pairs(others_only) do
      local x, from = v[i], m.from[i]
      if x and from then
        if (x - from) * (far < 0 and -1 or 1) >= math.abs(far) then changed = true
        elseif (x < from) == (far > 0) then m.from[i] = x end          -- its slow way in the other direction
      end
    end
  end
  if changed then
    m.text, m.from = text, nil
    if #v ~= #m.v then m.rate = nil end
  end
  if dt > 0 or changed then m.rest, m.v, m.at = rest, v, now end
  return m.text
end

return M
