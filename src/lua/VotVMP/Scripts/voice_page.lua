-- The "Voice chat" pages of the multiplayer window (menu.lua): the settings with a microphone test, the list to choose a device
-- from, and the volume of each player.
local U = require("util")
local C = require("config")
local S = require("session")
local M = {}

local ORANGE, WHITE = { R = 1.0, G = 0.25, B = 0.0, A = 1.0 }, { R = 1.0, G = 1.0, B = 1.0, A = 1.0 }
local CHOSEN = { R = 1.0, G = 0.55, B = 0.25, A = 1.0 }
local TALKS, LISTENS = { R = 0.1, G = 0.8, B = 0.1, A = 1 }, { R = 0.5, G = 0.5, B = 0.5, A = 1 }
local MODES = { { "open", "Voice activation" }, { "push", "Push to talk" }, { "off", "Off" } }
local CLEAN = { { "on", "Noise suppression: On" }, { "off", "Noise suppression: Off" } }
local OWN = { { "off", "Own voice echo: Off" }, { "soft", "Own voice echo: Low" }, { "normal", "Own voice echo: Medium" }, { "strong", "Own voice echo: High" } }
local TITLES = { voice = "Voice chat", voice_players = "Player volume", voice_devices = true }
local LEFT, RIGHT, ENTER, ESCAPE = 0x01, 0x02, 0x0D, 0x1B
local TAKEN = { [0x54] = true, [0x76] = true, [0x77] = true }          -- T, F7 and F8 are the mod's own

local kit, ui                             -- the window's building tools; the parts of this page
local buttons, rows = {}, {}              -- clickable: the page's own, those of the player list
local devices = { [true] = {}, [false] = {} }      -- [microphone?] = { { id, name }, ... }
local picking, device_rows = true, {}                 -- the device list on show: of microphones? its buttons
local choosing, testing, note = nil, false, ""
local rows_for

local function apply() if S.voice.apply then S.voice.apply() end end
local function short(t, n) return #t > n and t:sub(1, (utf8.offset(t, 0, n - 2) or n - 2) - 1) .. "..." or t end
local function set(w, text) if w.shown ~= text then w.shown = text; w.text:SetText(FText(text)) end end

---------------------------------------------------------------------------------------------------------------
-- What the settings say, and changing them

local function name_of(list, key) for _, m in ipairs(list) do if m[1] == C.get(key) then return m[2] end end return list[1][2] end
local function next_of(list, key)
  local at = 1
  for i, m in ipairs(list) do if m[1] == C.get(key) then at = i end end
  C.set(key, list[at % #list + 1][1]); note = ""; apply()
end
local function next_own()
  next_of(OWN, "voice_own")
  if C.get("voice_own") ~= "off" then note = "Plays the room's echo of your voice while you speak. Headphones recommended." end
end

-- What the PC reports ("id<TAB>name" lines) as a list to choose from. Two devices of one name get numbers.
function M.named(text)
  local list, times, nth = { { "", "System default" } }, {}, {}
  for id, name in text:gmatch("([^\t\n]*)\t([^\n]*)\n") do list[#list + 1] = { id, name }; times[name] = (times[name] or 0) + 1 end
  for _, d in ipairs(list) do
    local n = d[2]
    if (times[n] or 0) > 1 then nth[n] = (nth[n] or 0) + 1; d[2] = n .. " (" .. nth[n] .. ")" end
  end
  return list
end
local function look_for_devices()
  for _, mic in ipairs({ true, false }) do
    devices[mic] = M.named(VotVMPVoice_List(mic))
  end
end
local function device_key(mic) return mic and "voice_mic" or "voice_speakers" end
local function device_name(mic)
  local id = C.get(device_key(mic))
  for _, d in ipairs(devices[mic]) do if d[1] == id then return d[2] end end
  return "Disconnected (using system default)"
end
local function pick_device(mic) return function() picking = mic; kit.go("voice_devices") end end
local function refresh_devices()
  look_for_devices()
  ui.device_list:ClearChildren(); device_rows = {}
  for _, d in ipairs(devices[picking]) do
    local b, t = kit.button(d[2], function() C.set(device_key(picking), d[1]); apply(); kit.go("voice") end, device_rows)
    t:SetAutoWrapText(true); t.Slot:SetHorizontalAlignment(0)
    if d[1] == C.get(device_key(picking)) then b:SetBackgroundColor(CHOSEN) end
    ui.device_list:AddChild(b)
  end
end
-- A long name gets smaller letters and a second line instead of an end cut off.
local function set_name(w, text)
  if w.shown == text then return end
  local n = utf8.len(text) or #text
  local f = w.text.Font; f.Size = n <= 34 and 15 or n <= 42 and 12 or 10; w.text:SetFont(f)
  set(w, short(text, 104))
end

-- One step of a number, kept between its ends
function M.step(value, by, least, most) return math.max(least, math.min(most, value + by)) end
local function change(key, by, least, most) C.set(key, M.step(C.num(key), by, least, most)); apply() end

---------------------------------------------------------------------------------------------------------------
-- Choosing a key: the first one that goes down after everything was let go

local function choose_key() choosing = { ready = false }; note = "" end
local function stop_choosing() choosing = nil; S.voice.choosing_key = nil end
local function watch_keys()
  S.voice.choosing_key = true
  local code = VotVMPInput_Any()
  if code == 0 then choosing.ready = true; return end
  if not choosing.ready or code == LEFT or code == RIGHT or code == ENTER or code == ESCAPE then return end
  if TAKEN[code] then note = VotVMPInput_Name(code) .. " is already in use. Press another key."; return end
  C.set("voice_key", code); note = ""; stop_choosing(); apply()
end

---------------------------------------------------------------------------------------------------------------
-- The page

function M.test(on)
  if testing == on then return end
  testing = on
  if on then apply() end
  VotVMPVoice_Set("myself", on and 1 or 0)
end

local function trouble()
  local talking, _, _, _, mic, speakers, mic_problem, speaker_problem = VotVMPVoice_State()
  if mic_problem ~= "" then return mic_problem end
  if speaker_problem ~= "" then return speaker_problem end
  return nil, talking, mic, speakers
end

local function refresh()
  set(ui.mode, name_of(MODES, "voice_mode")); set(ui.clean, name_of(CLEAN, "voice_clean")); set(ui.own, name_of(OWN, "voice_own"))
  set(ui.key, choosing and "Press a key..." or VotVMPInput_Name(math.floor(C.num("voice_key"))))
  set_name(ui.mic, device_name(true)); set_name(ui.speakers, device_name(false))
  set(ui.sensitivity, string.format("%d/10", C.num("voice_sensitivity")))
  set(ui.boost, C.get("voice_boost") .. "%"); set(ui.volume, C.get("voice_volume") .. "%")
  set(ui.test, testing and "Stop test" or "Test microphone")
  kit.show(ui.sensitivity_row, C.get("voice_mode") == "open")
  kit.show(ui.key_row, C.get("voice_mode") == "push")
end

local function hint(problem, mic)
  if note ~= "" then return note end
  if problem then return problem end
  if testing then return "Speak to hear your microphone with a short delay. Use headphones to avoid feedback." end
  if C.get("voice_mode") == "off" then return "Microphone off. You can still hear other players." end
  if not S.joined then return "Voice chat is active in multiplayer only." end
  if not mic then return "Opening microphone..." end
  return C.get("voice_mode") == "push" and "Hold the key to speak. Nearby players can hear you." or "Nearby players can hear you. The marker shows the activation level."
end

local function meter()
  local problem, talking, mic = trouble()
  local _, level, need = VotVMPVoice_State()
  local share = function(db) return math.max(0, math.min(1, (db + 70) / 70)) end
  local on = mic and (testing or S.joined)
  ui.bar:SetPercent(on and share(level) or 0)
  local loud = talking or testing and level >= need
  if loud ~= ui.bar_loud then ui.bar_loud = loud; ui.bar:SetFillColorAndOpacity(loud and TALKS or LISTENS) end
  kit.show(ui.mark, on and C.get("voice_mode") == "open" or false)
  ui.mark_slot:SetPosition({ X = ui.bar_x + share(need) * ui.bar_w - 1, Y = ui.bar_y - 3 })
  set(ui.hint, hint(problem, mic))
end

-- The others, each with a volume of their own
local function refresh_players()
  local names = {}
  for id, p in pairs(S.players) do if id ~= S.my_id then names[#names + 1] = p.name end end
  table.sort(names)
  local say = {}
  for i, n in ipairs(names) do say[i] = n .. ":" .. S.voice.volume(n) end
  local all = table.concat(say, "\n")
  if all == rows_for then return end
  rows_for, rows = all, {}
  ui.list:ClearChildren()
  kit.show(ui.nobody, #names == 0)
  if #names == 0 then return end
  local size, c = kit.new("SizeBox", "voice_size"), kit.new("CanvasPanel", "voice_rows")
  size:SetHeightOverride(#names * 46); size:SetContent(c); ui.list:AddChild(size)
  for i, name in ipairs(names) do
    local y, v = (i - 1) * 46, S.voice.volume(name)
    local function to(value) return function() S.voice.set_volume(name, value) end end
    kit.place(c, kit.text(short(name, 24), 15, WHITE), 6, y + 9, 230, 28)
    kit.place(c, kit.button("-", to(M.step(v, -25, 0, 200)), rows), 250, y, 44, 38)
    local t = kit.text(v == 0 and "Muted" or v .. "%", 15, WHITE); t:SetJustification(1); kit.place(c, t, 298, y + 9, 90, 28)
    kit.place(c, kit.button("+", to(M.step(v, 25, 0, 200)), rows), 392, y, 44, 38)
    kit.place(c, kit.button(v == 0 and "Unmute" or "Mute", to(v == 0 and 100 or 0), rows), 446, y, 124, 38)
  end
end

-- k: { new(class, name), text(text, size, color), button(label, click, list) -> button, text, place, fill, show, window, width, bottom, back }
function M.build(k)
  kit, ui, buttons, rows, rows_for = k, {}, {}, {}, nil
  local W = kit.width
  local page = kit.new("CanvasPanel", "voice_view"); kit.fill(kit.window, page); ui.page = page
  local y, STEP = 54, 39
  local function row(title, make)
    local holder = kit.new("CanvasPanel", "voice_row"); kit.place(page, holder, 0, y, W, 48)
    kit.place(holder, kit.text(title, 15, WHITE), 24, 8, 190, 28)
    make(holder); y = y + STEP
    return holder
  end
  local function chooser(title, name, click, more)                -- more: how much higher than usual
    local holder = row(title, function(h) local b, t = kit.button("", function() click(); refresh() end, buttons); ui[name] = { text = t }; kit.place(h, b, 210, 0, W - 234, 36 + (more or 0)) end)
    y = y + (more or 0)
    return holder
  end
  local function number(title, name, key, by, least, most)
    return row(title, function(h)
      kit.place(h, kit.button("-", function() change(key, -by, least, most); refresh() end, buttons), 210, 0, 44, 36)
      local t = kit.text("", 15, ORANGE); t:SetJustification(1); ui[name] = { text = t }; kit.place(h, t, 258, 9, 110, 28)
      kit.place(h, kit.button("+", function() change(key, by, least, most); refresh() end, buttons), 372, 0, 44, 36)
    end)
  end
  chooser("Input mode", "mode", function() next_of(MODES, "voice_mode") end)
  -- the key and the sensitivity share a place: only one of them ever matters
  ui.key_row = chooser("Push to talk key", "key", choose_key); y = y - STEP
  ui.sensitivity_row = number("Sensitivity", "sensitivity", "voice_sensitivity", 1, 0, 10)
  chooser("Input device", "mic", pick_device(true), 6)
  chooser("Output device", "speakers", pick_device(false), 6)
  for _, w in ipairs({ ui.mic, ui.speakers }) do w.text:SetAutoWrapText(true); w.text:SetJustification(1); w.text.Slot:SetHorizontalAlignment(0) end
  number("Input volume", "boost", "voice_boost", 25, 25, 400)
  number("Output volume", "volume", "voice_volume", 10, 0, 200)
  for i, one in ipairs({ { "clean", function() next_of(CLEAN, "voice_clean") end }, { "own", next_own } }) do
    local b, t = kit.button("", function() one[2](); refresh() end, buttons); ui[one[1]] = { text = t }
    local half = (W - 48 - 10) / 2; kit.place(page, b, 24 + (i - 1) * (half + 10), y, half, 36)
  end
  y = y + STEP
  ui.bar_x, ui.bar_y, ui.bar_w = 210, y + 10, W - 234
  local b, t = kit.button("", function() M.test(not testing); refresh() end, buttons); ui.test = { text = t }; kit.place(page, b, 24, y, 178, 36)
  ui.bar = kit.new("ProgressBar", "voice_bar"); kit.place(page, ui.bar, ui.bar_x, ui.bar_y, ui.bar_w, 18)
  ui.bar:SetFillColorAndOpacity(LISTENS)
  U.try("voice bar", function() local c = ui.bar.WidgetStyle.BackgroundImage.TintColor.SpecifiedColor; c.R, c.G, c.B, c.A = 0.02, 0.02, 0.02, 1 end)
  ui.mark = kit.new("Image", "voice_mark"); ui.mark_slot = kit.place(page, ui.mark, ui.bar_x, ui.bar_y - 3, 3, 24)
  ui.mark:SetColorAndOpacity(ORANGE)
  local h = kit.text("", 14, WHITE); h:SetAutoWrapText(true); ui.hint = { text = h }; kit.place(page, h, 24, y + 44, W - 48, 60)
  kit.place(page, kit.button("Player volume", function() kit.go("voice_players") end, buttons), 24, kit.bottom, 250, 40)
  kit.place(page, kit.button("Back", function() kit.go(nil) end, buttons), W - 24 - 140, kit.bottom, 140, 40)

  local others = kit.new("CanvasPanel", "voice_others"); kit.fill(kit.window, others); ui.others = others
  ui.list = kit.new("ScrollBox", "voice_list"); kit.place(others, ui.list, 24, 64, W - 48, 360)
  ui.nobody = kit.text("No other players connected.", 15, WHITE); ui.nobody:SetAutoWrapText(true)
  kit.place(others, ui.nobody, 36, 74, W - 72, 80)
  kit.place(others, kit.button("Back", function() kit.go("voice") end, buttons), W - 24 - 140, kit.bottom, 140, 40)

  local pick = kit.new("CanvasPanel", "voice_pick"); kit.fill(kit.window, pick); ui.pick = pick
  ui.device_list = kit.new("ScrollBox", "voice_devices"); kit.place(pick, ui.device_list, 24, 64, W - 48, 360)
  kit.place(pick, kit.button("Back", function() kit.go("voice") end, buttons), W - 24 - 140, kit.bottom, 140, 40)
end

-- The window's title while the page of that name is up, nil when it is none of these pages.
function M.title(view) return view == "voice_devices" and (picking and "Input device" or "Output device") or TITLES[view] end

-- The window shows another page now: view is its name.
function M.shown(view)
  if not ui then return end
  kit.show(ui.page, view == "voice"); kit.show(ui.others, view == "voice_players"); kit.show(ui.pick, view == "voice_devices")
  stop_choosing(); note = ""
  if view ~= "voice" then M.test(false) end
  if view == "voice" then look_for_devices(); refresh(); meter() end
  if view == "voice_devices" then refresh_devices() end
  if view == "voice_players" then rows_for = nil; refresh_players() end
end

-- Every frame while one of the pages is up. -> the buttons to look at
function M.update(view, frame)
  if view == "voice" then
    if choosing then watch_keys(); refresh() end
    if frame % 2 == 0 then U.try("voice meter", meter) end
  elseif view == "voice_players" and frame % 10 == 0 then U.try("voice players", refresh_players) end
  return choosing and {} or buttons, view == "voice_players" and rows or view == "voice_devices" and device_rows or {}
end

-- true when Escape only ended the choosing of a key
function M.on_escape() if choosing then stop_choosing(); refresh(); return true end return false end

return M
