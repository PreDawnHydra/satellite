-- Player profile and settings, stored as key=value lines in Mods/VotVMP/config.txt.
local U = require("util")
local C = { path = U.mod_dir .. "config.txt", values = {} }

local defaults = {
  name = "Player",
  player_id = "",        -- permanent random ID, generated on first run
  skin = "",             -- player model name ("" = default body)
  port = "7777",
  max_players = "8",
  last_server = "",
  bundled_shown = "",    -- 1 = the game's own characters may be shown without asking again (they can be spoilers)
  view_camera = "", view_distance = "", view_height = "", view_shoulder = "",      -- third person view (thirdperson.lua)
  voice_mode = "open",   -- the microphone: open (when one talks), push (while a key is held), off
  voice_key = "66",      -- push to talk: Windows' number of the key (B)
  voice_mic = "", voice_speakers = "",          -- Windows' names of the devices, "" = the usual ones
  voice_sensitivity = "5", voice_boost = "100", voice_volume = "100",
  voice_clean = "on",       -- take fans and hum out of the microphone
  voice_own = "off",       -- the room's echo of one's own voice: off, soft, normal, strong
  voice_players = "",    -- volumes of single players (voice_core.lua)
  voice_usual = "",      -- how loud this player usually talks, in dB; learned
  voice_told = "",       -- 1 = has been told once that the microphone is on
  skins_skipped = "",    -- skins the player said no to, not offered again when joining
}

local function new_guid()
  math.randomseed(os.time() + math.floor(os.clock() * 1000000))
  local t = {}
  for i = 1, 32 do t[i] = string.format("%x", math.random(0, 15)) end
  return table.concat(t)
end

function C.load()
  for k, v in pairs(defaults) do C.values[k] = v end
  local s = U.read_file(C.path)
  if s then
    for line in s:gmatch("[^\r\n]+") do
      local k, v = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
      if k then C.values[k] = v end
    end
  end
  if C.values.player_id == "" then C.values.player_id = new_guid(); C.save() end
end

function C.save()
  local keys = {}
  for k in pairs(C.values) do keys[#keys + 1] = k end
  table.sort(keys)
  local out = {}
  for _, k in ipairs(keys) do out[#out + 1] = k .. "=" .. tostring(C.values[k]) end
  U.write_file(C.path, table.concat(out, "\n") .. "\n")
end

function C.get(k) return C.values[k] end
function C.num(k) return tonumber(C.values[k]) or tonumber(defaults[k]) end
function C.set(k, v) C.values[k] = tostring(v); C.save() end

return C
