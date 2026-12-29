-- Shared weather: the message, and what a follower has to change to match the host. Pure logic, tested offline.
-- w = { raining, rain, strength, lightning, stop, wind_speed, snow, thick, target = {x,y,z}, offset = {x,y,z},
--       fogs = { { time, alpha, duration, phase, strength, permanent, permafog }, ... } }
local M = { WEATHER = 53, STRIKE = 54 }
local pack, unpack = string.pack, string.unpack
local MAX_FOGS = 8

local function sane(...)
  for _, v in ipairs({ ... }) do if v ~= v or v > 1e9 or v < -1e9 then error("bad number") end end
end
function M.write(seq, w)
  local t = { pack("<BI4BBfffffffffffB", M.WEATHER, seq, w.raining and 1 or 0, w.snow and 1 or 0, w.rain, w.strength, w.lightning, w.stop,
    w.wind_speed, w.thick, w.target[1], w.target[2], w.target[3], w.offset[1], w.offset[2], math.min(#w.fogs, MAX_FOGS)), pack("<f", w.offset[3]) }
  for i = 1, math.min(#w.fogs, MAX_FOGS) do
    local f = w.fogs[i]
    t[#t + 1] = pack("<fffffBB", f.time, f.alpha, f.duration, f.phase, f.strength, f.permanent and 1 or 0, f.permafog and 1 or 0)
  end
  return table.concat(t)
end
function M.read(d)
  local ok, seq, w = pcall(function()
    local w, r, s, n, pos, seq = { target = {}, offset = {}, fogs = {} }, nil, nil, nil, nil, nil
    seq, r, s, w.rain, w.strength, w.lightning, w.stop, w.wind_speed, w.thick, w.target[1], w.target[2], w.target[3], w.offset[1], w.offset[2], n, pos =
      unpack("<I4BBfffffffffffB", d, 2)
    w.offset[3], pos = unpack("<f", d, pos)
    w.raining, w.snow = r == 1, s == 1
    sane(w.rain, w.strength, w.lightning, w.stop, w.wind_speed, w.thick, table.unpack(w.target)); sane(table.unpack(w.offset))
    if n > MAX_FOGS then error("too many") end
    for i = 1, n do
      local f, p, q = {}, nil, nil
      f.time, f.alpha, f.duration, f.phase, f.strength, p, q, pos = unpack("<fffffBB", d, pos)
      sane(f.time, f.alpha, f.duration, f.phase, f.strength)
      f.permanent, f.permafog = p == 1, q == 1
      w.fogs[i] = f
    end
    return seq, w
  end)
  if ok then return seq, w end
  return nil
end
function M.strike(kind, x, y, z) return pack("<BBfff", M.STRIKE, kind, x, y, z) end
function M.read_strike(d)
  local ok, k, x, y, z = pcall(unpack, "<Bfff", d, 2)
  if not ok or not pcall(sane, x, y, z) then return nil end
  return k, x, y, z
end

-- Did something start or stop, so that everybody should hear about it at once?
function M.changed(a, b)
  return not a or a.raining ~= b.raining or a.snow ~= b.snow or #a.fogs ~= #b.fogs or math.abs(a.strength - b.strength) > 0.01
    or math.abs(a.rain - b.rain) > 0.1
end

-- host = the host's weather, mine = this copy's. Returns what to do:
-- { rain = true when rain has to be started, stopped or set to another strength, level = new rain level or nil,
--   snow = true when rain and snow have to be swapped, wind = true, add_fog = n, drop_fog = n, fog = true (values) }
function M.plan(host, mine)
  local p = {}
  if host.raining ~= mine.raining or (host.raining and (math.abs(host.strength - mine.strength) > 0.01 or math.abs(host.wind_speed - mine.wind_speed) > 0.01)) then p.rain = true end
  if math.abs(host.rain - mine.rain) > 0.02 then p.level = host.rain end
  if host.snow ~= mine.snow then p.snow = true end
  local far = 0
  for i = 1, 3 do far = math.max(far, math.abs(host.target[i] - mine.target[i]), math.abs(host.offset[i] - mine.offset[i])) end
  if far > 1 then p.wind = true end
  local n = #host.fogs - #mine.fogs
  if n > 0 then p.add_fog = n elseif n < 0 then p.drop_fog = -n end
  for i, f in ipairs(host.fogs) do
    local g = mine.fogs[i]
    if not g or math.abs(f.alpha - g.alpha) > 0.01 or math.abs(f.time - g.time) > 2 or math.abs(f.strength - g.strength) > 0.01
      or math.abs(f.duration - g.duration) > 1 or f.permanent ~= g.permanent or f.permafog ~= g.permafog then p.fog = true end
  end
  return p
end

return M
