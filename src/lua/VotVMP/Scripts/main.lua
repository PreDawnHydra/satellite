-- VotVMP: Voices of the Void multiplayer. Lua entry point.
-- The native core (dlls/main.dll) provides the network transport as VotVMPNet_* functions.
local U = require("util")
local C = require("config")
local G = require("game")
local Chat = require("chat")
local S = require("session")
-- Synced features plug into the session core here. Adding a new synced system means adding a module to this list.
require("features.movement")(S)
require("features.chat_relay")(S)
S.world = require("features.world_snapshot")(S)
require("features.clock")(S)
S.weather = require("features.weather")(S)
require("features.lifts")(S)                -- before objects: says what is on its way up or down
S.objects = require("features.objects")(S)
S.object_states = require("features.object_states")(S)
S.life = require("features.life")(S)
S.hurt = require("features.hurt")(S)
require("features.sleep")(S)
if VotVMPStage_Deep then VotVMPStage_Deep(table.concat(G.tables.stage_deep, ",")) end
if VotVMPStage_Living then VotVMPStage_Living(table.concat(G.tables.stage_living, ",")) end
S.stage = require("features.stage")(S)
S.skins = require("features.skins")(S)
S.hands = require("features.hands")(S)
S.ride = require("features.ride")(S)
require("features.nudge")(S)
S.share = require("features.share")(S)
S.desk = require("features.desk")(S)
S.fixtures = require("features.fixtures")(S)
require("features.rescue")(S)
S.pictures = require("features.pictures")(S)
S.windows = require("features.windows")(S)
S.media = require("features.media")(S)
S.fittings = require("features.fittings")(S)
S.player_save = require("features.player_save")(S, S.world)
S.world_keep = require("features.world_keep")(S)
S.voice = require("features.voice")(S)
local Commands = require("commands")
local Dev = require("dev")
local Menu = require("menu")
local View = require("thirdperson")
local OwnBody = require("own_body")
OwnBody.figure = View.figure
S.voice.outside = View.figure

-- Binary-safe send: the native side needs the byte length passed explicitly.
if VotVMPNet_SendRaw then
  function VotVMPNet_Send(peer, channel, reliable, data) return VotVMPNet_SendRaw(peer, channel, reliable, data, #data) end
end

U.log("starting (mod %s, native core %s)", S.MOD_VERSION, VotVMPNet_Version and tostring(VotVMPNet_Version()) or "MISSING")
C.load()
Dev.init()
if Dev.opts.voice_mic or Dev.opts.voice_out then VotVMPVoice_Files(Dev.opts.voice_mic or "", Dev.opts.voice_out or "") end      -- tests: files instead of sound devices
if Dev.opts.packs == "own" then require("skins").only_own = true end
if Dev.opts.menu == "off" then Menu.paused = true end
Chat.on_submit = Commands.on_chat_submit

-- Frame loop. Everything runs on the game thread through UE4SS's own game-thread loop. (Do not call
-- ExecuteInGameThread from LoopAsync or key callbacks: those run on other threads and racing the Lua registry
-- crashes the game with "Ref was not function".) Input callbacks only set flags that the loop picks up.
local frame = 0
local want_chat, want_enter, want_escape, want_view, want_camera = false, false, false, false, false
local console_lines = {}
-- The game keeps the pointer in its window for good, in its menus too, so that one cannot get at anything else on the
-- desktop. In the main menu and while paused it is let go. dev.txt cursor=soft: for copies that cannot hold it at all.
local function cursor()
  local pc = G.controller()
  if Menu.shown or pc and G.gameplay_statics():IsGamePaused(pc) then VotVMPInput_Cursor(0)
  elseif Dev.opts.cursor == "soft" and pc and not pc.bShowMouseCursor and G.local_player() then VotVMPInput_Cursor(1) end
end
local function tick()
  frame = frame + 1
  if U.film then U.film = U.film + tonumber(Dev.opts.film); if VotVMPFit_Clock then VotVMPFit_Clock(U.film) end end
  if G.controller() then Chat.ensure() end
  U.try("menu", VotVMP.menu.update)
  -- Enter and Escape go to the multiplayer menu while it is open, otherwise to chat (only inside a world).
  if want_enter then
    want_enter = false
    if not U.try("menu enter", VotVMP.menu.on_enter) and G.local_player() then U.try("chat enter", Chat.on_enter) end
  end
  if want_escape then
    want_escape = false
    if not U.try("menu escape", VotVMP.menu.on_escape) then U.try("chat escape", Chat.on_escape) end
  end
  if want_chat then want_chat = false; if G.local_player() then U.try("chat open", Chat.on_open, S.joined) end end
  U.try("chat watch", Chat.watch, S.joined)
  if #console_lines > 0 then
    local lines = console_lines
    console_lines = {}
    for _, line in ipairs(lines) do U.try("console", Commands.run, line) end
  end
  U.try("cursor", cursor)
  U.try("own body", OwnBody.update, U.now_ms())
  S.update()
  if want_view then want_view = false; if G.local_player() and not Chat.open then View.toggle() end end
  if want_camera then want_camera = false; if not Chat.open then View.next_camera() end end
  U.try("third person", View.update, S)
  if Dev.enabled then
    U.try("dev loops", Dev.run_loops)
    if frame % 30 == 0 then U.try("dev repl", Dev.poll_repl) end
    if frame % 60 == 0 then U.try("dev automate", Dev.automate, S) end
  end
end

LoopInGameThreadAfterFrames(1, function() U.try("tick", tick) end)

RegisterKeyBind(Key.T, function() want_chat = true end)              -- the game has no use for T
RegisterKeyBind(Key.RETURN, function() want_enter = true end)
RegisterKeyBind(Key.LEFT_ARROW, function() S.life.step(-1) end)      -- only used while dead: watch somebody else
RegisterKeyBind(Key.RIGHT_ARROW, function() S.life.step(1) end)
RegisterKeyBind(Key.F7, function() want_view = true end)             -- third person view on and off, and where from
RegisterKeyBind(Key.F8, function() want_camera = true end)
RegisterKeyBind(Key.ESCAPE, function() want_escape = true end)

-- Game console: "mp host", "mp join 1.2.3.4", "mp leave", ...
RegisterConsoleCommandHandler("mp", function(full, params)
  console_lines[#console_lines + 1] = table.concat(params, " ")
  return true
end)

-- Expose modules to the dev console.
VotVMP = { session = S, chat = Chat, game = G, config = C, commands = Commands, menu = Menu, view = View, dev = Dev }
