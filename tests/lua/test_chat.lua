-- The chat line must never take the keys from the game when nobody can use it.
package.path = "src/lua/VotVMP/Scripts/?.lua;tests/lua/?.lua;" .. package.path
local me, fields = {}, {}
function FindAllOf(c) return fields[c] end
local modes, pc, paused = {}, { bShowMouseCursor = false }, false
local function node() return setmetatable({ focus = true, vis = nil }, { __index = {
  IsInViewport = function() return true end, SetVisibility = function(s, v) s.vis = v end,
  SetText = function(s, t) s.text = t end, GetText = function(s) return { ToString = function() return s.text or "" end } end, SetKeyboardFocus = function(s) s.focus = true end,
  HasKeyboardFocus = function(s) return s.focus end, HasFocusedDescendants = function() return false end,
  AddChildToCanvas = function() return setmetatable({}, { __index = function() return function() end end }) end } , }) end
local boxes = {}
local clock = 0
package.loaded.util = { now_ms = function() return clock end, valid = function(x) return x ~= nil and x ~= false end, log = function() end,
  try = function(_, f, ...) local ok, r = pcall(f, ...); return ok and r end }
local w
package.loaded.game = { tables = { typed_on = { passwordLock_C = true } }, controller = function() return pc end, local_player = function() return me end,
  gameplay_statics = function() return { IsGamePaused = function() return paused end } end,
  widget_lib = function() return { Create = function() w = node(); w.WidgetTree = {}; w.AddToViewport = function() end; return w end,
    SetInputMode_GameAndUIEx = function() modes[#modes + 1] = "typing" end, SetInputMode_GameOnly = function() modes[#modes + 1] = "game" end } end }
function StaticFindObject(p) return p end
function FName(n) return n end
function FText(t) return t end
function StaticConstructObject(class, _, name)
  local n = node(); n.Font = {}; boxes[name] = n
  for _, k in ipairs({ "SetFont", "SetShadowOffset", "SetShadowColorAndOpacity", "SetAutoWrapText", "AddChildToVerticalBox", "SetColorAndOpacity" }) do n[k] = function() end end
  return n
end
local Chat = require("chat")
local said; Chat.on_submit = function(t) said = t end
local function is(what, got, want) assert(got == want, what .. ": " .. tostring(got) .. " instead of " .. tostring(want)) end

Chat.on_open(false); is("alone, T opens nothing", Chat.open, false); is("alone, input mode untouched", #modes, 0)
Chat.on_open(true); is("with others it opens", Chat.open, true); is("typing", modes[#modes], "typing")
Chat.watch(true); is("stays open", Chat.open, true)
local line = boxes.votvmp_chat_input
line.text = "t"; Chat.watch(true); is("the T itself is dropped", line.text, ""); line.text = "hi"; Chat.watch(true)
Chat.on_open(true); is("T while typing changes nothing", line.text, "hi")
Chat.on_enter(); is("Enter sends", said, "hi"); is("closed", Chat.open, false); is("keys back", modes[#modes], "game")
pc.bShowMouseCursor = true; local n = #modes
Chat.on_open(true); is("a screen of the game is up", Chat.open, false); is("its input mode is left alone", #modes, n)
pc.bShowMouseCursor, paused = false, true
Chat.on_open(true); is("the game is paused", Chat.open, false); is("mode left alone", #modes, n); paused = false
Chat.on_open(true); n = #modes; pc.bShowMouseCursor = true; Chat.watch(true)
is("a screen comes up over the line", Chat.open, false); is("mode left to the screen", #modes, n); pc.bShowMouseCursor = false
Chat.on_open(true); Chat.watch(false); is("the session ended", Chat.open, false); is("keys back", modes[#modes], "game")
Chat.on_open(true); boxes.votvmp_chat_input.focus = false
for _ = 1, 60 do Chat.watch(true) end; is("a short loss is fine", Chat.open, true)
Chat.watch(true); is("lost for good", Chat.open, false); is("keys back", modes[#modes], "game")
n = #modes; Chat.on_enter(); is("Enter never opens it", Chat.open, false); is("Enter leaves the mode alone", #modes, n)
local function thing(name) return { GetClass = function() return { GetFName = function() return { ToString = function() return name end } end } end } end
me.lookAtActor = thing("passwordLock_C"); Chat.on_open(true); is("typing on a keypad", Chat.open, false)
me.lookAtActor = thing("prop_C"); fields.EditableText = { { HasKeyboardFocus = function() return true end } }
Chat.on_open(true); is("typing in a text field of the game", Chat.open, false); is("mode left alone", #modes, n)
fields = {}; Chat.on_open(true); is("free again", Chat.open, true)
-- Lines leave the screen by themselves and come back while the input line is open.
pc.bShowMouseCursor, paused = false, false
if Chat.open then Chat.on_escape() end
local log = boxes.votvmp_chat_log
Chat.lines = {}; clock = 100000; Chat.add("old"); clock = 108000; Chat.add("new"); is("both seen", log.text, "old\nnew")
clock = 113000; Chat.watch(true); is("the old one has gone", log.text, "new")
clock = 121000; Chat.watch(true); is("nothing stays on the screen", log.text, "")
Chat.on_open(true); Chat.watch(true); is("all back while typing", log.text, "old\nnew")
Chat.on_escape(); Chat.watch(true); is("and gone again", log.text, "")
for i = 1, 12 do Chat.add("l" .. i) end; is("no more than eight", select(2, log.text:gsub("\n", "")), 7)

-- The push-to-talk key belongs to whoever types; keys that type nothing never do.
local B, F5, MOUSE4 = 0x42, 0x74, 0x05
if Chat.open then Chat.on_escape() end
me.lookAtActor, fields = nil, {}
is("free to talk", Chat.typing(B), false)
Chat.on_open(true); is("the chat line is open", Chat.typing(B), true); is("then no key talks", Chat.typing(F5), true); Chat.on_escape()
me.lookAtActor = thing("passwordLock_C"); is("a keypad takes letters", Chat.typing(B), true); is("not a mouse button", Chat.typing(MOUSE4), false); is("nor F5", Chat.typing(F5), false)
me.lookAtActor = nil; pc.bShowMouseCursor = true; is("a pointer alone types nothing", Chat.typing(B), false)
fields.EditableText = { { HasKeyboardFocus = function() return true end } }; is("a text field in use", Chat.typing(B), true); is("F5 there", Chat.typing(F5), false)
pc.bShowMouseCursor = false; fields = {}
-- The sign under the chat: shown at once, and still there after the widgets are built again.
Chat.sign("Speaking"); is("sign", boxes.votvmp_sign.text, "Speaking"); local before = boxes.votvmp_sign
w.IsInViewport = function() return false end; Chat.ensure(); assert(boxes.votvmp_sign ~= before, "not built again"); is("sign after a rebuild", boxes.votvmp_sign.text, "Speaking")
is("the lines are back too", boxes.votvmp_chat_log.text, log.text)
Chat.sign(""); is("sign gone", boxes.votvmp_sign.text, "")

print("chat: ok")
