-- Wire protocol (see docs/protocol.md). All integers little-endian; strings are length-prefixed (s2).
local P = {}

P.VERSION = 1

-- ENet channels (must match src/native/votvmp/net.hpp)
P.CH_CONTROL, P.CH_STATE, P.CH_FILE, P.CH_VOICE = 0, 1, 2, 3

P.HELLO        = 1   -- client -> host : proto u16, mod version, game version, player id, name, skin, map
P.WELCOME      = 2   -- host -> client : your id u8, max players u8, seconds the host's game has been running f64, count u8, {id u8, name, skin, map}*
P.REJECT       = 3   -- host -> client : reason text
P.PLAYER_JOIN  = 4   -- host -> all    : id u8, name, skin, map
P.PLAYER_LEAVE = 5   -- host -> all    : id u8, reason text
P.CHAT         = 6   -- client -> host : text        | host -> all : from id u8, text
P.MAP          = 7   -- client -> host : map         | host -> all : id u8, map
P.SKIN_LIST    = 8   -- host -> client : count u16, {name, size u32, sha256}*   (skin pack download, later milestone)
P.QUERY        = 9   -- client -> host : proto u16, mod version, game version, player id   (asks about the game without joining)
P.INFO         = 10  -- host -> client : host map, players u8, max players u8, host name
P.WORLD_REQUEST = 11 -- client -> host : (empty) after INFO: send me your world
P.WORLD_BEGIN  = 12  -- host -> client : size u32, game mode u8, size once unpacked u32 (lz.hpp)    (then WORLD_CHUNK on the file channel)
P.WORLD_CHUNK  = 13  -- host -> client : bytes
P.WORLD_END    = 14  -- host -> client : (empty)
P.STATE        = 16
P.CLOCK        = 17  -- host -> client : where the host's day/night clock is (about once a second)
P.PLAYER_SAVE  = 20  -- client -> host : the player's personal part of the save, as a small save file
P.PLAYER_SAVED = 21  -- host -> client : u8 stored (1) or refused (0)
P.SAVE_REQUEST = 22  -- host -> client : (empty) send your personal save now (the host is about to stop)  -- client -> host : state       | host -> client : count u8, {id u8, state}*

P.KEEPER       = 94  -- host -> all : player u8 (0 = nobody), turn u16, level      whose copy of that level counts (keepers.lua)
P.WORLD_OF     = 95  -- both ways : turn u16, player u8, except u8, message        about a level's world, to or from its keeper
function P.keeper(map, id, turn) return string.pack("<BBI2s2", P.KEEPER, id, turn, map) end

local STATE_FMT = "<I4ffffffffHi2"   -- time ms, pos xyz, yaw, pitch (the look), vel xyz, flags, turn of the body in hundredths
P.STATE_SIZE = string.packsize(STATE_FMT)

function P.pack_state(s)
  return string.pack(STATE_FMT, s.t & 0xFFFFFFFF, s.x, s.y, s.z, s.yaw, s.pitch, s.vx, s.vy, s.vz, s.flags or 0, math.floor(((s.body or s.yaw) + 180) % 360 * 100 - 18000))
end

function P.unpack_state(data, pos)
  local s = {}
  s.t, s.x, s.y, s.z, s.yaw, s.pitch, s.vx, s.vy, s.vz, s.flags, s.body, pos = string.unpack(STATE_FMT, data, pos)
  s.body = s.body / 100
  return s, pos
end

function P.hello(mod_version, game_version, player_id, name, skin, map)
  return string.pack("<BI2s2s2s2s2s2s2", P.HELLO, P.VERSION, mod_version, game_version, player_id, name, skin, map)
end

function P.welcome(your_id, max_players, players, running)
  local parts = { string.pack("<BBBdB", P.WELCOME, your_id, max_players, running or 0, #players) }
  for _, p in ipairs(players) do parts[#parts + 1] = string.pack("<Bs2s2s2", p.id, p.name, p.skin, p.map) end
  return table.concat(parts)
end

function P.query(mod_version, game_version, player_id) return string.pack("<BI2s2s2s2", P.QUERY, P.VERSION, mod_version, game_version, player_id) end
function P.info(map, count, max_players, host_name) return string.pack("<Bs2BBs2", P.INFO, map, count, max_players, host_name) end
function P.world_request() return string.pack("<B", P.WORLD_REQUEST) end
function P.world_begin(size, mode, whole) return string.pack("<BI4BI4", P.WORLD_BEGIN, size, mode, whole) end
function P.world_chunk(data) return string.pack("<B", P.WORLD_CHUNK) .. data end
function P.world_end() return string.pack("<B", P.WORLD_END) end
local CLOCK_FMT = "<BI4I4ffi4ff"   -- type, seq, host time ms, day seconds, total seconds, day number, speed, day length
function P.clock(c) return string.pack(CLOCK_FMT, P.CLOCK, c.seq, c.host_ms, c.day, c.total, c.day_number, c.scale, c.max) end
function P.read_clock(d)
  if #d < string.packsize(CLOCK_FMT) then return nil end
  local c = {}
  local _
  _, c.seq, c.host_ms, c.day, c.total, c.day_number, c.scale, c.max = string.unpack(CLOCK_FMT, d)
  return c
end
function P.player_save(data) return string.pack("<B", P.PLAYER_SAVE) .. data end
function P.player_saved(ok) return string.pack("<BB", P.PLAYER_SAVED, ok and 1 or 0) end
function P.read_player_saved(d) return #d >= 2 and d:byte(2) == 1 end
function P.save_request() return string.pack("<B", P.SAVE_REQUEST) end
function P.reject(reason) return string.pack("<Bs2", P.REJECT, reason) end
function P.player_join(p) return string.pack("<BBs2s2s2", P.PLAYER_JOIN, p.id, p.name, p.skin, p.map) end
function P.player_leave(id, reason) return string.pack("<BBs2", P.PLAYER_LEAVE, id, reason) end
function P.chat_up(text) return string.pack("<Bs2", P.CHAT, text) end
function P.chat_down(id, text) return string.pack("<BBs2", P.CHAT, id, text) end
function P.map_up(map) return string.pack("<Bs2", P.MAP, map) end
function P.map_down(id, map) return string.pack("<BBs2", P.MAP, id, map) end
function P.state_up(s) return string.pack("<B", P.STATE) .. P.pack_state(s) end

function P.state_down(list)   -- list of {id=, state=}
  local parts = { string.pack("<BB", P.STATE, #list) }
  for _, e in ipairs(list) do parts[#parts + 1] = string.pack("<B", e.id) .. P.pack_state(e.state) end
  return table.concat(parts)
end

return P
