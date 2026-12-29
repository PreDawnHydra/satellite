-- The skin packs on this computer: where they are, what is in them, and getting one ready to be worn.
local U = require("util")
local G = require("game")
local C = require("config")
local Pak = require("pak_index")
local Sections = require("skin_sections")
local Bundled = require("sync_tables.a09n_bundled")
local T = G.tables
local M = { list = {}, names = {} }          -- name -> { name, path, size, title, png, section, root, downloaded }; names sorted
local OWN = U.mod_dir .. "skins/"            -- downloaded ones go here, never into anybody's own folders
local MAX = 64 * 1024 * 1024
local scanned, ready, hashes = false, {}, {}

local function roots()
  local r = {}
  local function add(p, section) if p and p ~= "" then r[#r + 1] = { path = (p:gsub("\\", "/"):gsub("/+$", "")), section = section } end end
  -- mod managers start the game with the folder their packs are in
  local line = VotVMPPack_CommandLine()
  for _, form in ipairs({ '%-%-pak%-dir[ =]+"([^"]+)"', "%-%-pak%-dir[ =]+([^%s\"]+)" }) do add(line:match(form)) end
  if not M.only_own then add(G.content_dir() .. "Paks") end        -- only_own: test copies that share one pack folder
  local appdata = os.getenv("LOCALAPPDATA")
  add(appdata and appdata .. "/MultiModel/Models")
  add(U.mod_dir .. "characters")                                  -- those the installer brings; the same pack from elsewhere goes first
  add(OWN, "Downloaded")
  return r
end

local function index_of(path, size)
  local f = io.open(path, "rb")
  if not f then return nil end
  local i, why = Pak.read(function(at, n) f:seek("set", at); return f:read(n) or "" end, size)
  f:close()
  return i, why
end
local function pretty(name) return (name:gsub("_", " "):gsub("(%a)([%w]*)", function(a, b) return a:upper() .. b end)) end

function M.scan(again)
  if scanned and not again then return M.list end
  scanned = true
  M.list, M.names = {}, {}
  local seen = {}
  for _, root in ipairs(roots()) do
    for size, path in VotVMPPack_Files(root.path):gmatch("(%d+)\t([^\n]+)") do
      size = tonumber(size)
      if size <= MAX and not seen[path:lower()] then
        seen[path:lower()] = true
        local index = index_of(path, size)
        for _, name in ipairs(index and Pak.skins(index) or {}) do
          if not M.list[name] then
            local beside = path:gsub("%.pak$", ""):gsub("[^/]+$", "")
            local title = U.read_file(beside .. name .. ".txt")
            title = title and title:match("^%s*([^\r\n]+)") or pretty(name)
            M.list[name] = { name = name, path = path, size = size, title = title:gsub("[%c]", ""):sub(1, 40), png = beside .. name .. ".png", root = root.path, downloaded = root.section ~= nil }
            M.names[#M.names + 1] = name
          end
        end
      end
    end
  end
  for name, title in pairs(Sections.of(M.list)) do M.list[name].section = title end
  table.sort(M.names, function(a, b) return M.list[a].title:lower() < M.list[b].title:lower() end)
  U.log("skins: %d found", #M.names)
  return M.list
end

---------------------------------------------------------------------------------------------------------------
-- The game's own characters. Seeing them can give away things a player has not come across yet, so they are neither
-- listed nor shown, on nobody, until this player agreed. That holds until the game is closed, or for good.
local agreed = false
function M.is_bundled(name) return Bundled[name] ~= nil end
function M.may_show() return agreed or C.get("bundled_shown") == "1" end
function M.agree(for_good) agreed = true; if for_good then C.set("bundled_shown", "1") end end
function M.bundled()
  local t = {}
  if M.may_show() then for id, b in pairs(Bundled) do t[#t + 1] = { name = id, title = b[2] } end end
  table.sort(t, function(a, b) if a.title ~= b.title then return a.title < b.title end return a.name < b.name end)
  return t
end
-- { { title =, skins = { { name =, title = } } } }: one section for each mod (skin_sections.lua), downloaded ones last
function M.sections()
  M.scan()
  local by, out = {}, {}
  for _, n in ipairs(M.names) do
    local s = M.list[n]
    if not by[s.section] then by[s.section] = { title = s.section, skins = {}, downloaded = s.downloaded }; out[#out + 1] = by[s.section] end
    table.insert(by[s.section].skins, { name = n, title = s.title })
  end
  table.sort(out, function(a, b) if a.downloaded ~= b.downloaded then return b.downloaded end return a.title:lower() < b.title:lower() end)
  return out
end
function M.title(name)
  if name == "" then return "Default" end
  if Bundled[name] then return M.may_show() and Bundled[name][2] or "Hidden" end
  local s = M.scan()[name]
  return s and s.title or name
end

function M.has(name) return M.scan()[name] ~= nil end
function M.hash(name)
  local s = M.scan()[name]
  if not s then return "" end
  hashes[s.path] = hashes[s.path] or VotVMPPack_Hash(s.path) or ""
  return hashes[s.path]
end

local function find(path)
  local a = StaticFindObject(path)
  if not U.valid(a) and VotVMPValue_Load(path) then a = StaticFindObject(path) end
  return U.valid(a) and a or nil
end
-- The body of a skin, or nil when it is not here. A pack the game has not opened yet is taken in now.
function M.mesh(name)
  if Bundled[name] then return M.may_show() and find(Bundled[name][1]) or nil end
  local path = string.format(T.skin_mesh_fmt, name)
  local a = find(path)
  if a then return a end
  local s = M.scan()[name]
  if not s or ready[s.path] then return nil end
  ready[s.path] = true
  if not VotVMPPack_Mount(s.path) then U.log("skins: %s can be worn after a restart of the game", name); return nil end
  return find(path)
end
function M.texture(name) return not Bundled[name] and find(string.format(T.skin_texture_fmt, name, name)) end

-- Gets a skin's own shape ready, so that its body moves the way it is built (native: fitting.cpp). -> its name there, or "" when
-- it is moved like the default one.
local fits = {}
function M.fit(name)
  if not VotVMPFit_Load then return "" end      -- the default one needs no fitting, but its hands can be told where to hold
  if fits[name] == nil then
    local path, asset
    if name == "" then path, asset = G.content_dir() .. T.game_pack, "Content/" .. T.body_mesh:match("^/Game/([^%.]+)")
    elseif Bundled[name] then path, asset = G.content_dir() .. T.game_pack, "Content/" .. Bundled[name][1]:match("^/Game/([^%.]+)")
    elseif M.scan()[name] then path, asset = M.scan()[name].path, "Content/" .. string.format(T.skin_mesh_fmt, name):match("^/Game/([^%.]+)") end
    if not path then return "" end
    local key = name == "" and "default" or name
    local why = VotVMPFit_Load(key, path, asset)
    if why ~= "" then U.log("skins: %s moves like the default body (%s)", name == "" and "the default" or name, why) end
    fits[name] = why == ""
  end
  return fits[name] and (name == "" and "default" or name) or ""
end

-- Keeps a pack that came from somebody else, if it is what was promised and nothing but a skin. -> true or nil, why
function M.store(name, bytes, hash)
  if #bytes > MAX then return nil, "file too large" end
  local index, why = Pak.read(function(at, n) return bytes:sub(at + 1, at + n) end, #bytes)
  if not index then return nil, why end
  local skins; skins, why = Pak.skins_only(index)
  if not skins then return nil, why end
  local there = false
  for _, s in ipairs(skins) do there = there or s == name end
  if not there then return nil, "wrong file" end
  VotVMPFile_MakeDirs(OWN)
  local path = OWN .. name .. ".pak"
  if not U.write_file(path .. ".new", bytes) then return nil, "could not write to disk" end
  if hash ~= "" and VotVMPPack_Hash(path .. ".new") ~= hash then os.remove(path .. ".new"); return nil, "file corrupted" end
  os.remove(path)
  if not os.rename(path .. ".new", path) then return nil, "could not write to disk" end
  M.scan(true)
  return true
end
-- A pack to hand out: { size, read(offset, n) } or nil
function M.open(name)
  local s = M.scan()[name]
  if not s then return nil end
  local f = io.open(s.path, "rb")
  if not f then return nil end
  return setmetatable({ size = s.size, read = function(at, n) f:seek("set", at); return f:read(n) end }, { __gc = function() f:close() end })
end

local pictures = {}
function M.picture(name)
  local s = M.scan()[name]
  if not s or pictures[name] == false then return nil end
  if U.valid(pictures[name]) then return pictures[name] end
  pictures[name] = false
  if not U.read_file(s.png) then return nil end
  local t = U.try("skin picture", function() return StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary"):ImportFileAsTexture2D(G.controller(), s.png) end)
  if U.valid(t) then pictures[name] = t; return t end
end
return M
