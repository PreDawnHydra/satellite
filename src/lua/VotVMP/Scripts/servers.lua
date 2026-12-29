-- The player's saved server list (Mods/VotVMP/servers.txt, one "name<TAB>address<TAB>port" per line).
local U = require("util")
local M = { path = U.mod_dir .. "servers.txt", list = {} }

function M.load()
  M.list = {}
  local s = U.read_file(M.path)
  if not s then return end
  for line in s:gmatch("[^\r\n]+") do
    local name, address, port = line:match("^([^\t]*)\t([^\t]+)\t(%d+)$")
    if address then M.list[#M.list + 1] = { name = name, address = address, port = tonumber(port) } end
  end
end

function M.save()
  local out = {}
  for _, s in ipairs(M.list) do out[#out + 1] = string.format("%s\t%s\t%d", s.name, s.address, s.port) end
  U.write_file(M.path, table.concat(out, "\n") .. (#out > 0 and "\n" or ""))
end

-- Checks what the player typed. Returns the new entry, or nil and a plain-language reason.
function M.parse(name, address, port)
  name = (name or ""):gsub("[%c]", " "):gsub("^%s+", ""):gsub("%s+$", ""):sub(1, 32)
  address = (address or ""):gsub("%s", "")
  port = (port or ""):gsub("%s", "")
  local a, p = address:match("^(.-):(%d+)$")       -- "1.2.3.4:7777" typed into the address box
  if a then address = a; if port == "" then port = p end end
  if address == "" then return nil, "Enter an IP address." end
  if not address:match("^[%w%.%-]+$") then return nil, "Invalid IP address." end
  if port == "" then port = "7777" end
  local n = tonumber(port)
  if not n or n ~= math.floor(n) or n < 1 or n > 65535 then return nil, "Port must be a number from 1 to 65535." end
  if name == "" then name = address end
  return { name = name, address = address, port = n }
end

function M.add(entry) M.list[#M.list + 1] = entry; M.save() end
function M.remove(index) if M.list[index] then table.remove(M.list, index); M.save() end end

return M
