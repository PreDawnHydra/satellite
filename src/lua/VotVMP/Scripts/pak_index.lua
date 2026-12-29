-- What is inside a skin pack, read from its table of contents. Pure logic, tested offline.
-- A pack may come from another player, so nothing in it is believed: M.skins_only accepts a pack only when every
-- file in it is a skin file in the skins' own folder, and the game's own lookup table agrees with the listing (a pack
-- could otherwise carry a replacement for one of the game's files without showing it).
local M = {}
local FOLDER = "VotV/Content/Mods/VOTVCoop/"
local MAX_INDEX, MAX_FILES = 16 * 1024 * 1024, 4096

local function fstring(d, pos)
  local n; n, pos = string.unpack("<i4", d, pos)
  if n == 0 then return "", pos end
  if n > 0 then if n > 1024 then error("long name") end return d:sub(pos, pos + n - 2), pos + n end
  n = -n
  if n > 1024 then error("long name") end
  local t = {}
  for i = 0, n - 2 do local c = string.unpack("<I2", d, pos + 2 * i); if c > 127 then error("name") end t[#t + 1] = string.char(c) end
  return table.concat(t), pos + 2 * n
end

-- The engine's hash of a path inside a pack.
function M.path_hash(path, seed)
  local h = 0xcbf29ce484222325 + seed
  for i = 1, #path do h = (h ~ path:lower():byte(i)) * 0x100000001b3; h = h * 0x100000001b3 end      -- two bytes per letter, the second is 0
  return h
end

-- read(offset, length) -> bytes (offset from 0). Returns { mount =, files = { path = entry }, count =, hashes_agree = } or nil, why.
function M.read(read, size)
  local ok, r = pcall(function()
    if size < 300 then error("too small") end
    local tail = read(size - 221, 221)
    local magic, version, at, length = string.unpack("<I4I4I8I8", tail, 18)
    if magic ~= 0x5A6F12E1 or version ~= 11 then error("not a pack of this engine version") end
    if tail:byte(17) ~= 0 then error("encrypted") end
    if length > MAX_INDEX or at + length > size then error("index out of range") end
    local d = read(at, length)
    local mount, pos = fstring(d, 1)
    local n, seed
    n, seed, pos = string.unpack("<i4i8", d, pos)
    if n < 0 or n > MAX_FILES then error("too many files") end
    local has; has, pos = string.unpack("<i4", d, pos)
    local hash_at, hash_len
    if has ~= 0 then hash_at, hash_len, pos = string.unpack("<I8I8", d, pos); pos = pos + 20 end
    has, pos = string.unpack("<i4", d, pos)
    if has == 0 then error("no listing") end
    local dir_at, dir_len
    dir_at, dir_len, pos = string.unpack("<I8I8", d, pos)
    if dir_len > MAX_INDEX or dir_at + dir_len > size then error("listing out of range") end
    local l = read(dir_at, dir_len)
    local dirs; dirs, pos = string.unpack("<i4", l, 1)
    if dirs < 0 or dirs > MAX_FILES then error("too many folders") end
    local files, count = {}, 0
    for _ = 1, dirs do
      local dir, m; dir, pos = fstring(l, pos); m, pos = string.unpack("<i4", l, pos)
      if m < 0 or count + m > MAX_FILES then error("too many files") end
      for _ = 1, m do
        local name, entry
        name, pos = fstring(l, pos); entry, pos = string.unpack("<i4", l, pos)
        local path = (dir == "/" and "" or dir) .. name
        if files[path] then error("listed twice") end
        files[path] = entry; count = count + 1
      end
    end
    local agree = false
    if hash_at then
      if hash_len > MAX_INDEX or hash_at + hash_len > size then error("table out of range") end
      local h = read(hash_at, hash_len)
      local k, p = string.unpack("<i4", h, 1)
      local by_hash = {}
      if k == count then
        for _ = 1, k do local x, e; x, e, p = string.unpack("<i8i4", h, p); by_hash[x] = e end
        agree = true
        for path, e in pairs(files) do if by_hash[M.path_hash(path, seed)] ~= e then agree = false end end
      end
    end
    return { mount = mount, files = files, count = count, listed = n, hashes_agree = agree }
  end)
  if ok then return r end
  return nil, tostring(r):gsub("^.-:%d+: ", "")
end

-- The skins in a pack. A model with parts of its own ("fox", "fox_body", "fox_face_blink") is one skin.
function M.skins(index)
  local names, textured = {}, {}
  for path in pairs(index.files) do
    local n = (index.mount:gsub("^%.%./%.%./%.%./", "") .. path):match("VotV/Content/Mods/VOTVCoop/([%w_%-]+)%.uasset$")
    if n then if n:sub(1, 4) == "tex_" then textured[n:sub(5)] = true else names[#names + 1] = n end end
  end
  table.sort(names, function(a, b) if #a ~= #b then return #a < #b end return a < b end)
  local out = {}
  for _, n in ipairs(names) do
    local part = false
    for _, o in ipairs(out) do
      if n:sub(1, #o + 1) == o .. "_" then
        local rest = n:sub(#o + 2)
        if not textured[n] or rest == "outline" or rest == "body" or rest == "physics" or rest:sub(1, 4) == "face" then part = true end
      end
    end
    if not part and #n <= 48 then out[#out + 1] = n end
  end
  table.sort(out)
  return out
end

function M.skins_only(index)
  if index.mount ~= "../../../" then return nil, "it is not mounted where skins belong" end
  if not index.hashes_agree or index.listed ~= index.count then return nil, "its listing does not match its contents" end
  for path in pairs(index.files) do
    local name, ext = path:match("^" .. FOLDER:gsub("%-", "%%-") .. "([%w_%-]+)%.(%w+)$")
    if not name or not ({ uasset = true, uexp = true, ubulk = true, uptnl = true })[ext] then return nil, "it holds something that is not a skin" end
  end
  local s = M.skins(index)
  if #s == 0 then return nil, "there is no skin in it" end
  return s
end
return M
