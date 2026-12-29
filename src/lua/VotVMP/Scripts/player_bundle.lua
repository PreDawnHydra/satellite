-- A player's personal part of a world save, as a self-contained bundle, and how to put one back into a world.
--
-- Where the game keeps a player's things in its save file:
--   * a handful of top-level properties (position, vitals, worn gear, the held item, ...), and
--   * the shared "container stack": one list of item lists for every container in the world. The player's
--     inventory is one fixed entry of it. A container being carried (a box in the inventory, a worn backpack)
--     is saved as an item that refers to its own entry of that list by number, and its contents may again hold
--     containers.
-- A bundle is a small save file holding the personal properties plus a private copy of the container stack with
-- just the player's entry and every entry reachable from the player's things, renumbered to be self-consistent.
-- Putting a bundle into a world swaps the personal properties, puts the player's entry in place and appends the
-- other entries at the end of the world's stack, renumbering the references.
--
-- Pure data code: no game or UE4SS calls, so it runs (and is tested) in a plain Lua interpreter.
local Gv = require("gvas")

-- cfg = {
--   names        = set of personal top-level property names,
--   aligned      = set of personal array properties that must have the same length as the world's to be used,
--   stack        = name of the container stack property,
--   save_struct  = struct name of one saved object,
--   player_index = the stack entry that is the player's inventory (0-based, as the game counts),
--   is_container = function(class_path) -> true when objects of that class refer to a stack entry,
--   max_entries  = most stack entries a bundle may carry,
-- }
return function(cfg)
  local M = {}
  local PLAYER = cfg.player_index + 1          -- Lua index of the player's entry
  local MAX_ENTRIES = cfg.max_entries or 4096

  -- Finds, under the property list at `pos` of `d`, every saved container object and reports where its stack
  -- index is stored: fn(position_of_the_integer, index_value).
  local function each_ref(d, pos, fn)
    Gv.find_structs(d, pos, cfg.save_struct, function(item)
      local class, int_pos
      Gv.scan_list(d, item, function(name, type_name, value, size, _, sub)
        local short = Gv.short(name)
        if short == "class" and type_name == "ObjectProperty" and size >= 4 then
          local len = string.unpack("<i4", d, value)
          if len > 1 and len <= size - 4 then class = d:sub(value + 4, value + 4 + len - 2) end
        elseif short == "ints" and type_name == "ArrayProperty" and sub == "StructProperty" then
          local count, _, first = Gv.struct_array_header(d, value)
          if count >= 1 then
            local done = false
            Gv.scan_list(d, first, function(n2, t2, v2, s2)
              if not done and t2 == "ArrayProperty" and Gv.short(n2) == "ints" and s2 >= 8 then
                if string.unpack("<i4", d, v2) >= 1 then int_pos = v2 + 4 end
                done = true
              end
            end)
          end
        end
      end)
      if class and int_pos and cfg.is_container(class) then fn(int_pos, (string.unpack("<i4", d, int_pos))) end
    end)
  end

  -- Rewrites the stack indexes inside `d` (a property list starting at 1) using map[old 0-based] = new 0-based.
  -- References to entries that are not in the map are set to -1, which the game reads as "no entry yet" and
  -- replaces with a new empty one: a carried container can lose contents that way, but can never show or eat
  -- the contents of somebody else's container.
  local function remap(d, map)
    local patches = {}
    each_ref(d, 1, function(pos, index)
      if index >= 0 then patches[#patches + 1] = { pos, map[index] or -1 } end
    end)
    return Gv.patch_ints(d, patches)
  end
  local function remap_prop(prop, map)
    local bytes = remap(prop.bytes .. Gv.NONE, map)
    return { name = prop.name, type = prop.type, value_offset = prop.value_offset, bytes = bytes:sub(1, #prop.bytes) }
  end

  local function open_stack(parts)
    local prop = Gv.find(parts, cfg.stack)
    if not prop then return nil end
    return Gv.open_struct_array(prop)
  end

  -- An entry with nothing in it, shaped like `entry`.
  local function emptied(entry)
    local out
    Gv.scan_list(entry, 1, function(name, type_name, value, size, start, sub)
      if not out and type_name == "ArrayProperty" and sub == "StructProperty" then
        local prop = { name = name, type = type_name, bytes = entry:sub(start, value + size - 1), value_offset = value - start + 1 }
        local arr = Gv.open_struct_array(prop)
        arr.elements = {}
        out = entry:sub(1, start - 1) .. Gv.close_struct_array(arr).bytes .. entry:sub(value + size)
      end
    end)
    return out or entry
  end

  local function personal_props(parts)
    local list = {}
    for _, p in ipairs(parts.props) do if cfg.names[p.name] then list[#list + 1] = p end end
    return list
  end

  -------------------------------------------------------------------------------------------------------------
  -- Player side: the bundle of the player whose save file this is.
  function M.extract(save_bytes)
    local parts, why = Gv.split(save_bytes)
    if not parts then return nil, why end
    local ok, result = pcall(function()
      local props = personal_props(parts)
      local stack = open_stack(parts)
      local out = { header = parts.header, tail = parts.tail, props = {} }
      if not stack or not stack.elements[PLAYER] then
        for _, p in ipairs(props) do out.props[#out.props + 1] = remap_prop(p, {}) end
        return Gv.join(out)
      end
      -- every entry reachable from the player's things, in the order found
      -- (a reference to the player's own entry would be a container holding itself: never followed or kept)
      local map, order = {}, { cfg.player_index }
      local function visit(d)
        each_ref(d, 1, function(_, index)
          if index >= 0 and index ~= cfg.player_index and map[index] == nil and stack.elements[index + 1] then
            if #order >= MAX_ENTRIES then error("too many nested containers") end
            map[index] = #order
            order[#order + 1] = index
          end
        end)
      end
      for _, p in ipairs(props) do visit(p.bytes .. Gv.NONE) end
      local i = 1
      while i <= #order do visit(stack.elements[order[i] + 1]); i = i + 1 end
      for _, p in ipairs(props) do out.props[#out.props + 1] = remap_prop(p, map) end
      local entries = {}
      for n, index in ipairs(order) do entries[n] = remap(stack.elements[index + 1], map) end
      stack.elements = entries
      out.props[#out.props + 1] = Gv.close_struct_array(stack)
      return Gv.join(out)
    end)
    if not ok then return nil, "could not read the save (" .. tostring(result) .. ")" end
    return result
  end

  -- Host side: is this a bundle we are willing to keep? Returns the parsed bundle or nil and a reason.
  function M.check(bundle_bytes)
    local parts, why = Gv.split(bundle_bytes)
    if not parts then return nil, why end
    local ok, result = pcall(function()
      local seen = {}
      for _, p in ipairs(parts.props) do
        if not cfg.names[p.name] and p.name ~= cfg.stack then error("unexpected property " .. p.name) end
        if seen[p.name] then error("property " .. p.name .. " appears twice") end
        seen[p.name] = true
      end
      local stack = open_stack(parts)
      local count = stack and #stack.elements or 0
      if count > MAX_ENTRIES then error("too many container entries") end
      local function check_refs(d)
        each_ref(d, 1, function(_, index)
          if index >= count or index == 0 then error("container reference out of range") end
        end)
      end
      for _, p in ipairs(parts.props) do if p.name ~= cfg.stack then check_refs(p.bytes .. Gv.NONE) end end
      if stack then for _, e in ipairs(stack.elements) do check_refs(e) end end
      return { parts = parts, stack = stack }
    end)
    if not ok then return nil, "not a valid player save (" .. tostring(result) .. ")" end
    return result
  end

  -- Host side: the world as one player should receive it. bundle_bytes = nil for a player who has never been
  -- here: they get no personal properties at all (the game then starts them fresh) and an empty inventory.
  -- Returns the new world bytes, or nil and a reason (the caller must not send the unchanged world instead:
  -- it holds the host's own character).
  function M.apply(world_bytes, bundle_bytes)
    local world, why = Gv.split(world_bytes)
    if not world then return nil, why end
    local bundle
    if bundle_bytes then
      bundle, why = M.check(bundle_bytes)
      if not bundle then return nil, why end
    end
    local ok, result = pcall(function()
      local stack = open_stack(world)
      local base = stack and #stack.elements or 0            -- entries the world has
      local mine = bundle and bundle.stack and bundle.stack.elements or {}
      -- bundle entry 0 becomes the player's entry; bundle entry j > 0 becomes world entry (first free + j - 1)
      local first_free = math.max(base, PLAYER)
      local map = {}
      for j = 1, #mine - 1 do map[j] = first_free + j - 1 end

      local from = { props = {} }
      if bundle then
        for _, p in ipairs(bundle.parts.props) do
          if p.name ~= cfg.stack then
            local use = true
            if cfg.aligned[p.name] then
              local theirs, ours = Gv.array_count(p), Gv.array_count(Gv.find(world, p.name))
              use = theirs == ours        -- no longer lines up with this world: drop it, the game uses defaults
            end
            if use then from.props[#from.props + 1] = remap_prop(p, map) end
          end
        end
      end
      local out = Gv.replace(world, from, cfg.names)

      if stack or #mine > 0 then
        if not stack then
          -- the world has no container stack at all yet: start one from the bundle's
          stack = { prop = bundle.stack.prop, struct = bundle.stack.struct, inner = bundle.stack.inner, elements = {} }
        end
        local entries = stack.elements
        local template = entries[PLAYER] or mine[1]
        if template then
          for i = #entries + 1, PLAYER do entries[i] = emptied(template) end
          entries[PLAYER] = mine[1] and remap(mine[1], map) or emptied(entries[PLAYER])
        end
        for j = 2, #mine do entries[first_free + j - 1] = remap(mine[j], map) end
        local prop = Gv.close_struct_array(stack)
        local placed = false
        for i, p in ipairs(out.props) do
          if p.name == cfg.stack then out.props[i] = prop; placed = true end
        end
        if not placed then out.props[#out.props + 1] = prop end
      end
      return Gv.join(out)
    end)
    if not ok then return nil, "could not build the world for this player (" .. tostring(result) .. ")" end
    return result
  end

  -------------------------------------------------------------------------------------------------------------
  -- Taking over a level from somebody else's save while one's own game runs in another level (features/world_keep.lua).
  -- Containers name their contents by number in one list for the whole save. Both saves come from the same world, so a
  -- number mostly means the same container in both; where one's own game uses a number itself, theirs gets a new one.

  -- Step 1: what their save refers to.
  function M.study(theirs)
    local parts, why = Gv.split(theirs)
    if not parts then return nil, why end
    local ok, result = pcall(function()
      local stack = open_stack(parts)
      local out = { parts = parts, refs = {}, own = {} }
      out.stack = stack or { elements = {} }
      for _, p in ipairs(parts.props) do
        if p.name ~= cfg.stack then
          local list = {}
          each_ref(p.bytes .. Gv.NONE, 1, function(pos, index) if index >= 0 then list[#list + 1] = { pos, index } end end)
          if cfg.names[p.name] then for _, r in ipairs(list) do out.own[#out.own + 1] = r[2] end
          else out.refs[p.name] = list end
        end
      end
      return out
    end)
    if not ok then return nil, "could not read the save (" .. tostring(result) .. ")" end
    return result
  end

  -- Step 2: their save, changed so that its properties and its container list can be copied into the save of one's own
  -- running game. mine = that save's bytes, live = numbers in use by what is loaded here right now, only = names of the
  -- properties that will be copied (nil: all but the personal ones).
  function M.merge(theirs, mine, live, only)
    local parts, why = Gv.split(mine)
    if not parts then return nil, why end
    local ok, result = pcall(function()
      local my_stack = open_stack(parts)
      local ours, other = my_stack and my_stack.elements or {}, theirs.stack.elements
      local function children(entries, index, fn)
        local e = entries[index + 1]
        if e then each_ref(e, 1, function(_, i) if i >= 0 then fn(i) end end) end
      end
      local function reach(entries, from, into)
        local todo = {}
        local function add(i) if not into[i] and entries[i + 1] then into[i] = true; todo[#todo + 1] = i end end
        for _, i in ipairs(from) do add(i) end
        while #todo > 0 do children(entries, table.remove(todo), add) end
        return into
      end
      -- in use here: what the player has, and what stands in the level around them
      local start = { cfg.player_index }
      for _, i in ipairs(live or {}) do if i >= 0 then start[#start + 1] = i end end
      for _, p in ipairs(parts.props) do
        if cfg.names[p.name] then each_ref(p.bytes .. Gv.NONE, 1, function(_, i) if i >= 0 then start[#start + 1] = i end end) end
      end
      local used = reach(ours, start, {})
      -- needed from theirs
      local wanted = {}
      for name, list in pairs(theirs.refs) do
        if not only or only[name] then for _, r in ipairs(list) do if r[2] ~= cfg.player_index then wanted[#wanted + 1] = r[2] end end end
      end
      local need = reach(other, wanted, {})
      need[cfg.player_index] = nil
      local theirs_own = reach(other, table.move(theirs.own, 1, #theirs.own, 2, { cfg.player_index }), {})
      local entries, map, free = {}, {}, math.max(#ours, #other)
      for i = 1, #ours do entries[i] = ours[i] end
      local order = {}
      for i in pairs(need) do order[#order + 1] = i end
      table.sort(order)
      for _, i in ipairs(order) do
        if used[i] then map[i] = free; free = free + 1 else map[i] = i end
      end
      local blank = (other[1] or ours[1]) and emptied(other[1] or ours[1])
      for i = 0, free - 1 do
        -- numbers nobody here is known to use: whatever theirs has there, unless it was in their pockets
        if not only and not used[i] and not need[i] and other[i + 1] then entries[i + 1] = theirs_own[i] and blank or other[i + 1] end
        if not entries[i + 1] then entries[i + 1] = blank end
      end
      for _, i in ipairs(order) do entries[map[i] + 1] = remap(other[i + 1], map) end
      local out = { header = theirs.parts.header, tail = theirs.parts.tail, props = {} }
      for _, p in ipairs(theirs.parts.props) do
        local refs = theirs.refs[p.name]
        if refs and (not only or only[p.name]) then
          local patches = {}
          for _, r in ipairs(refs) do if (map[r[2]] or -1) ~= r[2] then patches[#patches + 1] = { r[1], map[r[2]] or -1 } end end
          out.props[#out.props + 1] = { name = p.name, type = p.type, value_offset = p.value_offset, bytes = Gv.patch_ints(p.bytes, patches) }
        end
      end
      local form = my_stack or theirs.stack
      if form.prop then
        form.elements = entries
        out.props[#out.props + 1] = Gv.close_struct_array(form)
      end
      return Gv.join(out)
    end)
    if not ok then return nil, "could not put the two together (" .. tostring(result) .. ")" end
    return result
  end

  -- For tests and diagnostics: a readable summary of a save or bundle.
  -- { props = {name -> byte size}, entries = { {classes...}, ... }, refs = { "where:index", ... } }
  function M.describe(bytes)
    local parts = assert(Gv.split(bytes))
    local out = { props = {}, entries = {}, refs = {} }
    local function classes(d)
      local list = {}
      Gv.find_structs(d, 1, cfg.save_struct, function(item)
        Gv.scan_list(d, item, function(name, type_name, value, size)
          if Gv.short(name) == "class" and type_name == "ObjectProperty" and size > 5 then
            local len = string.unpack("<i4", d, value)
            list[#list + 1] = d:sub(value + 4, value + 4 + len - 2):match("([^%.]+)$")
          end
        end)
      end)
      return list
    end
    for _, p in ipairs(parts.props) do
      out.props[p.name] = #p.bytes
      if cfg.names[p.name] then
        each_ref(p.bytes .. Gv.NONE, 1, function(_, index) out.refs[#out.refs + 1] = p.name .. ":" .. index end)
      end
    end
    local stack = open_stack(parts)
    if stack then
      for i, e in ipairs(stack.elements) do
        out.entries[i] = classes(e)
        each_ref(e, 1, function(_, index) out.refs[#out.refs + 1] = "entry" .. (i - 1) .. ":" .. index end)
      end
    end
    return out
  end

  return M
end
