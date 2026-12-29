-- Text chat: a small on-screen log plus an input line (T to open, Enter to send, Escape to cancel).
-- The widgets are built at runtime from stock UMG classes, so no extra content pak is needed.
local U = require("util")
local G = require("game")
local M = { lines = {}, open = false, on_submit = nil }

local MAX_LINES, SHOWN_MS = 8, 12000         -- a line leaves the screen after a while; the open input line brings them all back
local times, on_screen = {}, nil             -- when each line came; what the screen shows now
local VISIBLE, COLLAPSED, HIT_INVISIBLE = 0, 1, 3
local widget, log_text, input_box, sign
local sign_text = ""

local function new_widget(tree, class_name, name)
  return StaticConstructObject(StaticFindObject("/Script/UMG." .. class_name), tree, FName(name))
end

local function build()
  local pc = G.controller(); if not pc then return false end
  local w = G.widget_lib():Create(pc, StaticFindObject("/Script/UMG.UserWidget"), pc)
  if not U.valid(w) or not U.valid(w.WidgetTree) then return false end
  local tree = w.WidgetTree
  local canvas = new_widget(tree, "CanvasPanel", "votvmp_canvas")
  tree.RootWidget = canvas
  local box = new_widget(tree, "VerticalBox", "votvmp_chat_box")
  local slot = canvas:AddChildToCanvas(box)
  slot:SetAnchors({ Minimum = { X = 0, Y = 1 }, Maximum = { X = 0, Y = 1 } })
  slot:SetAlignment({ X = 0, Y = 1 })
  slot:SetPosition({ X = 24, Y = -220 })
  slot:SetSize({ X = 560, Y = 260 })
  log_text = new_widget(tree, "TextBlock", "votvmp_chat_log")
  U.try("chat font", function()
    local f = log_text.Font; f.Size = 13; log_text:SetFont(f)
    log_text:SetShadowOffset({ X = 1, Y = 1 })
    log_text:SetShadowColorAndOpacity({ R = 0, G = 0, B = 0, A = 0.9 })
    log_text:SetAutoWrapText(true)
  end)
  box:AddChildToVerticalBox(log_text)
  input_box = new_widget(tree, "EditableTextBox", "votvmp_chat_input")
  box:AddChildToVerticalBox(input_box)
  input_box:SetVisibility(COLLAPSED)
  sign = new_widget(tree, "TextBlock", "votvmp_sign")
  U.try("sign", function()
    local f = sign.Font; f.Size = 13; sign:SetFont(f)
    sign:SetShadowOffset({ X = 1, Y = 1 }); sign:SetShadowColorAndOpacity({ R = 0, G = 0, B = 0, A = 0.9 })
    sign:SetColorAndOpacity({ SpecifiedColor = { R = 0.2, G = 1, B = 0.2, A = 1 }, ColorUseRule = 0 })
  end)
  local below = canvas:AddChildToCanvas(sign)
  below:SetAnchors({ Minimum = { X = 0, Y = 1 }, Maximum = { X = 0, Y = 1 } })
  below:SetPosition({ X = 24, Y = -214 }); below:SetSize({ X = 400, Y = 120 })
  sign:SetText(FText(sign_text))
  canvas:SetVisibility(HIT_INVISIBLE)
  w:AddToViewport(900)
  widget = w
  M.open = false
  return true
end

-- What is to be seen of the lines just now.
function M.visible(now)
  local first = 1
  if not M.open then while first <= #M.lines and now - times[first] > SHOWN_MS do first = first + 1 end end
  return table.concat(M.lines, "\n", first)
end
local function refresh()
  local text = M.visible(U.now_ms())
  if text ~= on_screen and U.valid(log_text) then on_screen = text; log_text:SetText(FText(text)) end
end

-- Keeps the chat widget alive across level changes. Called every frame.
function M.ensure()
  if U.valid(widget) and U.valid(log_text) and widget:IsInViewport() then return true end
  widget, log_text, input_box, sign, on_screen = nil, nil, nil, nil, nil
  if U.try("chat build", build) then refresh(); return true end
  return false
end

function M.add(line)
  U.log("chat: %s", line)
  M.lines[#M.lines + 1], times[#M.lines + 1] = line, U.now_ms()
  while #M.lines > MAX_LINES do table.remove(M.lines, 1); table.remove(times, 1) end
  U.try("chat refresh", refresh)
end

-- The game has a screen of its own up (pause menu, computer, ...). Keys belong to that then, and so does the input mode:
-- setting it from here would leave that screen open and deaf, with nothing left that closes it.
local function game_screen()
  local pc = G.controller()
  return pc and (pc.bShowMouseCursor or G.gameplay_statics():IsGamePaused(pc)) and true or false
end

-- The keys are going into something of the game: a keypad that is looked at, or a text field.
local function game_typing()
  local p = G.local_player()
  local a = p and p.lookAtActor
  if a and U.valid(a) and G.tables.typed_on[a:GetClass():GetFName():ToString()] then return true end
  for _, class in ipairs({ "EditableText", "EditableTextBox", "MultiLineEditableText", "MultiLineEditableTextBox" }) do
    for _, w in ipairs(FindAllOf(class) or {}) do
      if U.valid(w) and (w:HasKeyboardFocus() or w:HasFocusedDescendants()) then return true end
    end
  end
  return false
end

-- For the push-to-talk key: does it belong to somebody typing? Looking through all text fields takes a moment; without a
-- mouse pointer on screen there is none in use. Keys that type nothing are never in the way.
function M.typing(code)
  if M.open then return true end
  if code < 0x20 or code > 0x5A and code < 0x60 or code > 0x6F and code < 0xBA then return false end
  local pc, p = G.controller(), G.local_player()
  local a = p and p.lookAtActor
  if a and U.valid(a) and G.tables.typed_on[a:GetClass():GetFName():ToString()] then return true end
  return pc and pc.bShowMouseCursor and game_typing() or false
end

-- A few words under the chat, for as long as they are true (who talks).
function M.sign(text)
  sign_text = text
  if U.valid(sign) then sign:SetText(FText(text)) end
end

local function set_typing(on)
  if not U.valid(input_box) then return end
  local pc = G.controller()
  M.open, M.unfocused = on, 0
  U.log("chat line %s", on and "opened" or "closed")
  if on then
    input_box:SetText(FText(""))
    input_box:SetVisibility(VISIBLE)
    if pc and G.local_player() then G.widget_lib():SetInputMode_GameAndUIEx(pc, input_box, 0, false) end
    input_box:SetKeyboardFocus()
  else
    input_box:SetVisibility(COLLAPSED)
    if pc and G.local_player() then G.widget_lib():SetInputMode_GameOnly(pc) end
  end
end

function M.submit(text)
  text = (text or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if text ~= "" and M.on_submit then M.on_submit(text) end
end

-- Every frame: old lines go, and an open input line must never keep the keys when nobody can type in it.
function M.watch(may_talk)
  refresh()
  if not M.open then return end
  if not U.valid(input_box) then M.open = false; return end
  if game_screen() then                                -- a screen of the game came up over it: only hide the line
    M.open = false; input_box:SetVisibility(COLLAPSED); U.log("chat line closed: the game has a screen open"); return
  end
  if M.fresh and M.fresh > 0 then                      -- the T that opened the line is not part of what is said
    M.fresh = M.fresh - 1
    if input_box:GetText():ToString():lower() == "t" then input_box:SetText(FText("")); M.fresh = 0 end
  end
  local focused = input_box:HasKeyboardFocus() or input_box:HasFocusedDescendants()
  M.unfocused = focused and 0 or M.unfocused + 1
  if not may_talk or M.unfocused > 60 then set_typing(false) end
end

-- T: open the input line. Alone there is nobody to talk to.
function M.on_open(may_talk)
  if M.open or not may_talk or not M.ensure() or game_screen() or game_typing() then return end
  set_typing(true); M.fresh = 10
end

-- Enter: send what was typed. It never opens the line: the game uses Enter itself, on keypads for one.
function M.on_enter()
  if not M.open or not M.ensure() then return end
  local text = input_box:GetText():ToString()
  set_typing(false)
  M.submit(text)
end

function M.on_escape()
  if M.open then set_typing(false) end
end

return M
