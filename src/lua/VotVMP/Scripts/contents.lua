-- The contents of a container as text, the way the native layer reads and writes it:
--   (obj_11_<id>=((<item>),(<item>),...))      or () when empty
-- Splits that into items, tells what was taken out and put in between two states, and puts a list together again.
-- An item is known by the unique key the game saves it under. Pure text work, tested offline.
local M = {}

-- { { key =, text = }, ... } or nil when the text is not a contents list, and how many blank items were left out
function M.parse(text)
  if text == "" or text == "()" then return {}, 0 end
  local blanks = 0
  local field, start = text:match("^%(([%w_]+)=%(()")
  if not field then return nil end
  local items, depth, from, pos = {}, 0, nil, start
  while true do
    local at, _, c = text:find('([%(%)"])', pos)
    if not at then return nil end
    if c == '"' then
      local q = at + 1                                     -- skip the quoted string, minding \" inside it
      while true do
        local e, _, d = text:find('(["\\])', q)
        if not e then return nil end
        if d == '"' then at = e; break end
        q = e + 2
      end
    elseif c == "(" then
      if depth == 0 then from = at end
      depth = depth + 1
    else
      if depth == 0 then if at == #text - 1 then return items, blanks end return nil end      -- the end of the list
      depth = depth - 1
      if depth == 0 then
        local item = text:sub(from, at)
        if item == "()" then blanks = blanks + 1; goto blank end                                -- nothing at all, left behind by "no items" (see build)
        local key = item:match('key_64_%x+="([^"]*)"') or item:match("key_64_%x+=([^,%)]+)") or ""
        if key == "" or key == "None" then key = "=" .. item end           -- nameless: known by all it is
        items[#items + 1] = { key = key:lower(), text = item }
        ::blank::
      end
    end
    pos = at + 1
  end
end

function M.build(field, items)
  if #items == 0 then return "()" end                      -- the engine reads "field=()" as one blank item
  local t = {}
  for i, it in ipairs(items) do t[i] = it.text end
  return "(" .. field .. "=(" .. table.concat(t, ",") .. "))"
end

local function count(items)
  local n = {}
  for _, it in ipairs(items) do n[it.key] = (n[it.key] or 0) + 1 end
  return n
end
-- What happened between old and new: keys taken out, items put in.
function M.diff(old, new)
  local a, b, out, into = count(old), count(new), {}, {}
  for _, it in ipairs(old) do
    if (b[it.key] or 0) > 0 then b[it.key] = b[it.key] - 1 else out[#out + 1] = it.key end
  end
  for _, it in ipairs(new) do
    if (a[it.key] or 0) > 0 then a[it.key] = a[it.key] - 1 else into[#into + 1] = it end
  end
  return out, into
end
-- Removes the first item with this key. true when there was one.
function M.take(items, key)
  for i, it in ipairs(items) do if it.key == key then table.remove(items, i); return true end end
  return false
end
-- A number that is the same for the same set of items, whatever their order.
function M.sum(items)
  local s = #items
  for _, it in ipairs(items) do
    local h = 0xcbf29ce484222325
    for i = 1, #it.key do h = (h ~ it.key:byte(i)) * 0x100000001b3 end
    s = s + (h ~ (h >> 31))
  end
  return s
end

return M
