-- Which mod each character belongs to, for the headings in the character menu. Known are only the files: mod managers give
-- every mod a folder ("Author-Mod_name"), but people also put packs of different mods into one folder, or into none. So files
-- in the same folder belong together when their names begin alike; one that is by itself is a mod of its own.
-- Pure, tested offline.
local M = {}
local GENERIC = { logicmods = true, ["~mods"] = true, mods = true, paks = true, pak = true, skins = true, models = true, multivoid = true, votvcoop = true }

local function pretty(s)
  s = s:gsub("[_%-]+", " "):gsub("[%c]", ""):gsub("^%s+", ""):gsub("%s+$", "")
  return (s:gsub("(%a)([%w']*)", function(a, b) return a:upper() .. b end)):sub(1, 32)
end
local function words(file) local t = {}; for w in file:lower():gmatch("[^_%-%s%.]+") do t[#t + 1] = w end return t end

-- The mod's name out of the folder the manager made for it, or nil for folders that only hold others.
local function mod_name(folder)
  if GENERIC[folder:lower()] or folder:sub(1, 1) == "~" then return nil end
  local author, mod = folder:match("^([^%-]+)%-(.+)$")
  mod = (mod or folder):gsub("%-%d+%.%d+%.%d+$", "")
  if GENERIC[mod:lower()] then mod = author or mod end
  return pretty(mod)
end

-- list: name -> { path =, root =, title =, downloaded = } -> name -> heading
function M.of(list)
  local folders, out = {}, {}
  for name, s in pairs(list) do
    local dir, file = s.path:match("^(.*)/([^/]+)%.[pP][aA][kK]$")
    if not dir then dir, file = "", s.path end
    local f = folders[dir] or { files = {}, count = 0, root = s.root, dir = dir, downloaded = s.downloaded }
    folders[dir] = f
    if not f.files[file] then f.files[file] = {}; f.count = f.count + 1 end
    table.insert(f.files[file], name)
  end
  for _, f in pairs(folders) do
    -- files whose names begin with the same word
    local groups = {}
    for file, names in pairs(f.files) do
      local first = words(file)[1] or file
      groups[first] = groups[first] or { files = {}, names = {} }
      table.insert(groups[first].files, file)
      for _, n in ipairs(names) do table.insert(groups[first].names, n) end
    end
    local only = next(groups) and not next(groups, (next(groups)))
    local folder = f.dir:sub(1, #f.root) == f.root and f.dir:sub(#f.root + 2) or f.dir
    local mod
    if not f.downloaded then for part in folder:gmatch("[^/]+") do mod = mod_name(part) or mod end end
    for _, g in pairs(groups) do
      local title
      if only and mod then title = mod                              -- the whole folder is one mod
      elseif #g.files == 1 then title = #g.names == 1 and list[g.names[1]].title or pretty(g.files[1])
      else                                                          -- what the names have in common
        local same = words(g.files[1])
        for _, file in ipairs(g.files) do local w = words(file); for i = 1, #same do if w[i] ~= same[i] then for k = #same, i, -1 do same[k] = nil end break end end end
        title = pretty(table.concat(same, " "))
      end
      for _, n in ipairs(g.names) do out[n] = f.downloaded and title .. " (downloaded)" or title end
    end
  end
  return out
end
return M
