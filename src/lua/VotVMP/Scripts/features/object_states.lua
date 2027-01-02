-- Feature: what loose objects are like besides where they are: switched on or off, how much is left, broken, named.
-- Uses the same logic as the fixtures (fixture_core.lua), on the objects that object_core.lua shares; an object is
-- known here by its shared number. Contents of containers are not part of this, they have their own messages.
local U = require("util")
local P = require("proto")
local F = require("fixture_core")
local Drift = require("drift")
local G = require("game")
local T = G.tables

return function(S)
  if not VotVMPObj_LoadData or not S.objects then return nil end
  local M = { core = nil }
  local memory = {}            -- handle -> what drift.lua remembers

  -- What identifies the object or belongs to this copy only, and the state.
  local ID = { "class_3_%x+=%w+'\"[^\"]*\"'", "transform_8_%x+=%b()", 'key_64_%x+="[^"]*"', "key_64_%x+=[^,%)]+" }
  local BOX_INDEX = "ints_30_%x+=%b()"
  local function split(text, container)
    local id = {}
    local function out(pat)
      local a, b = text:find(pat)
      if not a then return end
      id[#id + 1] = text:sub(a, b)
      if text:sub(b + 1, b + 1) == "," then b = b + 1 end
      text = text:sub(1, a - 1) .. text:sub(b + 1)
    end
    for _, pat in ipairs(ID) do out(pat) end
    if container then out(BOX_INDEX) end
    return table.concat(id, ","), text:match("^%((.*)%)$") or ""
  end

  local function objects() return S.objects.core end
  -- A container's record names its entry in this copy's own list of contents. That number must never travel: on another
  -- copy it is somebody else's box, or none at all, and the game crashes on it. Known by the thing itself, because a new
  -- container is told about before its contents are looked at.
  local boxes = {}
  local left_out = {}
  local corded = {}                              -- class -> does it have a power cord
  local function without(class, text)
    if left_out[class] == nil then
      left_out[class] = false
      for _, e in ipairs(T.record_left_out) do if class:match("([^%.]+)$"):find(e[1]) then left_out[class] = e end end
    end
    if corded[class] then text = text:gsub(T.cord_pose, "") end                -- hangs a little differently on every copy
    return left_out[class] and text:gsub(left_out[class][2], "") or text
  end
  -- What was left out, from this copy's own record, for kinds that cannot be loaded without it.
  local function own_part(class, text)
    local e = left_out[class]
    local a = e and e.own and text:match((e[2]:gsub(",%?$", "")))
    local b = corded[class] and text:match((T.cord_pose:gsub(",%?$", "")))
    return (a and "," .. a or "") .. (b and "," .. b or "")
  end
  local function is_box(h, o)
    if o and o.items then return true end
    local class = o and o.class
    if class and boxes[class] == nil then boxes[class] = VotVMPObj_GetContents(h) ~= nil end
    return class and boxes[class] or false
  end
  local function is_part(o) return o.key:sub(1, 6) == "hinge/" end             -- a door or lid: only its switches matter, the game saves no more
  local function shared(class)
    local name = class:match("([^%.]+)$")
    for _, pat in ipairs(T.object_states_not_shared) do if name:find(pat) then return false end end
    return true
  end

  local quiet_kinds = {}
  local function numbers_ignored(class)
    if quiet_kinds[class] == nil then
      local name = class:match("([^%.]+)$")
      quiet_kinds[class] = false
      for _, pat in ipairs(T.object_numbers_ignored) do if name:find(pat[1]) then quiet_kinds[class] = pat[2] end end
    end
    return quiet_kinds[class]
  end

  -- Switches that are not in the record travel at the end of the state: "...|Active=1"
  local extra_kinds = {}
  local function extra_of(class)                 -- the list of its switches, or false
    if extra_kinds[class] == nil then
      extra_kinds[class] = false
      for _, e in ipairs(T.object_extra_flags) do
        if class:match("([^%.]+)$"):find(e[1]) then extra_kinds[class] = extra_kinds[class] or {}; table.insert(extra_kinds[class], e) end
      end
    end
    return extra_kinds[class]
  end
  -- Where its cord is plugged in, as something that means the same on every copy. nil: it has no cord.
  local function plug_of(h, o)
    if corded[o.class] == false then return nil end
    local kind, who, which = VotVMPObj_Plug(h)
    corded[o.class] = kind ~= nil
    if kind and M.core then M.core:look_often(tostring(o.id)) end
    if not kind or kind == "?" then return nil end                             -- "?": the cord is made a moment after the thing
    if kind == "O" then
      local other = objects().by_h[tonumber(who)]
      if not other then return nil end
      who = tostring(other.id)
    end
    return kind == "-" and "-" or kind .. ":" .. who .. ":" .. which
  end
  local function has_extra(o) return extra_of(o.class) or corded[o.class] ~= false end
  local to_plug = {}                             -- number -> socket that is not there yet, or cord that is not
  local function apply_plug(h, o, want)
    to_plug[o.id] = nil
    if not want or plug_of(h, o) == want then return true end
    local kind, who, which = want:match("^(%a):([^:]*):([^:]*)$")
    local there = true
    if kind == "O" then
      local other = objects().by_id[tonumber(who)]
      there = other and other.h
      who = tostring(there)
    end
    return there and VotVMPObj_SetPlug(h, kind or "-", who or "", which or "") or false
  end
  local function plug_later(now)
    for id, w in pairs(to_plug) do
      local o = objects().by_id[id]
      if now >= w.at then
        if not o or not o.h or apply_plug(o.h, o, w.want) or w.left <= 0 then to_plug[id] = nil
        else to_plug[id] = { want = w.want, at = now + 1000, left = w.left - 1 } end
      end
    end
  end
  local function with_extra(h, o, state)
    local list, t = o and extra_of(o.class), {}
    for i, e in ipairs(list or {}) do t[i] = e[2] .. "=" .. (VotVMPObj_Flag(h, e[2]) and 1 or 0) end
    local plug = o and plug_of(h, o)
    if plug then t[#t + 1] = "plug=" .. plug end
    if #t == 0 then return state end
    return state .. "|" .. table.concat(t, ",")
  end
  local function apply_extra(h, o, text)
    local plug = text and ("," .. text .. ","):match(",plug=([^,]*),")
    if plug and not apply_plug(h, o, plug) then to_plug[o.id] = { want = plug, at = U.now_ms() + 1000, left = 30 } end
    for _, e in ipairs(text and extra_of(o.class) or {}) do
      local value = ("," .. text .. ","):match("," .. e[2] .. "=(%d),")
      if value and (VotVMPObj_Flag(h, e[2]) or false) ~= (value == "1") then
        if e.on then
          VotVMPObj_Call(h, value == "1" and e.on or e.off)
          if e.clear then VotVMPObj_SetFlag(h, e.clear, false) end      -- left on, a door would latch again the moment it is opened
        else
          VotVMPObj_SetFlag(h, e[2], value == "1")
          if e.line then VotVMPObj_Timeline(h, e.line, value == "1") end
          if e.call then VotVMPObj_Call(h, e.call) end
        end
      end
    end
  end

  local EXTRA = "^(.*)|([%w_]+=[%w_=,:%-%.]*)$"
  local W = {}
  local sums = {}                                -- handle -> sum of the record when it was last taken apart
  function W.read(h)
    local o = objects() and objects().by_h[h]
    if o and is_part(o) and not extra_of(o.class) then return "" end
    local sum = VotVMPObj_Sum(h)
    if not sum then sums[h] = nil; return nil end
    if o and is_part(o) then return with_extra(h, o, "") end
    local known = memory[h]
    if known and sums[h] == sum and o and not has_extra(o) and not known.moving then return known.text end
    sums[h] = sum
    local data = VotVMPObj_GetData(h)
    if not data then return nil end
    if o then plug_of(h, o) end                          -- finds out whether it has a cord
    local _, state = split(o and without(o.class, data) or data, is_box(h, o))
    state = with_extra(h, o, state)
    local now = U.now_ms()
    local m = memory[h]
    if not m then memory[h] = Drift.new(state, now); return state end
    local rest, v = m.rest, m.v
    local text = Drift.look(m, state, now, o and numbers_ignored(o.class))
    m.moving = rest ~= m.rest or #v ~= #m.v            -- a number that runs has to be looked at even when it stands still
    for i = 1, math.min(#v, #m.v) do if v[i] ~= m.v[i] then m.moving = true end end
    return text
  end
  function W.apply(h, state)
    local c = objects()
    local o = c and c.by_h[h]
    if not o then return end
    if is_part(o) then return apply_extra(h, o, state:match("|(.*)$")) end
    plug_of(h, o)
    if not S.objects.host and W.near_enough(h, o, state) then
      local m = Drift.new(state, U.now_ms()); memory[h] = m
      return
    end
    local data = VotVMPObj_GetData(h) or "()"
    local id, have = split(without(o.class, data), is_box(h, o))
    local whole = state
    local record, extra = state:match(EXTRA)
    state = record or state
    if is_box(h, o) then state = state:gsub("ints_30_%x+=%b(),?", "") end          -- whatever a sender may have left in
    if state ~= have then
      local kind = T.loading[o.class:match("([^%.]+)$")]
      if kind then U.try("before loading", kind.before, G) end
      VotVMPObj_LoadData(h, "(" .. id .. (state ~= "" and "," or "") .. state .. own_part(o.class, data) .. ")")
      if kind then U.try("after loading", kind.after, G) end
      for _, e in ipairs(T.shown_after) do if o.class:match("([^%.]+)$"):find(e[1]) then VotVMPObj_Call(h, e[2]) end end
      c:after_load(o)                          -- loading sets up physics again; put it back the way it has to be
    end
    apply_extra(h, o, extra)
    local _, now_state = split(without(o.class, VotVMPObj_GetData(h) or "()"), is_box(h, o))
    local m = Drift.new(with_extra(h, o, now_state), U.now_ms())
    if Drift.split(whole) == m.rest then m.text = whole end
    memory[h] = m
  end
  function W.same(text) return (Drift.split(text)) end
  -- Numbers that run (ripening, growing, fuel) run on every copy, never quite alike. So that they do not come apart over
  -- hours, the host tells how they really are, one object after the other.
  local retell_i, retell_at = 0, 0
  local function retell_one(now)
    if now - retell_at < T.retell_ms then return end
    retell_at = now
    local list = M.core.list
    for _ = 1, math.min(#list, 60) do
      retell_i = retell_i % #list + 1
      local f = list[retell_i]
      local o, m = objects() and objects().by_h[f.i], memory[f.i]
      if o and m and #m.v > 0 and (m.moving or next(numbers_ignored(o.class) or {})) then
        local _, state = split(without(o.class, VotVMPObj_GetData(f.i) or "()"), is_box(f.i, o))
        state = with_extra(f.i, o, state)
        if state == "" or W.same(state) ~= m.rest then return end             -- about to be told anyway
        memory[f.i] = Drift.new(state, now)
        return M.core:retell(f, state)
      end
    end
  end
  -- What was told, when it is what this copy has too, give or take a little.
  function W.near_enough(h, o, whole)
    local rest, v = Drift.split(whole)
    local _, have = split(without(o.class, VotVMPObj_GetData(h) or "()"), is_box(h, o))
    local my_rest, mine = Drift.split(with_extra(h, o, have))
    if rest ~= my_rest or #v ~= #mine then return false end
    if #v > 0 and o.mode ~= "rest" then return true end                       -- in somebody's hands: not for the sake of a number
    for i, x in ipairs(v) do if math.abs(x - mine[i]) > 0.02 + 0.02 * math.abs(x) then return false end end
    return true
  end
  function W.place(h)
    local c = objects()
    local o = c and c.by_h[h]
    return o and (o.cur or o.pose)
  end
  function W.looked_at()
    local p, c = G.local_player(), objects()
    local a = p and c and p.lookAtActor
    if not U.valid(a) then return nil end
    local o = c.by_h[VotVMPObj_FromAddress(a:GetAddress())]
    return o and tostring(o.id)
  end
  function W.player() local c = objects(); return c and c.player end

  local function send(to, data)
    if S.objects.host then S.to_player(to, data) else S.to_keeper(data) end
  end
  -- Machines that take in what comes near them (discs) would do so on every copy, also with a thing another player holds or has
  -- just taken out. Only the copy whose player does it may: elsewhere the machine is told that it is busy for that moment.
  local arrived, busy = {}, {}                   -- number -> until when a new thing counts as somebody else's; machine -> its flag is ours
  local intakes = {}
  local function intake_of(class)
    if intakes[class] == nil then
      intakes[class] = false
      for _, e in ipairs(T.intakes) do if class:match("([^%.]+)$"):find(e.takes) then intakes[class] = e end end
    end
    return intakes[class]
  end
  local function hold_intakes(now)
    local c = objects()
    local near = {}
    local function look(o)
      local e = o.h and intake_of(o.class)
      local at = e and (o.cur or o.pose)
      if not at then return end
      for _, f in ipairs(M.core.list) do
        local m = c.by_h[f.i]
        local p = m and m.class:match("([^%.]+)$") == e.machine and (m.cur or m.pose)
        if p and (p[1] - at[1]) ^ 2 + (p[2] - at[2]) ^ 2 + (p[3] - at[3]) ^ 2 < e.near ^ 2 then near[f.i] = e.busy end
      end
    end
    for _, o in pairs(c.active) do if o.mode == "follow" then if intake_of(o.class) then arrived[o.id] = now + 1000 end end end
    for id, till in pairs(arrived) do
      local o = c.by_id[id]
      if not o or now > till or o.mode == "mine" then arrived[id] = nil else look(o) end
    end
    for h, flag in pairs(near) do
      if not busy[h] and not VotVMPObj_Flag(h, flag) then VotVMPObj_SetFlag(h, flag, true); busy[h] = flag end
    end
    for h, flag in pairs(busy) do if not near[h] then VotVMPObj_SetFlag(h, flag, false); busy[h] = nil end end
  end

  -- Slots here do not notice that another player takes something out of them.
  local slot_kinds, carried = {}, {}             -- class -> its entry or false; number -> until when it is looked at
  local function slot_of(class)
    if slot_kinds[class] == nil then
      slot_kinds[class] = false
      for _, e in ipairs(T.slots) do if class:match("([^%.]+)$"):find(e.takes) then slot_kinds[class] = e end end
    end
    return slot_kinds[class]
  end
  local function leave_slots(now)
    local c = objects()
    for id, o in pairs(c.active) do if o.mode == "follow" and slot_of(o.class) then carried[id] = now + 1000 end end
    for id, till in pairs(carried) do
      local o = c.by_id[id]
      if not o or not o.h or o.mode == "mine" or now > till then carried[id] = nil
      else local e = slot_of(o.class); VotVMPObj_LeaveSlot(o.h, e.slot, e.out, e.flag, e.far) end
    end
  end

  local owner
  local function stop()
    for h, flag in pairs(busy) do VotVMPObj_SetFlag(h, flag, false) end
    M.core, owner, memory, to_plug, arrived, busy, carried = nil, nil, {}, {}, {}, {}, {}
  end
  local function start(objs)
    owner = objs
    M.core = F.new({ host = S.objects.host, me = S.my_id, world = W, send = send, log = U.log, base = F.OBJECT_STATES, what = "object states" })
    local function add(o)
      if not o.h or not shared(o.class) then return end
      M.core:add(o.h, tostring(o.id))
      for _, e in ipairs(T.intakes) do if o.class:match("([^%.]+)$") == e.machine then M.core:look_often(tostring(o.id)) end end
    end
    for _, o in pairs(objs.by_id) do add(o) end
    objs.on_add = function(o) if S.media then S.media.came(o.class) end
      if M.core then add(o); M.core:refresh(tostring(o.id)) end
      if o.owner ~= S.my_id and intake_of(o.class) and M.core then local now = U.now_ms(); arrived[o.id] = now + 1500; hold_intakes(now) end end
    objs.on_drop = function(o) if M.core then M.core:remove(tostring(o.id)); if o.h then memory[o.h], busy[o.h] = nil, nil end end end
  end

  local messages = {}
  for kind = F.OBJECT_STATES, F.OBJECT_STATES + 5 do
    messages[kind] = {
      world = true,
      host = function(_, player, data) if M.core then M.core:receive(player.id, data, U.now_ms()) end end,
      client = function(data) if M.core then M.core:receive(nil, data, U.now_ms()) end end,
    }
  end
  local asked_at = 0
  S.add_feature({
    name = "object states",
    messages = messages,
    on_keeper = function() if owner ~= objects() then stop() end end,          -- after objects.lua has dropped its list
    on_player_removed = function(p) if M.core then M.core:player_gone(p.id) end end,
    on_leaving = stop,
    on_reset = stop,
    on_update = function(now)
      local objs = objects()
      if owner ~= objs then stop() end
      if not objs or not objs.ready then return end
      if not M.core then
        if #objs.place > 0 then return end         -- still putting a joined world in place
        start(objs); asked_at = now
        return
      end
      if not S.objects.host and not M.core.shared and now - asked_at > 4000 then asked_at = now; send(nil, string.pack("<B", F.OBJECT_STATES)) end
      M.core:update(now)
      for id, o in pairs(objs.active) do if o.mode == "mine" and is_part(o) then M.core:look(tostring(id), now) end end
      if next(to_plug) then plug_later(now) end
      hold_intakes(now)
      leave_slots(now)
      if S.objects.host then retell_one(now) end
    end,
  })
  return M
end
