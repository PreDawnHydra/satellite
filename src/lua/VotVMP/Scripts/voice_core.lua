-- Voice chat, the rules: what a voice packet looks like, who may hear whom, how much one player may send, and how the
-- settings are written down. No game calls (tests/lua/test_voice.lua).
local V = {}

V.VOICE = 92                 -- message type. client -> host: number u16, flags u8, sound | host -> client: player u8, number u16, flags u8, sound
V.LARGEST = 400              -- bytes of sound in one packet (voice_engine.hpp)
V.RANGE = 15000              -- centimetres a voice carries at most (voice_rays.hpp)
local HEAD_UP, HEAD_DOWN = "<BI2B", "<BBI2B"
local UP, DOWN = string.packsize(HEAD_UP), string.packsize(HEAD_DOWN)

function V.up(number, flags, sound) return string.pack(HEAD_UP, V.VOICE, number, flags) .. sound end
function V.down(id, number, flags, sound) return string.pack(HEAD_DOWN, V.VOICE, id, number, flags) .. sound end
-- nil for anything that is not a voice packet
function V.read_up(d)
  if #d <= UP or #d > UP + V.LARGEST then return nil end
  local _, number, flags = string.unpack(HEAD_UP, d)
  return number, flags & 3, d:sub(UP + 1)
end
function V.read_down(d)
  if #d <= DOWN or #d > DOWN + V.LARGEST then return nil end
  local _, id, number, flags = string.unpack(HEAD_DOWN, d)
  return id, number, flags & 3, d:sub(DOWN + 1)
end

-- The dead hear everybody, the living only the living. a talks, b listens: { dead =, map =, x =, y =, z = }
function V.may_hear(a, b)
  if a.dead then return b.dead and true or false end           -- among the dead it does not matter where
  if a.map ~= b.map or a.map == "" then return false end
  if b.dead then return true end                               -- watches one of the living, the host does not know whom
  if not a.x or not b.x then return false end
  local far = V.RANGE + 2000                                   -- places are a moment old, and vehicles are fast
  return (a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2 <= far * far
end

-- Talking makes 50 packets a second. After a hiccup some more come at once; never for long.
function V.allow(line, now)
  local since = math.max(0, now - (line.at or now))
  line.left = math.min(60, (line.left or 60) + since * 0.06)
  line.at = now
  if line.left < 1 then return false end
  line.left = line.left - 1
  return true
end

-- Volumes of single players, by name, as one line of the settings file: "Bob:50,J%20K:0"
function V.write_volumes(t)
  local out = {}
  for name, v in pairs(t) do if v ~= 100 then out[#out + 1] = name:gsub("[^%w]", function(c) return string.format("%%%02X", c:byte()) end) .. ":" .. math.floor(v) end end
  table.sort(out)
  return table.concat(out, ",")
end
function V.read_volumes(s)
  local t = {}
  for name, v in (s or ""):gmatch("([%w%%]+):(%d+)") do
    t[name:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)] = math.min(200, tonumber(v))
  end
  return t
end

return V
