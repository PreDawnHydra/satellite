-- Small shared helpers: logging, mod folder, safe calls.
local U = {}

-- Folder of this mod (…/Mods/VotVMP/), derived from the script path so it works wherever the mod is installed.
local src = debug.getinfo(1, "S").source:gsub("^@", "")
U.mod_dir = src:gsub("[/\\]Scripts[/\\][^/\\]*$", "") .. "/"

function U.log(fmt, ...)
  local ok, s = pcall(string.format, fmt, ...)
  print("[VotVMP] " .. (ok and s or tostring(fmt)) .. "\n")
end

-- pcall that logs the error once per distinct message (so a per-frame failure cannot flood the log).
local seen = {}
function U.try(tag, fn, ...)
  local ok, a, b, c = pcall(fn, ...)
  if not ok then
    local key = tag .. tostring(a)
    if not seen[key] then seen[key] = true; U.log("error in %s: %s", tag, tostring(a)) end
    return nil
  end
  return a, b, c
end

function U.valid(o)
  return o ~= nil and o.IsValid ~= nil and o:IsValid()
end

function U.read_file(path)
  local f = io.open(path, "rb"); if not f then return nil end
  local s = f:read("a"); f:close(); return s
end

function U.write_file(path, data)
  local f = io.open(path, "wb"); if not f then return false end
  f:write(data); f:close(); return true
end

function U.now_ms()
  if U.film then return U.film end                    -- for tests that take a picture of every moment: time goes by the picture (dev.lua)
  if VotVMPNet_TimeMs then return VotVMPNet_TimeMs() end
  return math.floor(os.clock() * 1000)
end

function U.clamp(x, a, b) return math.max(a, math.min(b, x)) end
function U.lerp(a, b, t) return a + (b - a) * t end

function U.lerp_angle(a, b, t)
  local d = (b - a + 180) % 360 - 180
  return a + d * t
end

return U
