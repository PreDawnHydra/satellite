-- Offline test of the multiplayer window: builds it from stand-in widgets and presses every button the way a mouse does
-- (down, up over the button, seen by M.update), on every page. Any error the menu would only write to the log fails it.
package.path = arg[1] .. "/src/lua/VotVMP/Scripts/?.lua;" .. package.path
local failed, passed = 0, 0
local function test(name, fn) local ok, e = xpcall(fn, debug.traceback); if ok then passed = passed + 1; print("ok    " .. name) else failed = failed + 1; print("FAIL  " .. name .. "\n" .. e) end end

-- A widget that takes any call and has any field. What the menu relies on is real: children, parents, texts, visibility.
local W = {}
local function widget(kind) return setmetatable({ kind = kind, children = {}, vis = 0, words = "", dead = false, parent = false, inview = false, down = false, over = false, hint = "" }, W) end
local methods = {}
function methods:IsValid() return not self.dead end
function methods:SetVisibility(v) self.vis = v end
function methods:GetVisibility() return self.vis end
function methods:IsVisible() return self.vis ~= 1 and self.vis ~= 2 end
function methods:GetParent() return self.parent or nil end
function methods:RemoveFromParent() self.parent = false; self.inview = false end
function methods:SetHintText(t) self.hint = t:ToString() end
local function adopt(self, c) self.children[#self.children + 1] = c; c.parent = self; return widget("slot") end
methods.AddChild, methods.AddChildToCanvas, methods.AddChildToVerticalBox, methods.SetContent = adopt, adopt, adopt, adopt
function methods:ClearChildren() for _, c in ipairs(self.children) do c.parent = false end self.children = {} end
function methods:GetChildAt(i) return self.children[i + 1] or widget("child") end
function methods:GetChildIndex(c) for i, x in ipairs(self.children) do if x == c then return i - 1 end end return -1 end
function methods:GetChildrenCount() return #self.children end
function methods:SetText(t) self.words = t:ToString() end
function methods:GetText() local s = self.words; return { ToString = function() return s end } end
function methods:IsPressed() return self.down end
function methods:IsHovered() return self.over end
function methods:AddToViewport() self.inview = true end
function methods:IsInViewport() return self.inview end
function methods:GetActiveWidgetIndex() return 0 end
function methods:IsA() return false end
function methods:GetScrollOffset() return 0 end
W.__index = function(t, k)
  if methods[k] then return methods[k] end
  if type(k) == "string" and k:match("^[SG]et%u") or k == "Create" or k == "IsGamePaused" then return function() end end
  if type(k) ~= "string" then return nil end
  local v = k == "Size" and t.kind ~= "Slot" and 10 or widget(k)
  rawset(t, k, v); return v
end
-- numbers read from the game's styles are only passed on
-- a window's root canvas hangs in the window
W.__newindex = function(t, k, v) if k == "RootWidget" then v.parent = t.window end rawset(t, k, v) end
W.__add = function() return 0 end; W.__sub = W.__add; W.__mul = W.__add; W.__div = W.__add; W.__unm = W.__add

-- Modules around the menu: fields given here are real, any other is a function that does nothing.
local calls = {}
local function stub(name, fields)
  package.loaded[name] = setmetatable(fields, { __index = function(_, k) return function(...) calls[name .. "." .. tostring(k)] = { ... } end end })
  return package.loaded[name]
end
local logged = {}
local real_print = print
function print(s, ...) if tostring(s):find("^%[VotVMP%]") then logged[#logged + 1] = s else real_print(s, ...) end end

local now, map, viewport = 0, "menu", widget("screen")
FName = function(s) return s end
FText = function(s) assert(type(s) == "string", "a text has to be a string, not " .. type(s)); return { ToString = function() return s end } end
local layout = widget("layout")
layout.GetViewportSize = function() return { X = 1920, Y = 1080 } end; layout.GetViewportScale = function() return 1 end
layout.GetMousePositionOnViewport = function() return { X = 5, Y = 5 } end
StaticFindObject = function(p) return p:find("WidgetLayoutLibrary") and layout or p end
StaticConstructObject = function(class) return widget(class) end
local native = widget("native")
local function new_column() local c = widget("column"); adopt(c, native.button_start); adopt(c, native.button_Resume) end
FindFirstOf = function() return native end
local lib = widget("lib"); lib.Create = function() local w = widget("window"); w.WidgetTree = widget("tree"); w.WidgetTree.window = w; return w end

local values = { name = "Tester", port = "7777", max_players = "8", skin = "", voice_mode = "open", voice_own = "off", voice_clean = "on", voice_boost = "100",
  voice_volume = "100", voice_sensitivity = "5", voice_key = "86", voice_mic = "", voice_speakers = "" }
stub("config", { get = function(k) return values[k] or "" end, num = function(k) return tonumber(values[k]) or 0 end, set = function(k, v) values[k] = tostring(v) end })
stub("game", { tables = { menu_map = "menu", menu_widget_class = "x" }, controller = function() return widget("pc") end, widget_lib = function() return lib end,
  gameplay_statics = function() return widget("gs") end, map_name = function() return map end, local_player = function() return map ~= "none" and widget("me") or nil end })
local S = stub("session", { mode = false, joined = false, player_count = function() return 1 end, player_names = function() return { "Tester" } end, max_players = 8,
  players = { [0] = { name = "Tester" }, [1] = { name = "Friend" } }, my_id = 0, server = "host", host = function() calls.host = true; return true end, leave_saving = function(_, done) calls.leave = true; done() end,
  voice = { apply = function() end, volume = function() return 100 end, set_volume = function(n, v) calls.volume = { n, v } end },
  skins = { missing = function() return { { name = "fox" } }, 1000 end, busy = function() return false end, download = function() calls.download = true end, stop = function() end,
    changed = function() calls.changed = true end, reveal = function() end, tick = function() end }, world = { fetch = function(address, port) calls.fetch = { address, port } end } })
local list = { { name = "Home", address = "192.168.1.5", port = 7777 }, { name = "Other", address = "10.0.0.2", port = 7001 } }
local servers = assert(loadfile(arg[1] .. "/src/lua/VotVMP/Scripts/servers.lua"))()
servers.load = function() end; servers.save = function() end; servers.list = list
package.loaded.servers = servers
package.loaded.dev = { opts = {} }
VotVMPNet_TimeMs = function() return now end
local may_show = false
stub("skins", { sections = function() return { { title = "Foxes", skins = { { name = "fox", title = "Fox" } } } } end, bundled = function() return { { name = "a", title = "A" } } end,
  is_bundled = function(n) return n == "a" end, may_show = function() return may_show end, agree = function() may_show = true end, title = function(n) return n end, picture = function() end })
stub("preview", { SIZE = 256, pose_name = function() return "Standing" end, show = function() return widget("target") end })
stub("thirdperson", { on = false, settings = { { key = "side", title = "Side" } }, says = function() return "Left" end })
VotVMPVoice_Set = function() end; VotVMPVoice_List = function() return "id1\tHeadset\n" end; VotVMPVoice_State = function() return false, -60, -40, 0, true, true, "", "" end
VotVMPInput_Any = function() return 0 end; VotVMPInput_Name = function() return "V" end; VotVMPInput_RightMouse = function() return false end
local M = require("menu")

local function errors() local l = {}; for _, s in ipairs(logged) do if s:find("error in") then l[#l + 1] = s end end return l end
local function frames(n) for _ = 1, n do now = now + 16; M.update() end end
-- every button on show, by its label; the game's own column included
local built, boxes = {}, {}
local construct = StaticConstructObject
StaticConstructObject = function(class) local w = construct(class); if class:find("%.Button$") then built[#built + 1] = w elseif class:find("EditableTextBox") then boxes[#boxes + 1] = w end return w end
local function on_show(w) local top; while w do if w.dead or not w:IsVisible() then return false end top, w = w, w.parent end return top.inview or top.kind == "column" end
local function label(b) local t = b.children[1]; return t and t.words or "" end
local function find(text) for i = #built, 1, -1 do local b = built[i]; if label(b) == text and b.parent and on_show(b) then return b end end end
local function click(b) b.over, b.down = true, true; frames(1); b.down = false; frames(1); b.over = false; frames(2) end
local function press(text) click(assert(find(text), "no button '" .. text .. "' on the page '" .. tostring(M.view) .. "'" .. table.concat(logged))) end
local function open(where) map = "none"; frames(1); new_column(); map = where; logged = {}; calls = {}; S.mode = false; S.joined = false; built, boxes = {}, {}; frames(40); if not M.open then press("Multiplayer") end; assert(M.open, "the window did not open") end
local function clean() local e = errors(); assert(#e == 0, table.concat(e)) end

test("Join asks the chosen server", function()
  open("menu"); clean(); assert(M.view == "list")
  press("Join"); assert(M.status_text == "Select a server first.", M.status_text); assert(not calls.fetch)
  press("Other    10.0.0.2:7001"); press("Join"); clean()
  assert(calls.fetch, "nothing was asked"); assert(calls.fetch[1] == "10.0.0.2" and calls.fetch[2] == 7001)
  M.busy = false; M.close()
end)
test("a server typed in can be joined at once", function()
  open("menu"); press("Add server"); assert(M.view == "add")
  for _, b in ipairs(boxes) do if b.hint == "203.0.113.5" then b.words = "10.1.2.3" end end
  press("Add"); assert(M.view == "list", M.status_text); press("Join"); clean()
  assert(calls.fetch and calls.fetch[1] == "10.1.2.3" and calls.fetch[2] == 7777); M.busy = false; M.close()
end)
test("OK on a message", function() open("menu"); local done; M.notice("Connection to the host lost.", function() done = true end); frames(2); press("OK"); clean(); assert(done) end)
test("the question before joining", function()
  for _, l in ipairs({ "Download", "Skip" }) do
    local got; S.skins.asking = { wanted = { { name = "fox" } }, bytes = 10, yes = function() got = "Download" end, no = function() got = "Skip" end }
    open("menu"); assert(M.view == "ask"); press(l); clean(); S.skins.asking = nil; assert(got == l)
  end
end)
test("Host game in the pause menu", function() open("world"); M.close(); press("Host game"); clean(); assert(calls.host) end)

-- From page to page: every button that is on show anywhere is pressed once, from a fresh window
local function walk(where, mode)
  local todo, done, pressed, count = { {} }, {}, {}, 0
  while #todo > 0 do
    local path = table.remove(todo, 1)
    local function go()
      M.close(); M.want_view = nil; M.busy = false; M.selected = nil
      servers.list = { { name = "Home", address = "192.168.1.5", port = 7777 } }
      S.mode = mode; S.joined = mode ~= false
      frames(31); if not M.open then M.show() end; frames(2)
      for _, l in ipairs(path) do local b = find(l); if not b then return false end click(b) end
      return true
    end
    if go() and M.open then
      local labels = {}
      for _, b in ipairs(built) do local l = label(b); if b.parent and on_show(b) and l ~= "Multiplayer" then labels[#labels + 1] = l end end
      for _, l in ipairs(labels) do
        local key = tostring(M.view) .. "/" .. l
        if not done[key] then
          done[key] = true
          local b = go() and find(l)          -- some labels change once they were pressed: those are looked at again under the new one
          if b then
            logged = {}; click(b); count = count + 1; pressed[key] = true
            local e = errors(); assert(#e == 0, key .. ": " .. table.concat(e))
            local p = { table.unpack(path) }; p[#p + 1] = l
            if #p < 5 then todo[#todo + 1] = p end
          end
        end
      end
    end
  end
  return count, pressed
end
for _, c in ipairs({ { "menu", false, 12 }, { "world", false, 12 }, { "world", "host", 12 }, { "world", "client", 12 } }) do
  test(string.format("every button works: %s, %s", c[1], c[2] or "alone"), function()
    open(c[1]); local n, done = walk(c[1], c[2]); real_print("      " .. n .. " buttons pressed")
    if os.getenv("LIST") then local l = {}; for k in pairs(done) do l[#l + 1] = k end table.sort(l); real_print("      " .. table.concat(l, " | ")) end
    assert(n >= c[3], "only " .. n .. " buttons were found")
  end)
end
real_print(string.format("\n%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
