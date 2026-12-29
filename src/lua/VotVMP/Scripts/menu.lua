-- Main menu integration: a "Multiplayer" entry in the game's main menu that opens a saved-server list
-- (add a server by IP address, pick one, join). Every button, text box and window frame copies its style from the
-- game's own menu widgets at run time, so the screen looks native and follows the game's art if it changes.
local U = require("util")
local G = require("game")
local C = require("config")
local S = require("session")
local Servers = require("servers")
local Skins = require("skins")
local Preview = require("preview")
local View = require("thirdperson")
local VoicePage = VotVMPVoice_Set and require("voice_page")
local T = G.tables

local M = { open = false, selected = nil }

local VISIBLE, COLLAPSED, SELF_HIT_INVISIBLE = 0, 1, 4
local ORANGE = { R = 1.0, G = 0.25, B = 0.0, A = 1.0 }
local WHITE = { R = 1.0, G = 1.0, B = 1.0, A = 1.0 }
local SELECTED_TINT = { R = 1.0, G = 0.55, B = 0.25, A = 1.0 }
local TITLES = { camera = "Third person", skins = "Character", spoiler = "Character", ask = "Download characters", add = "Add server" }
local WIN_W, WIN_H = 640, 500
local HEADER_H = 44

local native            -- the game's main menu widget
local mp_button         -- our entry in its button column
local widget            -- our window (a UserWidget in the viewport)
local ui = {}           -- named parts of the window
local buttons = {}      -- clickable buttons: { w = UButton, click = fn, was = bool }
local skin_buttons = {} -- same, for the list of skins
local row_buttons = {}  -- same, for the server rows (rebuilt whenever the list changes)
local refresh_skins_soon = false     -- a click asks for the list to be rebuilt after the buttons were looked through
local serial = os.time() % 100000 * 1000   -- unique object names even after a script reload

---------------------------------------------------------------------------------------------------------------
-- Widget construction

local function new(tree, class_name, name)
  serial = serial + 1
  return StaticConstructObject(StaticFindObject("/Script/UMG." .. class_name), tree, FName(string.format("votvmp_%s_%d", name, serial)))
end

-- Styles are copied field by field. Handing a whole style struct to SetStyle/SetBrush crashes this UE4SS build.
local SIDES = { "Left", "Top", "Right", "Bottom" }
local function copy_margin(d, s) for _, k in ipairs(SIDES) do d[k] = s[k] end end
local function margin_table(s) return { Left = s.Left, Top = s.Top, Right = s.Right, Bottom = s.Bottom } end
local function copy_color(d, s) d.R = s.R; d.G = s.G; d.B = s.B; d.A = s.A end

local function copy_brush(d, s)
  if s.ResourceObject:IsValid() then d.ResourceObject = s.ResourceObject end
  d.ImageSize.X = s.ImageSize.X; d.ImageSize.Y = s.ImageSize.Y
  d.DrawAs = s.DrawAs; d.Tiling = s.Tiling; d.Mirroring = s.Mirroring; d.ImageType = s.ImageType
  copy_margin(d.Margin, s.Margin)
  copy_color(d.TintColor.SpecifiedColor, s.TintColor.SpecifiedColor)
  d.TintColor.ColorUseRule = s.TintColor.ColorUseRule
end

local function copy_button_style(b, from)
  local d, s = b.WidgetStyle, from.WidgetStyle
  for _, k in ipairs({ "Normal", "Hovered", "Pressed", "Disabled" }) do copy_brush(d[k], s[k]) end
  copy_margin(d.NormalPadding, s.NormalPadding); copy_margin(d.PressedPadding, s.PressedPadding)
  for _, k in ipairs({ "HoveredSlateSound", "PressedSlateSound" }) do
    if s[k].ResourceObject:IsValid() then d[k].ResourceObject = s[k].ResourceObject end
  end
end

local function slate_color(c) return { SpecifiedColor = c, ColorUseRule = 0 } end

local function make_text(tree, text, size, color)
  local t = new(tree, "TextBlock", "text")
  U.try("menu text font", function()
    t:SetFont(native.tex_btnStart.Font)
    local f = t.Font; f.Size = math.floor(size); t:SetFont(f)
  end)
  t:SetColorAndOpacity(slate_color(color or ORANGE))
  t:SetText(FText(text))
  return t
end

-- A button that copies the look and sounds of one of the game's own buttons.
local function make_button(tree, label, style_from, size, color, click, list)
  local b = new(tree, "Button", "button")
  U.try("menu button style", copy_button_style, b, style_from)
  local t = make_text(tree, label, size, color)
  local slot = b:SetContent(t)
  U.try("menu button slot", function()
    local src = style_from:GetChildAt(0).Slot
    slot:SetPadding(margin_table(src.Padding))
    slot:SetHorizontalAlignment(src.HorizontalAlignment)
    slot:SetVerticalAlignment(src.VerticalAlignment)
  end)
  list = list or buttons
  list[#list + 1] = { w = b, click = click, was = false }
  return b, t
end

local function make_box(tree, hint)
  local e = new(tree, "EditableTextBox", "box")
  U.try("menu box style", function()
    local d, s = e.WidgetStyle, native.umg_saveSlots.ETB_slotName.WidgetStyle
    for _, k in ipairs({ "BackgroundImageNormal", "BackgroundImageHovered", "BackgroundImageFocused", "BackgroundImageReadOnly" }) do copy_brush(d[k], s[k]) end
    d.Font.FontObject = s.Font.FontObject; d.Font.Size = 16
    copy_color(d.ForegroundColor.SpecifiedColor, s.ForegroundColor.SpecifiedColor)
    copy_color(d.BackgroundColor.SpecifiedColor, s.BackgroundColor.SpecifiedColor)
    copy_margin(d.Padding, s.Padding)
  end)
  if hint then e:SetHintText(FText(hint)) end
  return e
end

local function place(canvas, w, x, y, width, height)
  local slot = canvas:AddChildToCanvas(w)
  slot:SetPosition({ X = x, Y = y })
  slot:SetSize({ X = width, Y = height })
  return slot
end

local function fill(canvas, w)
  local slot = canvas:AddChildToCanvas(w)
  slot:SetAnchors({ Minimum = { X = 0, Y = 0 }, Maximum = { X = 1, Y = 1 } })
  slot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
  return slot
end

local function show(w, on) if U.valid(w) then w:SetVisibility(on and VISIBLE or COLLAPSED) end end

---------------------------------------------------------------------------------------------------------------
-- The window

local function status(text)
  M.status_text = text or ""
  if M.status_text ~= "" then U.log("menu: %s", M.status_text) end
  if U.valid(ui.session_status) then ui.session_status:SetText(FText(M.status_text)) end
  if U.valid(ui.status) then ui.status:SetText(FText(M.status_text)) end
  if U.valid(ui.add_status) then ui.add_status:SetText(FText(M.status_text)) end
  if U.valid(ui.skin_status) then ui.skin_status:SetText(FText(M.status_text)) end
end

local function save_name()
  local box = M.view == "session" and ui.session_name or ui.name_box
  if not U.valid(box) then return end
  local name = box:GetText():ToString():gsub("[%c]", ""):gsub("^%s+", ""):gsub("%s+$", ""):sub(1, 24)
  if name ~= "" and name ~= C.get("name") then C.set("name", name) end
end

local function refresh_rows()
  if not U.valid(ui.scroll) then return end
  ui.scroll:ClearChildren()
  row_buttons = {}
  if M.selected and not Servers.list[M.selected] then M.selected = nil end
  local tree = widget.WidgetTree
  for i, s in ipairs(Servers.list) do
    -- Long names and addresses are shortened so a row never runs past the window edge.
    local function short(text, n) if #text > n then return text:sub(1, n - 3) .. "..." end return text end
    local label = string.format("%s    %s:%d", short(s.name, 24), short(s.address, 22), s.port)
    local b = make_button(tree, label, native.umg_saveSlots.button_back, 15, ORANGE, function()
      M.selected = i
      refresh_rows()
    end, row_buttons)
    if i == M.selected then b:SetBackgroundColor(SELECTED_TINT) end
    ui.scroll:AddChild(b)
  end
  show(ui.empty, #Servers.list == 0)
end

-- In-game panel: what it shows depends on whether you are hosting, joined, or neither.
local function refresh_session()
  if not U.valid(ui.session_text) then return end
  local text, action, port_row
  if S.mode == "host" then
    text = string.format("Hosting on port %s\nPlayers (%d/%d): %s\n\nOthers join from the main menu: Multiplayer > Add server. They need your IP address and port.\n\nChat: T",
      C.get("port"), S.player_count(), S.max_players or C.num("max_players"), table.concat(S.player_names(), ", "))
    action = "Stop hosting"
  elseif S.mode == "client" then
    text = not S.joined and "Connecting to " .. (S.server or "host") .. "..."
      or string.format("Connected to %s\nPlayers (%d/%d): %s\n\nChat: T", S.server or "host",
        S.player_count(), S.max_players or 8, table.concat(S.player_names(), ", "))
    action = "Leave game"
  else
    text = "Host this world for up to " .. C.get("max_players") .. " players.\n\nPlayers outside your local network can only join if your router forwards this UDP port to your PC."
    action = "Host game"
    port_row = true
  end
  if text ~= M.session_shown then M.session_shown = text; ui.session_text:SetText(FText(text)) end
  if action ~= M.action_shown then M.action_shown = action; ui.session_action:SetText(FText(action)) end
  show(ui.session_port_label, port_row); show(ui.session_port, port_row)
end

local function do_session_action()
  if S.mode then
    S.leave_saving(status, function() status(""); refresh_session() end)
    return
  end
  save_name()
  local port = tonumber((ui.session_port:GetText():ToString():gsub("%s", "")))
  if not port or port ~= math.floor(port) or port < 1 or port > 65535 then status("Port must be a number from 1 to 65535."); return end
  C.set("port", port)
  status("")
  if not S.host(port) then status("Port unavailable. It may be in use by another program.") end
  refresh_session()
end

---------------------------------------------------------------------------------------------------------------
-- Skins: a list with a picture of the one looked at, and what others wear that is not here yet

local function megabytes(n) return string.format(n < 10485760 and "%.1f MB" or "%.0f MB", n / 1048576) end

local open_section = {}               -- headings the player opened or closed
local BUNDLED = "Built-in characters"
local function refresh_skins()
  if not U.valid(ui.skin_list) then return end
  ui.skin_list:ClearChildren()
  skin_buttons = {}
  local tree, worn = widget.WidgetTree, C.get("skin")
  local function short(t, n) if #t > n then return t:sub(1, n - 2) .. "..." end return t end
  local function row(name, title)
    local b = make_button(tree, (name == worn and "> " or "") .. short(title, 26), native.umg_saveSlots.button_back, 14, ORANGE, function()
      M.looking = name; refresh_skins_soon = true
    end, skin_buttons)
    if name == M.looking then b:SetBackgroundColor(SELECTED_TINT) end
    ui.skin_list:AddChild(b)
  end
  -- a heading that opens and closes its section
  local function heading(title, count, click)
    local open = open_section[title]
    ui.skin_list:AddChild((make_button(tree, string.format("%s %s%s", open and "-" or "+", short(title, 24), count and " (" .. count .. ")" or ""),
      native.umg_saveSlots.button_createNew, 14, WHITE, click or function() open_section[title] = not open; refresh_skins_soon = true end, skin_buttons)))
    return open
  end
  row("", "Default")
  for _, section in ipairs(Skins.sections()) do
    if open_section[section.title] == nil then                    -- closed at first, except where the worn or looked at one is
      open_section[section.title] = false
      for _, s in ipairs(section.skins) do if s.name == worn or s.name == M.looking then open_section[section.title] = true end end
    end
    if heading(section.title, #section.skins) then for _, s in ipairs(section.skins) do row(s.name, s.title) end end
  end
  if heading(BUNDLED, nil, function()
    if open_section[BUNDLED] then open_section[BUNDLED] = false; refresh_skins_soon = true
    elseif Skins.may_show() then open_section[BUNDLED] = true; refresh_skins_soon = true
    else M.want_view = "spoiler" end
  end) then for _, s in ipairs(Skins.bundled()) do row(s.name, s.title) end end

  -- the character itself, turning; the pack's own picture if that cannot be drawn
  local hidden = Skins.is_bundled(M.looking) and not Skins.may_show()
  local drawn = not hidden and Preview.show(M.looking) or nil
  local picture = not drawn and M.looking ~= "" and not hidden and Skins.picture(M.looking) or nil
  show(ui.skin_picture, drawn ~= nil or picture ~= nil)
  if drawn then ui.skin_picture:SetBrushResourceObject(drawn) elseif picture then ui.skin_picture:SetBrushFromTexture(picture, false) end
  ui.skin_title:SetText(FText(M.looking == "" and "Default" or Skins.title(M.looking)))
  M.skin_missing_shown = nil
end

local function wear()
  C.set("skin", M.looking or "")
  if S.skins then S.skins.changed() end
  if M.view == "skins" then refresh_skins() end
  if M.looking == "" then status("Default character applied.")
  elseif Skins.is_bundled(M.looking) then status(Skins.title(M.looking) .. " applied. Players who hide built-in characters see the default character.")
  else status(Skins.title(M.looking) .. " applied. Players without it are offered a download.") end
end

local quiet_from_now = false
local function refresh_spoiler() ui.spoiler_quiet_text:SetText(FText((quiet_from_now and "[x]" or "[  ]") .. " Do not show this message again")) end
local function reveal()
  Skins.agree(quiet_from_now)
  open_section[BUNDLED] = true
  if S.skins then S.skins.reveal() end
  M.want_view = "skins"
end

-- What others wear that is not here: the button is only there when there is something to get.
local function refresh_missing()
  local list, bytes = {}, 0
  if S.skins and S.joined then list, bytes = S.skins.missing() end
  local busy = S.skins and S.skins.busy()
  local label = busy and "Cancel" or string.format("Download %d (%s)", #list, megabytes(bytes))
  if label ~= M.skin_missing_shown then
    M.skin_missing_shown = label
    ui.skin_get_text:SetText(FText(label)); show(ui.skin_get, busy or #list > 0)
  end
  local p = busy and S.skins.progress
  if p then status(string.format("Downloading %s... %d%%", p.name, p.size > 0 and p.got * 100 // p.size or 0)) end
end
local function get_missing()
  if S.skins.busy() then S.skins.stop(); status("Download canceled."); return end
  S.skins.download((S.skins.missing()), function() status("Download complete."); refresh_skins() end)
end

-- Asked before joining somebody whose players wear skins that are not here.
local function refresh_ask()
  local a = S.skins and S.skins.asking
  if not a then return end
  local names = {}
  for i, s in ipairs(a.wanted) do if i <= 6 then names[#names + 1] = s.name end end
  if #a.wanted > 6 then names[#names + 1] = "and " .. #a.wanted - 6 .. " more" end
  local text = string.format("This game uses %d character%s you do not have (%s):\n%s\n\nDownload from the host? Only download from players you trust. Missing characters are shown as the default character.",
    #a.wanted, #a.wanted == 1 and "" or "s", megabytes(a.bytes), table.concat(names, ", "))
  local p = S.skins.progress
  if a.running then text = p and string.format("Downloading %s... %d%%\n%s", p.name, p.size > 0 and p.got * 100 // p.size or 0, p.left > 0 and p.left .. " remaining" or "") or "Downloading..." end
  if text ~= M.ask_shown then M.ask_shown = text; ui.ask_text:SetText(FText(text)); show(ui.ask_yes, not a.running) end
end

local function refresh_camera()
  ui.camera_on_text:SetText(FText(View.on and "On" or "Off"))
  for key, text in pairs(ui.camera_texts) do text:SetText(FText(View.says(key))) end
end

-- The character large, on the whole screen: to be turned, moved and looked at closely with the mouse.
local grip = {}                       -- the mouse: where it was, how far the wheel was
local function refresh_viewer()
  local pc = G.controller()
  local lib = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary")
  local v, scale = lib:GetViewportSize(pc), lib:GetViewportScale(pc)
  local w, h = v.X / scale - 60, v.Y / scale - 160
  if w ~= grip.w or h ~= grip.h then grip.w, grip.h = w, h; ui.viewer_picture_slot:SetSize({ X = w, Y = h }); ui.viewer_catch_slot:SetSize({ X = w, Y = h }) end
  local drawn = not (Skins.is_bundled(M.looking) and not Skins.may_show()) and Preview.show(M.looking, { w, h }) or nil
  show(ui.viewer_picture, drawn ~= nil)
  if drawn then ui.viewer_picture:SetBrushResourceObject(drawn) end
  ui.viewer_title:SetText(FText((M.looking == "" and "Default" or Skins.title(M.looking))))
  ui.viewer_pose_text:SetText(FText(Preview.pose_name()))
  ui.viewer_drag_text:SetText(FText(grip.moves and "Drag: Move" or "Drag: Rotate"))
end
local WHEEL_MIDDLE, WHEEL_STEP = 50000, 100
local function viewer_mouse()
  local pc = G.controller()
  local lib = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary")
  local at = lib:GetMousePositionOnViewport(pc)
  local left = ui.viewer_catch_button:IsPressed()
  local right = VotVMPInput_RightMouse and VotVMPInput_RightMouse() and (grip.right or ui.viewer_catch:IsHovered() or ui.viewer_catch_button:IsHovered())
  if (left or right) and grip.held and grip.x then
    local x, y = (at.X - grip.x) / grip.h, (at.Y - grip.y) / grip.h
    if x ~= 0 or y ~= 0 then if right or grip.moves then Preview.move(x, y) else Preview.drag(x, y) end end
  end
  grip.held, grip.right, grip.x, grip.y = left or right, right, at.X, at.Y
  -- the wheel scrolls a list nobody sees; how far it went is how much closer to look
  local off = ui.viewer_catch:GetScrollOffset()
  if math.abs(off - WHEEL_MIDDLE) > 1 then
    if grip.wheel and not right then Preview.zoom((WHEEL_MIDDLE - off) / WHEEL_STEP) end
    ui.viewer_catch:SetScrollOffset(WHEEL_MIDDLE)
  else grip.wheel = true end
end

local function set_view(name)
  if name == "skins" and M.view ~= "skins" and M.view ~= "spoiler" and M.view ~= "viewer" then M.back_to = M.view end
  if name ~= "skins" and name ~= "viewer" then Preview.close() end
  M.view = name
  show(ui.window, name ~= "viewer")
  show(ui.viewer_view, name == "viewer")
  if name == "viewer" then grip = { moves = grip.moves }; refresh_viewer() end
  show(ui.skins_view, name == "skins")
  show(ui.spoiler_view, name == "spoiler")
  show(ui.camera_view, name == "camera")
  if name == "camera" then refresh_camera() end
  if VoicePage then VoicePage.shown(name) end
  ui.title:SetText(FText(VoicePage and VoicePage.title(name) or TITLES[name] or "Multiplayer"))
  show(ui.ask_view, name == "ask")
  show(ui.list_view, name == "list")
  show(ui.add_view, name == "add")
  show(ui.session_view, name == "session")
  status("")
  if name == "session" then
    M.session_shown, M.action_shown = nil, nil
    ui.session_port:SetText(FText(C.get("port")))
    ui.session_name:SetText(FText(C.get("name")))
    refresh_session()
  end
  if name == "skins" then M.looking = M.looking or C.get("skin"); refresh_skins() end
  if name == "spoiler" then quiet_from_now = false; refresh_spoiler() end
  if name == "ask" then M.ask_shown = nil; refresh_ask() end
  if name == "add" then
    ui.add_name:SetText(FText("")); ui.add_address:SetText(FText("")); ui.add_port:SetText(FText(C.get("port")))
    ui.add_address:SetKeyboardFocus()
  end
end

local function do_add()
  local entry, problem = Servers.parse(ui.add_name:GetText():ToString(), ui.add_address:GetText():ToString(), ui.add_port:GetText():ToString())
  if not entry then status(problem); return end
  Servers.add(entry)
  M.selected = #Servers.list
  set_view("list")
  refresh_rows()
end

local function do_remove()
  if not M.selected then status("Select a server first."); return end
  Servers.remove(M.selected)
  M.selected = nil
  refresh_rows()
  status("")
end

-- Joins one server entry: ask the host, receive its world, load it, then join. Also used by dev automation.
function M.join_server(e)
  if M.busy then return end
  M.busy = true
  status("Connecting to " .. e.name .. "...")
  S.world.fetch(e.address, e.port, function(info, reason)
    M.busy = false
    if not info then status(reason); return end
    if not G.import_world(info.world, info.mode) then status("Could not save the host's world to disk."); return end
    status(string.format("Joining %s (%d/%d players). Loading world...", info.host_name, info.players, info.max_players))
    S.join_after_load(e.address, e.port, info.map)
    if not G.load_level(info.map) then S.pending_join = nil; status("Could not load the world.") end
  end, function(got, size)
    if size > 0 then status(string.format("Downloading world... %d%%", math.floor(got * 100 / size))) end
  end)
end

local function do_join()
  local e = M.selected and Servers.list[M.selected]
  if not e then status(#Servers.list == 0 and "Add a server first." or "Select a server first."); return end
  save_name()
  M.join_server(e)
end

-- The dimmed background with a window of the game's own look in the middle -> its canvas, its heading
local function framed(tree, root, slots, width, height, heading)
  -- Dim everything behind the window, the same way the game's own menu windows do (black at half strength).
  -- The dimmer is hit-testable on purpose: the menu behind cannot be clicked while this window is open.
  local dim = new(tree, "Image", "dim")
  U.try("menu dim", function()
    local src = slots.WidgetTree.RootWidget:GetChildAt(0)
    if src:IsA("/Script/UMG.Image") then copy_brush(dim.Brush, src.Brush)
    else copy_color(dim.Brush.TintColor.SpecifiedColor, { R = 0, G = 0, B = 0, A = 0.5 }) end
  end)
  fill(root, dim)
  local win = new(tree, "CanvasPanel", "window")
  local ws = root:AddChildToCanvas(win)
  ws:SetAnchors({ Minimum = { X = 0.5, Y = 0.5 }, Maximum = { X = 0.5, Y = 0.5 } })
  ws:SetAlignment({ X = 0.5, Y = 0.5 })
  ws:SetPosition({ X = 0, Y = 0 })
  ws:SetSize({ X = width, Y = height })

  -- Window background and frame: the same brushes the game's own windows use.
  U.try("menu frame", function()
    local n = 0
    for i = 0, slots.canvas_window:GetChildrenCount() - 1 do
      local src = slots.canvas_window:GetChildAt(i)
      if src:IsA("/Script/UMG.Image") then
        local img = new(tree, "Image", "frame")
        copy_brush(img.Brush, src.Brush)
        fill(win, img)
        n = n + 1
        if n == 2 then img:SetVisibility(SELF_HIT_INVISIBLE - 1) end   -- the border never eats clicks
      end
    end
  end)

  -- Header: a framed strip with the centered title, like the game's own windows.
  U.try("menu header", function()
    local hdr = new(tree, "Image", "header")
    copy_brush(hdr.Brush, slots.canvas_window:GetChildAt(2).Brush)
    hdr:SetVisibility(SELF_HIT_INVISIBLE - 1)
    place(win, hdr, 0, 0, width, HEADER_H)
  end)
  local title = make_text(tree, heading, 20, WHITE)
  title:SetJustification(1)
  place(win, title, 0, 8, width, HEADER_H - 8)
  return win, title
end

local function build()
  local pc = G.controller(); if not pc then return false end
  local w = G.widget_lib():Create(pc, StaticFindObject("/Script/UMG.UserWidget"), pc)
  if not U.valid(w) or not U.valid(w.WidgetTree) then return false end
  local tree = w.WidgetTree
  local slots = native.umg_saveSlots
  ui = {}
  buttons = {}
  local root = new(tree, "CanvasPanel", "root")
  tree.RootWidget = root
  root:SetVisibility(SELF_HIT_INVISIBLE)
  local win, title = framed(tree, root, slots, WIN_W, WIN_H, "Multiplayer")
  ui.window, ui.title = win, title

  -- Server list view
  local lv = new(tree, "CanvasPanel", "list_view"); fill(win, lv); ui.list_view = lv
  place(lv, make_text(tree, "Player name", 15, WHITE), 24, 68, 120, 28)
  ui.name_box = make_box(tree, "Player"); ui.name_box:SetText(FText(C.get("name")))
  place(lv, ui.name_box, 150, 60, 170, 38)
  if VoicePage then place(lv, make_button(tree, "Voice chat", slots.button_createNew, 15, ORANGE, function() save_name(); set_view("voice") end), 330, 59, 130, 40) end
  ui.scroll = new(tree, "ScrollBox", "servers")
  place(lv, ui.scroll, 24, 112, WIN_W - 48, 250)
  ui.empty = make_text(tree, "No saved servers.", 14, WHITE)
  ui.empty:SetAutoWrapText(true)
  place(lv, ui.empty, 36, 122, WIN_W - 72, 80)
  ui.status = make_text(tree, "", 14, WHITE); ui.status:SetAutoWrapText(true)
  place(lv, ui.status, 24, 370, WIN_W - 48, 60)
  local by, bw, bh = WIN_H - 58, 140, 40
  place(lv, make_button(tree, "Join", slots.button_play, 15, ORANGE, do_join), 24, by, bw, bh)
  place(lv, make_button(tree, "Add server", slots.button_createNew, 15, ORANGE, function() save_name(); set_view("add") end), 24 + 150, by, bw, bh)
  local rm = make_button(tree, "Remove", slots.button_delete, 15, { R = 1, G = 0, B = 0, A = 1 }, do_remove)
  U.try("menu remove tint", function() local c = slots.button_delete.BackgroundColor; rm:SetBackgroundColor({ R = c.R, G = c.G, B = c.B, A = c.A }) end)
  place(lv, rm, 24 + 300, by, bw, bh)
  place(lv, make_button(tree, "Back", slots.button_back, 15, ORANGE, function() M.close() end), WIN_W - 24 - bw, by, bw, bh)

  -- Skins
  local kv = new(tree, "CanvasPanel", "skins_view"); fill(win, kv); ui.skins_view = kv
  ui.skin_list = new(tree, "ScrollBox", "skins"); place(kv, ui.skin_list, 24, 64, 290, 312)
  ui.skin_picture = new(tree, "Image", "picture"); place(kv, ui.skin_picture, 345, 64, Preview.SIZE, Preview.SIZE)
  ui.skin_title = make_text(tree, "", 15, WHITE); ui.skin_title:SetAutoWrapText(true); ui.skin_title:SetJustification(1)
  place(kv, ui.skin_title, 334, 326, 282, 26)
  place(kv, make_button(tree, "Preview", slots.button_createNew, 14, ORANGE, function() M.want_view = "viewer" end), 395, 350, 160, 32)
  ui.skin_status = make_text(tree, "", 14, WHITE); ui.skin_status:SetAutoWrapText(true)
  place(kv, ui.skin_status, 24, 384, WIN_W - 48, 52)
  place(kv, make_button(tree, "Apply", slots.button_play, 15, ORANGE, wear), 24, by, bw, bh)
  ui.skin_get, ui.skin_get_text = make_button(tree, "Download", slots.button_createNew, 15, ORANGE, get_missing)
  place(kv, ui.skin_get, 24 + 150, by, 200, bh)
  place(kv, make_button(tree, "Back", slots.button_back, 15, ORANGE, function() set_view(M.back_to or "list") end), WIN_W - 24 - bw, by, bw, bh)
  place(lv, make_button(tree, "Character", slots.button_createNew, 15, ORANGE, function() save_name(); set_view("skins") end), 470, 59, 146, bh)

  -- The same, large
  local gv = new(tree, "CanvasPanel", "viewer_view"); fill(root, gv); ui.viewer_view = gv; show(gv, false)
  local function low(child, x, y, w, h, side, bottom)          -- side: 0 left, 0.5 middle, 1 right
    local s = gv:AddChildToCanvas(child)
    s:SetAnchors({ Minimum = { X = side, Y = bottom and 1 or 0 }, Maximum = { X = side, Y = bottom and 1 or 0 } }); s:SetAlignment({ X = side, Y = bottom and 1 or 0 })
    s:SetPosition({ X = x, Y = y }); s:SetSize({ X = w, Y = h })
    return s
  end
  ui.viewer_picture = new(tree, "Image", "large"); ui.viewer_picture_slot = low(ui.viewer_picture, 0, 56, 100, 100, 0.5)
  -- over it lies an endless empty list made of one button without a look: it feels the mouse and the wheel
  ui.viewer_catch = new(tree, "ScrollBox", "catch"); ui.viewer_catch_slot = low(ui.viewer_catch, 0, 56, 100, 100, 0.5)
  U.try("viewer catch", function() ui.viewer_catch:SetScrollBarVisibility(1); ui.viewer_catch:SetConsumeMouseWheel(1); ui.viewer_catch:SetAnimateWheelScrolling(false); ui.viewer_catch:SetAllowOverscroll(false); ui.viewer_catch:SetWheelScrollMultiplier(1); ui.viewer_catch.bAllowRightClickDragScrolling = false end)
  local tall = new(tree, "SizeBox", "tall"); tall:SetHeightOverride(100000)
  ui.viewer_catch_button = new(tree, "Button", "feel"); ui.viewer_catch_button:SetBackgroundColor({ R = 0, G = 0, B = 0, A = 0 })
  tall:SetContent(ui.viewer_catch_button); ui.viewer_catch:AddChild(tall)
  ui.viewer_title = make_text(tree, "", 20, WHITE); ui.viewer_title:SetJustification(1); low(ui.viewer_title, 0, 16, 700, 36, 0.5)
  local hint = make_text(tree, "Drag: Rotate   |   Right-drag: Move   |   Scroll: Zoom", 14, WHITE); hint:SetJustification(1); low(hint, 0, -66, 900, 24, 0.5, true)
  local function act(label, x, w, click, side) local b, t = make_button(tree, label, slots.button_createNew, 15, ORANGE, click); low(b, x, -18, w, bh, side or 0.5, true); return t end
  ui.viewer_drag_text = act("", -330, 200, function() grip.moves = not grip.moves; refresh_viewer() end)
  act("Zoom in", -170, 90, function() Preview.zoom(3) end); act("Zoom out", -74, 90, function() Preview.zoom(-3) end)
  act("Reset", 20, 80, function() Preview.reset() end)
  ui.viewer_pose_text = act("", 134, 130, function() Preview.pose(); refresh_viewer() end)
  act("Apply", 262, 100, function() wear(); refresh_viewer() end)
  act("Back", 380, 110, function() M.want_view = "skins" end)

  -- Before the game's own characters are shown
  local pv = new(tree, "CanvasPanel", "spoiler_view"); fill(win, pv); ui.spoiler_view = pv
  place(pv, make_text(tree, "Spoiler warning", 20, { R = 1, G = 0, B = 0, A = 1 }), 24, 72, 400, 34)
  local warning = make_text(tree, "Built-in characters may contain spoilers.\n\nIf shown, they are also visible on other players. While hidden, those players appear as the default character.", 15, WHITE)
  warning:SetAutoWrapText(true); place(pv, warning, 24, 122, WIN_W - 48, 200)
  local quiet
  quiet, ui.spoiler_quiet_text = make_button(tree, "", slots.button_back, 15, ORANGE, function() quiet_from_now = not quiet_from_now; refresh_spoiler() end)
  place(pv, quiet, 24, 340, 380, 38)
  place(pv, make_button(tree, "Show", slots.button_play, 15, ORANGE, reveal), 24, by, 180, bh)
  place(pv, make_button(tree, "Cancel", slots.button_back, 15, ORANGE, function() M.want_view = "skins" end), WIN_W - 24 - 180, by, 180, bh)

  -- The question before joining
  local qv = new(tree, "CanvasPanel", "ask_view"); fill(win, qv); ui.ask_view = qv
  ui.ask_text = make_text(tree, "", 15, WHITE); ui.ask_text:SetAutoWrapText(true); place(qv, ui.ask_text, 24, 80, WIN_W - 48, 300)
  ui.ask_yes = make_button(tree, "Download", slots.button_play, 15, ORANGE, function() if S.skins.asking then S.skins.asking.yes(); refresh_ask() end end)
  place(qv, ui.ask_yes, 24, by, 180, bh)
  place(qv, make_button(tree, "Skip", slots.button_back, 15, ORANGE, function() if S.skins.asking then S.skins.asking.no() end end), WIN_W - 24 - 180, by, 180, bh)

  -- Add server view
  local av = new(tree, "CanvasPanel", "add_view"); fill(win, av); ui.add_view = av
  place(av, make_text(tree, "Server details", 17, WHITE), 24, 68, 400, 30)
  place(av, make_text(tree, "Server name", 15, WHITE), 24, 118, 180, 28)
  ui.add_name = make_box(tree, "Optional"); place(av, ui.add_name, 210, 110, WIN_W - 234, 38)
  place(av, make_text(tree, "IP address", 15, WHITE), 24, 172, 180, 28)
  ui.add_address = make_box(tree, "203.0.113.5"); place(av, ui.add_address, 210, 164, WIN_W - 234, 38)
  place(av, make_text(tree, "Port", 15, WHITE), 24, 226, 180, 28)
  ui.add_port = make_box(tree, "7777"); place(av, ui.add_port, 210, 218, 140, 38)
  ui.add_status = make_text(tree, "", 14, WHITE); ui.add_status:SetAutoWrapText(true)
  place(av, ui.add_status, 24, 280, WIN_W - 48, 60)
  place(av, make_button(tree, "Add", slots.button_createNew, 15, ORANGE, do_add), 24, by, bw, bh)
  place(av, make_button(tree, "Cancel", slots.button_back, 15, ORANGE, function() set_view("list") end), WIN_W - 24 - bw, by, bw, bh)

  -- In-game view (opened from the pause menu): host, stop hosting or leave, and who is here.
  local sv = new(tree, "CanvasPanel", "session_view"); fill(win, sv); ui.session_view = sv
  place(sv, make_text(tree, "Player name", 15, WHITE), 24, 68, 120, 28)
  ui.session_name = make_box(tree, "Player"); place(sv, ui.session_name, 150, 60, 170, 38)
  if VoicePage then place(sv, make_button(tree, "Voice chat", slots.button_createNew, 15, ORANGE, function() save_name(); set_view("voice") end), 330, 59, 130, bh) end
  place(sv, make_button(tree, "Character", slots.button_createNew, 15, ORANGE, function() save_name(); set_view("skins") end), 470, 59, 146, bh)
  ui.session_text = make_text(tree, "", 14, WHITE); ui.session_text:SetAutoWrapText(true)
  place(sv, ui.session_text, 24, 116, WIN_W - 48, 200)
  ui.session_port_label = make_text(tree, "Port", 15, WHITE); place(sv, ui.session_port_label, 24, 332, 120, 28)
  ui.session_port = make_box(tree, "7777"); place(sv, ui.session_port, 150, 324, 140, 38)
  ui.session_status = make_text(tree, "", 14, WHITE); ui.session_status:SetAutoWrapText(true)
  place(sv, ui.session_status, 24, 376, WIN_W - 48, 56)
  place(sv, make_button(tree, "Third person", slots.button_createNew, 15, ORANGE, function() save_name(); set_view("camera") end), WIN_W - 24 - 236, 322, 236, bh)
  local action_button, action_text = make_button(tree, "Host game", slots.button_play, 15, ORANGE, do_session_action)
  ui.session_action = action_text
  place(sv, action_button, 24, by, 180, bh)
  place(sv, make_button(tree, "Back", slots.button_back, 15, ORANGE, function() M.close() end), WIN_W - 24 - bw, by, bw, bh)

  -- Seeing oneself: one row for each setting, a click takes the next choice
  local cv = new(tree, "CanvasPanel", "camera_view"); fill(win, cv); ui.camera_view = cv
  ui.camera_texts = {}
  local y = 64
  local function setting(title, text, click)
    place(cv, make_text(tree, title, 15, WHITE), 24, y + 8, 180, 28)
    local b, t = make_button(tree, text, slots.button_back, 15, ORANGE, function() click(); refresh_camera() end)
    place(cv, b, 210, y, WIN_W - 234, 38); y = y + 48
    return t
  end
  ui.camera_on_text = setting("Third person view", "Off", View.toggle)
  for _, s in ipairs(View.settings) do ui.camera_texts[s.key] = setting(s.title, "", function() View.next(s.key) end) end
  local hint = make_text(tree, "F7: Toggle third person\nF8: Change camera", 14, WHITE)
  hint:SetAutoWrapText(true); place(cv, hint, 24, y + 12, WIN_W - 48, 80)
  place(cv, make_button(tree, "Character", slots.button_createNew, 15, ORANGE, function() set_view("skins") end), 24, by, bw, bh)
  place(cv, make_button(tree, "Back", slots.button_back, 15, ORANGE, function() set_view("session") end), WIN_W - 24 - bw, by, bw, bh)

  if VoicePage then
    VoicePage.build({ window = win, width = WIN_W, bottom = by, place = place, fill = fill, show = show,
      new = function(class, name) return new(tree, class, name) end, text = function(...) return make_text(tree, ...) end,
      button = function(label, click, list) return make_button(tree, label, slots.button_back, 15, ORANGE, click, list) end,
      go = function(name) M.want_view = name or M.in_main_menu and "list" or "session" end })
  end

  w:AddToViewport(950)
  widget = w
  return true
end

function M.close()
  save_name()
  Preview.close()
  if VoicePage then VoicePage.shown(nil) end
  M.open = false
  show(widget, false)
end

function M.show()
  if not U.valid(native) then return end
  if not (U.valid(widget) and widget:IsInViewport()) then
    widget = nil
    if not U.try("menu build", build) then return end
  end
  -- Close any of the game's own sub-screens (settings, help, ...) so the two never overlap.
  U.try("menu switcher", function() native.switcher_widgets:SetActiveWidgetIndex(0) end)
  M.open = true
  show(widget, true)
  if M.in_main_menu then
    Servers.load()
    set_view(S.skins and S.skins.asking and "ask" or "list")
    refresh_rows()
  else
    set_view("session")
  end
end

if S.skins then
  S.skins.on_ask = function()
    local answer = require("dev").opts.skins            -- test copies answer by themselves
    if answer then if answer == "yes" then S.skins.asking.yes() else S.skins.asking.no() end return end
    if M.open then set_view("ask") end
  end
end

function M.toggle() if M.open then M.close() else M.show() end end

---------------------------------------------------------------------------------------------------------------
-- The "Multiplayer" entry in the game's own button column

-- Pause menu only: one press hosts the loaded world with the saved name and port. While hosting it shows how many
-- are in and opens the panel; a player who joined somebody does not see it.
local host_button
local function host_label()
  if S.mode == "host" then
    local n = S.player_count()
    return string.format("Hosting (%d/%d)", n, S.max_players or C.num("max_players"))
  end
  return "Host game"
end
local function host_click()
  if S.mode then M.toggle(); return end
  if not S.host(C.num("port")) then
    M.toggle()
    status("Port " .. C.get("port") .. " unavailable. It may be in use by another program.")
  end
end
local function refresh_host_button()
  if not host_button or not U.valid(host_button.w) then return end
  show(host_button.w, S.mode ~= "client")
  local label = host_label()
  if label ~= host_button.shown then host_button.shown = label; host_button.text:SetText(FText(label)) end
end

local function inject(start)
  local column = start:GetParent()
  host_button = nil
  if not M.in_main_menu then
    local w, text = make_button(native.WidgetTree, host_label(), start, native.tex_btnStart.Font.Size, WHITE, host_click, {})
    host_button = { w = w, text = text, click = host_click, was = false }
  end
  local b = make_button(native.WidgetTree, "Multiplayer", start, native.tex_btnStart.Font.Size, WHITE, function() M.toggle() end, {})
  -- Put it right under the first button: take the later entries out, add ours, put them back as they were.
  local later = {}
  for i = column:GetChildIndex(start) + 1, column:GetChildrenCount() - 1 do
    local c = column:GetChildAt(i)
    local s = c.Slot
    later[#later + 1] = { w = c, pad = { Left = s.Padding.Left, Top = s.Padding.Top, Right = s.Padding.Right, Bottom = s.Padding.Bottom },
      h = s.HorizontalAlignment, v = s.VerticalAlignment, size = { Value = s.Size.Value, SizeRule = s.Size.SizeRule } }
  end
  for _, e in ipairs(later) do e.w:RemoveFromParent() end
  local ss = start.Slot
  for _, w in ipairs({ b, host_button and host_button.w }) do
    local mine = column:AddChildToVerticalBox(w)
    mine:SetHorizontalAlignment(ss.HorizontalAlignment); mine:SetVerticalAlignment(ss.VerticalAlignment)
  end
  refresh_host_button()
  for _, e in ipairs(later) do
    local s = column:AddChildToVerticalBox(e.w)
    s:SetPadding(e.pad); s:SetHorizontalAlignment(e.h); s:SetVerticalAlignment(e.v); s:SetSize(e.size)
  end
  mp_button = { w = b, click = function() M.toggle() end, was = false }
end

---------------------------------------------------------------------------------------------------------------
-- A message that has to be answered: one line of text and OK. The world behind it stands still meanwhile.

local notice             -- { text =, done =, w = its widget once it is up, buttons = }
function M.notice(text, done) notice = { text = text, done = done } end
local function build_notice()
  local pc = G.controller(); if not pc then return end
  local w = G.widget_lib():Create(pc, StaticFindObject("/Script/UMG.UserWidget"), pc)
  if not U.valid(w) or not U.valid(w.WidgetTree) then return end
  local tree, slots = w.WidgetTree, native.umg_saveSlots
  local root = new(tree, "CanvasPanel", "root")
  tree.RootWidget = root
  local win = framed(tree, root, slots, 460, 200, "Multiplayer")
  local text = make_text(tree, notice.text, 17, WHITE)
  text:SetJustification(1); text:SetAutoWrapText(true)
  place(win, text, 24, 74, 412, 50)
  notice.buttons = {}
  place(win, make_button(tree, "OK", slots.button_back, 15, ORANGE, M.answer, notice.buttons), 155, 142, 150, 40)
  w:AddToViewport(1000)
  notice.w = w
end
function M.answer()
  local n = notice
  if not n or not n.w then return false end
  notice = nil
  if U.valid(n.w) then n.w:RemoveFromParent() end
  n.done()
  return true
end
-- -> true while it is up: nothing else of the menu works then
local function show_notice()
  if not notice then return false end
  if not (U.valid(notice.w) and notice.w:IsInViewport()) then notice.w = nil; U.try("notice", build_notice) end
  if not notice.w then return false end
  M.shown = true                                            -- lets the pointer go
  local pc = G.controller()
  if pc then
    pc.bShowMouseCursor = true
    if not M.in_main_menu and not G.gameplay_statics():IsGamePaused(pc) then
      G.widget_lib():SetInputMode_UIOnlyEx(pc, notice.w, 0)
      G.gameplay_statics():SetGamePaused(pc, true)
    end
  end
  for _, e in ipairs(notice.buttons) do
    local pressed = e.w:IsPressed()
    if e.was and not pressed and e.w:IsHovered() then e.click(); return true end
    e.was = pressed
  end
  return true
end

-- The host quit, crashed or can no longer be reached: this world was theirs, so it ends here too.
S.on_host_lost = function()
  M.notice("Connection to the host lost.", function()
    if G.map_name() ~= T.menu_map then
      local pc = G.controller()
      if pc then G.gameplay_statics():SetGamePaused(pc, false) end
      G.load_level(T.menu_map)
    end
  end)
end

---------------------------------------------------------------------------------------------------------------
-- Per-frame work (game thread)

local function poll(list)
  for _, e in ipairs(list) do
    if U.valid(e.w) then
      local pressed = e.w:IsPressed()
      if e.was and not pressed and e.w:IsHovered() then
        e.was = false
        U.try("menu click", e.click)
        return true          -- the click may have rebuilt the lists; stop for this frame
      end
      e.was = pressed
    end
  end
  return false
end

local frame, native_map = 0, nil
local voice_buttons, voice_rows = {}, {}

function M.update()
  M.shown = false               -- the game's own menu is up: the main menu or the pause menu
  if M.paused then return end   -- dev switch (dev.txt: menu=off)
  frame = frame + 1
  if S.skins then S.skins.tick(U.now_ms()) end
  local map = G.map_name()
  if map ~= native_map then
    native_map, native, mp_button, widget, M.open, M.busy = map, nil, nil, nil, false, false
  end
  M.in_main_menu = map == T.menu_map
  -- The same game widget is the main menu and, inside a world, the pause menu.
  if not M.in_main_menu and not G.local_player() then return end
  if not U.valid(native) then
    mp_button, widget, M.open = nil, nil, false
    if frame % 30 ~= 0 then return end
    native = FindFirstOf(T.menu_widget_class)
    if not U.valid(native) then native = nil; return end
  end
  if not mp_button or not U.valid(mp_button.w) then
    local anchor = M.in_main_menu and native.button_start or native.button_Resume
    if not U.valid(anchor) or not U.valid(native.umg_saveSlots) then return end
    if not U.try("menu inject", function() inject(anchor); return true end) then return end
  end
  local shown = native:GetVisibility() ~= COLLAPSED
  M.shown = shown
  if show_notice() then return end
  if not shown then
    if M.open then M.close() end      -- the pause menu was closed
    return
  end
  if frame % 30 == 0 then U.try("menu host button", refresh_host_button) end
  if not poll({ mp_button }) and host_button and S.mode ~= "client" then poll({ host_button }) end
  if not M.open then return end
  -- One of the game's own sub-screens was opened: step aside.
  local idx = U.try("menu switcher", function() return native.switcher_widgets:GetActiveWidgetIndex() end)
  if idx and idx ~= 0 then M.close(); return end
  if M.view == "session" and frame % 30 == 0 then U.try("menu session", refresh_session) end
  if M.want_view then local v = M.want_view; M.want_view = nil; set_view(v) end
  if M.view == "viewer" then
    U.try("menu viewer", viewer_mouse); U.try("menu viewer", Preview.turn, U.now_ms())
    if frame % 30 == 0 then U.try("menu viewer", refresh_viewer) end
  elseif M.view == "skins" then
    Preview.turn(U.now_ms())
    if frame % 10 == 0 then U.try("menu skins", refresh_missing) end
    if refresh_skins_soon then refresh_skins_soon = false; U.try("menu skins", refresh_skins) end
  elseif M.view == "ask" then
    if not (S.skins and S.skins.asking) then set_view("list") elseif frame % 10 == 0 then U.try("menu ask", refresh_ask) end
  elseif VoicePage and VoicePage.title(M.view) then
    voice_buttons, voice_rows = VoicePage.update(M.view, frame)
    if not poll(voice_buttons) then poll(voice_rows) end
    return
  end
  if not poll(buttons) and not (M.view == "list" and poll(row_buttons)) and M.view == "skins" then poll(skin_buttons) end
end

-- Enter and Escape while the window is open. Return true when the key was used here.
function M.on_enter()
  if notice and notice.w then return M.answer() end
  if not M.open then return false end
  if M.view == "add" then do_add() elseif M.view == "list" then do_join() end
  return true
end

function M.on_escape()
  if notice and notice.w then return M.answer() end
  if not M.open then return false end
  if M.view == "add" then set_view("list") elseif M.view == "skins" then set_view(M.back_to or "list")
  elseif M.view == "camera" then set_view("session")
  elseif M.view == "voice_players" or M.view == "voice_devices" then set_view("voice")
  elseif M.view == "voice" then if not VoicePage.on_escape() then set_view(M.in_main_menu and "list" or "session") end
  elseif M.view == "viewer" then set_view("skins")
  elseif M.view == "spoiler" then set_view("skins")
  elseif M.view == "ask" then if S.skins.asking then S.skins.asking.no() end
  else M.close() end
  return true
end

-- For tests: does what a click on the button with this label does. true when there is such a button on show.
local function on_show(w) while U.valid(w) do if not w:IsVisible() then return false end w = w:GetParent() end return true end
function M.press(label)
  for _, l in ipairs({ notice and notice.buttons or {}, buttons, row_buttons, skin_buttons, voice_buttons, voice_rows }) do
    for _, e in ipairs(l) do
      if U.valid(e.w) and on_show(e.w) and e.w:GetChildAt(0):GetText():ToString() == label then e.click(); return true end
    end
  end
  return false
end

return M
