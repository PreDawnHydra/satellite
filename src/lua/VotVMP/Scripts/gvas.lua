-- Unreal save files (GVAS): split one into its top-level properties and put it back together, byte for byte.
-- Property tags are parsed; values stay opaque byte strings unless a caller opens one up (arrays of structs and
-- the game's own structs can be walked). Nothing here knows what the game stores, so it keeps working when the
-- game changes what is inside a property. No game or UE4SS calls: this file runs in a plain Lua interpreter.
local M = {}

local function read_fstring(d, pos)
  local len
  len, pos = string.unpack("<i4", d, pos)
  if len == 0 then return "", pos end
  if len < 0 then                                   -- UTF-16
    local bytes = -len * 2
    return d:sub(pos, pos + bytes - 3), pos + bytes
  end
  return d:sub(pos, pos + len - 2), pos + len       -- drop the trailing NUL
end

-- Position right after a property tag's type-specific part, i.e. where the value bytes begin.
local function skip_tag_extra(d, pos, type_name)
  if type_name == "StructProperty" then
    local _; _, pos = read_fstring(d, pos); pos = pos + 16
  elseif type_name == "BoolProperty" then
    pos = pos + 1
  elseif type_name == "ByteProperty" or type_name == "EnumProperty" or type_name == "ArrayProperty" or type_name == "SetProperty" then
    local _; _, pos = read_fstring(d, pos)
  elseif type_name == "MapProperty" then
    local _; _, pos = read_fstring(d, pos); _, pos = read_fstring(d, pos)
  end
  local has_guid = d:byte(pos); pos = pos + 1
  if has_guid ~= 0 then pos = pos + 16 end
  return pos
end

local function fstring(s) return string.pack("<i4", #s + 1) .. s .. "\0" end
M.NONE = fstring("None")

-- Walks one property list in place (no copying). fn(name, type, value_pos, size, start_pos, struct_or_inner_name)
-- is called per property; returns the position right after the list's closing "None".
function M.scan_list(d, pos, fn)
  while true do
    local start = pos
    local name, type_name, size
    name, pos = read_fstring(d, pos)
    if name == "None" then return pos end
    type_name, pos = read_fstring(d, pos)
    size, pos = string.unpack("<i4", d, pos)
    pos = pos + 4                                   -- array index
    local sub
    if type_name == "StructProperty" or type_name == "ArrayProperty" then sub = read_fstring(d, pos) end
    local value = skip_tag_extra(d, pos, type_name)
    pos = value + size
    if size < 0 or pos > #d + 1 then error("property " .. name .. " has an impossible size") end
    if fn then fn(name, type_name, value, size, start, sub) end
  end
end

-- The header of an array of structs, found at the start of the array's value.
-- Returns count, struct name, position of the first element.
function M.struct_array_header(d, value_pos)
  local count, pos = string.unpack("<i4", d, value_pos)
  local _, type_name, struct
  _, pos = read_fstring(d, pos)
  type_name, pos = read_fstring(d, pos)
  if type_name ~= "StructProperty" then error("array does not hold structs") end
  pos = pos + 8
  struct, pos = read_fstring(d, pos)
  pos = pos + 17
  if count < 0 or count > #d then error("array has an impossible length") end
  return count, struct, pos
end

-- A property that is an array of structs, opened up: { prop =, struct =, head = bytes before the count,
-- inner = the inner tag bytes, elements = { bytes of each element's property list, ... } }
function M.open_struct_array(prop)
  local d = prop.bytes
  local count, struct, pos = M.struct_array_header(d, prop.value_offset)
  local out = { prop = prop, struct = struct, inner = d:sub(prop.value_offset + 4, pos - 1), elements = {} }
  for i = 1, count do
    local stop = M.scan_list(d, pos)
    out.elements[i] = d:sub(pos, stop - 1)
    pos = stop
  end
  if pos ~= #d + 1 then error("array " .. prop.name .. " has trailing bytes") end
  return out
end

-- The reverse: a property with the same tag holding arr.elements, with every size field recomputed.
function M.close_struct_array(arr)
  local prop = arr.prop
  local body = table.concat(arr.elements)
  -- inner tag: name, "StructProperty", size (i4) + array index (i4), struct name, guid, flag
  local _, p = read_fstring(arr.inner, 1)
  _, p = read_fstring(arr.inner, p)
  local inner = arr.inner:sub(1, p - 1) .. string.pack("<i4", #body) .. arr.inner:sub(p + 4)
  local value = string.pack("<i4", #arr.elements) .. inner .. body
  local _, q = read_fstring(prop.bytes, 1)
  _, q = read_fstring(prop.bytes, q)
  local bytes = prop.bytes:sub(1, q - 1) .. string.pack("<i4", #value) .. prop.bytes:sub(q + 4, prop.value_offset - 1) .. value
  return { name = prop.name, type = prop.type, bytes = bytes, value_offset = prop.value_offset }
end

-- Property names carry a generated suffix in user structs ("ints_30_E691..."); this is the readable part.
function M.short(name) return name:match("^(.-)_%d+_%x+$") or name end

-- Calls fn(pos) for the property list of every struct of type `wanted` found under the property list at `pos`,
-- looking through arrays, through the game's own structs (their names start with "struct_") and through maps from a name
-- to a struct (what separate areas look like).
function M.find_structs(d, pos, wanted, fn)
  return M.scan_list(d, pos, function(_, type_name, value, size, start, sub)
    if type_name == "StructProperty" then
      if sub == wanted then fn(value)
      elseif sub:sub(1, 7) == "struct_" then M.find_structs(d, value, wanted, fn) end
    elseif type_name == "ArrayProperty" and sub == "StructProperty" then
      local count, struct, p = M.struct_array_header(d, value)
      local descend = struct ~= wanted and struct:sub(1, 7) == "struct_"
      if struct == wanted or descend then
        for _ = 1, count do
          if descend then p = M.find_structs(d, p, wanted, fn) else fn(p); p = M.scan_list(d, p) end
        end
      end
    elseif type_name == "MapProperty" then
      local _, p = read_fstring(d, start)
      _, p = read_fstring(d, p)
      local key, held
      key, p = read_fstring(d, p + 8)
      held = read_fstring(d, p)
      if key == "NameProperty" and held == "StructProperty" and size >= 8 then
        local removed, count, q = string.unpack("<i4i4", d, value)
        if removed == 0 then
          for _ = 1, count do
            _, q = read_fstring(d, q)
            q = M.find_structs(d, q, wanted, fn)
          end
        end
      end
    end
  end)
end

-- Overwrites 4-byte integers inside a byte string. patches = { {pos, value}, ... } in any order.
function M.patch_ints(d, patches)
  if #patches == 0 then return d end
  table.sort(patches, function(a, b) return a[1] < b[1] end)
  local t, at = {}, 1
  for _, p in ipairs(patches) do
    t[#t + 1] = d:sub(at, p[1] - 1)
    t[#t + 1] = string.pack("<i4", p[2])
    at = p[1] + 4
  end
  t[#t + 1] = d:sub(at)
  return table.concat(t)
end

-- Returns { header = bytes, props = { {name=, type=, bytes=, value_offset=}, ... }, tail = bytes } or nil and a
-- reason.
function M.split(d)
  if type(d) ~= "string" or d:sub(1, 4) ~= "GVAS" then return nil, "not a save file" end
  local ok, result = pcall(function()
    local pos = 5 + 4 + 4 + 2 + 2 + 2 + 4           -- magic, save version, package version, engine version
    local _; _, pos = read_fstring(d, pos)          -- engine branch
    local count
    _, count, pos = string.unpack("<i4i4", d, pos)  -- custom version format, count
    if count < 0 or count > 4096 then error("impossible version table") end
    pos = pos + count * 20
    _, pos = read_fstring(d, pos)                   -- save game class
    local out = { header = d:sub(1, pos - 1), props = {} }
    local stop = M.scan_list(d, pos, function(name, type_name, value, size, start)
      out.props[#out.props + 1] = { name = name, type = type_name, bytes = d:sub(start, value + size - 1), value_offset = value - start + 1 }
    end)
    out.tail = d:sub(stop - #M.NONE)
    return out
  end)
  if not ok then return nil, "damaged save file (" .. tostring(result) .. ")" end
  return result
end

function M.join(parts)
  local t = { parts.header }
  for _, p in ipairs(parts.props) do t[#t + 1] = p.bytes end
  t[#t + 1] = parts.tail
  return table.concat(t)
end

-- Number of elements of an array property, or nil for anything else.
function M.array_count(prop)
  if not prop or prop.type ~= "ArrayProperty" or #prop.bytes < prop.value_offset + 3 then return nil end
  return (string.unpack("<i4", prop.bytes, prop.value_offset))
end

function M.find(parts, name)
  for _, p in ipairs(parts.props) do if p.name == name then return p end end
  return nil
end

-- Only the properties whose names are in the set, as a small save file of their own (same header and tail).
function M.extract(parts, names)
  local out = { header = parts.header, tail = parts.tail, props = {} }
  for _, p in ipairs(parts.props) do
    if names[p.name] then out.props[#out.props + 1] = p end
  end
  return out
end

-- Replaces the named properties of `base` with those of `from`. A named property missing from `from` is removed
-- from the result, so the game falls back to its default for it; one missing from `base` is added at the end.
function M.replace(base, from, names)
  local by_name = {}
  for _, p in ipairs(from.props) do
    if names[p.name] then by_name[p.name] = p end
  end
  local out = { header = base.header, tail = base.tail, props = {} }
  local used = {}
  for _, p in ipairs(base.props) do
    if names[p.name] then
      if by_name[p.name] and not used[p.name] then used[p.name] = true; out.props[#out.props + 1] = by_name[p.name] end
    else
      out.props[#out.props + 1] = p
    end
  end
  for _, p in ipairs(from.props) do
    if names[p.name] and not used[p.name] then used[p.name] = true; out.props[#out.props + 1] = p end
  end
  return out
end

return M
