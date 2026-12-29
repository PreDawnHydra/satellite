-- Developer aids, active only when Mods/VotVMP/dev.txt exists (never shipped):
--   * a file-driven console: Mods/VotVMP/repl.lua is executed on the game thread whenever it changes,
--     output goes to repl.out (see scripts/repl.sh)
--   * optional automation from dev.txt (key=value): autoload=<map>, auto=host | auto=join:<address>
local U = require("util")
local G = require("game")
local D = { enabled = false, opts = {} }

local base = U.mod_dir
local last_src

function P(...)
  local t = {}
  for i, v in ipairs({ ... }) do t[i] = tostring(v) end
  local f = io.open(base .. "repl.out", "a"); if not f then return end
  f:write(table.concat(t, " ") .. "\n"); f:close()
end

function D.init()
  local s = U.read_file(base .. "dev.txt")
  if not s then return end
  D.enabled = true
  for line in s:gmatch("[^\r\n]+") do
    local k, v = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
    if k then D.opts[k] = v end
  end
  last_src = U.read_file(base .. "repl.lua")   -- never re-run a snippet left over from an earlier launch
  U.log("dev mode on")
  local o = D.opts
  if o.film then U.film = 1000000 end                 -- film=<ms>: each picture is that much later than the last one, however long it took
  if o.lag or o.jitter or o.loss then
    require("bad_net").enable(tonumber(o.lag) or 0, tonumber(o.jitter) or 0, tonumber(o.loss) or 0)
  end
end

-- Per-frame functions of test snippets; one that returns true is finished. Snippets must use this instead of
-- LoopInGameThreadAfterFrames: registering a new UE4SS loop from inside a running one corrupts UE4SS's list of
-- loops and crashes the game a little later. (Returning true does not end such a loop either.)
local loops = {}
function DEV_LOOP(fn) loops[#loops + 1] = fn end
function D.run_loops()
  local now = loops
  loops = {}
  for _, fn in ipairs(now) do
    local ok, finished = pcall(fn)
    if not ok then P("LOOP ERR", finished) elseif not finished then loops[#loops + 1] = fn end
  end
end

-- Called once in a while on the game thread.
function D.poll_repl()
  local src = U.read_file(base .. "repl.lua")
  if not src or src == last_src or #src == 0 then return end
  last_src = src
  local fn, err = load(src, "repl")
  if not fn then P("LOADERR", err) return end
  local ok, e = pcall(fn)
  P(ok and "OK" or ("ERR " .. tostring(e)))
end

-- Test automation: get from the boot screen into a map without any input. Called on the game thread ~1/s.
local stage, stage_time = 0, 0
function D.automate(session)
  local map = D.opts.autoload
  if stage == 0 and map then
    local d = FindFirstOf("ui_disclaimer_C")
    if U.valid(d) then
      d["BndEvt__umg_disclaimer_button_play_K2Node_ComponentBoundEvent_1_OnButtonClickedEvent__DelegateSignature"](d)
      stage, stage_time = 1, os.clock()
    end
  elseif stage == 1 and map == "menu" then
    if G.map_name() == "menu" and os.clock() - stage_time > 3 then stage = 3; U.log("dev: in main menu") end
  elseif stage == 1 and G.map_name() == "menu" and os.clock() - stage_time > 3 then
    local gm = FindFirstOf("mainGamemode_C")
    if U.valid(gm) then
      -- skip the one-time icon rendering on fresh test profiles
      if gm.save_main.previousVersion:ToString() == "" then
        gm.save_main.previousVersion = G.tables.game_version
        G.gameplay_statics():SaveGameToSlot(gm.save_main, "data", 0)
      end
      -- Test worlds get a real save slot, like a world started from the menu (dev.txt: slot=<name>).
      if D.opts.slot then
        local gs, gi = G.gameplay_statics(), G.game_instance()
        local obj = gs:DoesSaveGameExist(D.opts.slot, 0) and gs:LoadGameFromSlot(D.opts.slot, 0)
          or gs:CreateSaveGameObject(StaticFindObject(G.tables.save_slot_class))
        local existing = gs:DoesSaveGameExist(D.opts.slot, 0)
        gi:setSaveSlotObject(obj, D.opts.slot)
        if existing then gi.loadObjects = true end      -- load the objects in it, as the game's menu does
      end
      G.lib():loadLevel(FName(map), "PQXYyeofZ8cr5rJD4YXLVw", true, gm)
      stage = 2
    end
  elseif stage == 2 and G.map_name():lower() == map:lower() and G.local_player() then
    stage = 3
    U.log("dev: in map %s", map)
  end
  if (stage == 3 or not map) and D.opts.auto and not D.auto_done then
    D.auto_done = true
    local addr = D.opts.auto:match("^join:(.+)$")
    local menu_addr = D.opts.auto:match("^menujoin:(.+)$")     -- the full main-menu join flow, without clicking
    if menu_addr then require("menu").join_server({ name = menu_addr, address = menu_addr, port = tonumber(D.opts.port) or 7777 })
    elseif addr then session.join(addr) else session.host(tonumber(D.opts.port)) end
  end
end

return D
