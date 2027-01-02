-- Wire format of the object sync messages (types 24 to 45, see docs/protocol.md). Pure packing, tested offline.
-- Readers return nil for anything malformed.
local Pose = require("pose")
local O = {
  READY = 24, MANIFEST = 25, MANIFEST_END = 26, NEED = 27, SPAWN = 28, SPAWN_REQ = 29, SPAWN_ACK = 30,
  REMOVE = 31, REMOVE_REQ = 32, REMOVE_ACK = 33, CLAIM = 34, OWNER = 35, RELEASE = 36, REST = 37, STATES = 38,
  DIGEST = 39, BUCKET_REQ = 40, BUCKET = 41, UNTAKEN = 42, BOX_OP = 43, BOX = 44, BOX_REQ = 45, REVOKE = 52,
}
local pack, unpack = string.pack, string.unpack
local POSE = "ffffff"

local function guard(fn)
  return function(d)
    local ok, r = pcall(fn, d)
    if ok then return r end
    return nil
  end
end
local function read_pose(d, pos)
  local p = {}
  p[1], p[2], p[3], p[4], p[5], p[6], pos = unpack("<" .. POSE, d, pos)
  if not Pose.sane(p) then error("bad pose") end
  return p, pos
end
local function pose_bytes(p) return pack("<" .. POSE, p[1], p[2], p[3], p[4], p[5], p[6]) end

function O.ready() return pack("<B", O.READY) end

-- One entry of the object list a joiner checks its world against.
-- e = { id, key, class, epoch, rev, owner, sim, pose, box = sum over a container's contents, 0 for other things }
function O.manifest(list)
  local classes, order, body = {}, {}, {}
  for _, e in ipairs(list) do
    if not classes[e.class] then order[#order + 1] = e.class; classes[e.class] = #order end
    body[#body + 1] = pack("<I4s1I2I2I4BBi8", e.id, e.key, classes[e.class], e.epoch, e.rev, e.owner, e.sim and 1 or 0, e.box or 0) .. pose_bytes(e.pose)
  end
  local head = { pack("<BI2", O.MANIFEST, #order) }
  for _, c in ipairs(order) do head[#head + 1] = pack("<s2", c) end
  return table.concat(head) .. pack("<I2", #list) .. table.concat(body)
end
local function read_list(d, pos)
  local nc; nc, pos = unpack("<I2", d, pos)
  local classes = {}
  for i = 1, nc do classes[i], pos = unpack("<s2", d, pos) end
  local n; n, pos = unpack("<I2", d, pos)
  local list = {}
  for i = 1, n do
    local e, ci, sim = {}, nil, nil
    e.id, e.key, ci, e.epoch, e.rev, e.owner, sim, e.box, pos = unpack("<I4s1I2I2I4BBi8", d, pos)
    e.class, e.sim = assert(classes[ci]), sim == 1
    e.pose, pos = read_pose(d, pos)
    list[i] = e
  end
  return list
end
O.read_manifest = guard(function(d) return read_list(d, 2) end)
function O.manifest_end(count) return pack("<BI4", O.MANIFEST_END, count) end
O.read_manifest_end = guard(function(d) return (unpack("<I4", d, 2)) end)

function O.ids(kind, list)
  local t = { pack("<BI2", kind, #list) }
  for _, id in ipairs(list) do t[#t + 1] = pack("<I4", id) end
  return table.concat(t)
end
O.read_ids = guard(function(d)
  local n, pos = unpack("<I2", d, 2)
  local list = {}
  for i = 1, n do list[i], pos = unpack("<I4", d, pos) end
  return list
end)

-- A whole object. e = { id, epoch, rev, owner, sim, pose, class, data }
function O.spawn(e)
  return pack("<BI4I2I4BB", O.SPAWN, e.id, e.epoch, e.rev, e.owner, e.sim and 1 or 0) .. pose_bytes(e.pose) .. pack("<s2s4s4", e.class, e.data, e.contents or "")
end
O.read_spawn = guard(function(d)
  local e, sim, pos = {}, nil, nil
  e.id, e.epoch, e.rev, e.owner, sim, pos = unpack("<I4I2I4BB", d, 2)
  e.sim = sim == 1
  e.pose, pos = read_pose(d, pos)
  e.class, e.data, e.contents = unpack("<s2s4s4", d, pos)
  return e
end)
-- tmp = the sender's number for the new object until it has an id. prev = tmp of an earlier request for the same
-- item that the player picked up again before it was answered (0 = none). was = id of the thing it was made from (0 = none).
function O.spawn_req(e)
  return pack("<BI4I4I4B", O.SPAWN_REQ, e.tmp, e.prev or 0, e.was or 0, e.sim and 1 or 0) .. pose_bytes(e.pose) .. pack("<s2s4s4", e.class, e.data, e.contents or "")
end
O.read_spawn_req = guard(function(d)
  local e, sim, pos = {}, nil, nil
  e.tmp, e.prev, e.was, sim, pos = unpack("<I4I4I4B", d, 2)
  e.sim = sim == 1
  e.pose, pos = read_pose(d, pos)
  e.class, e.data, e.contents = unpack("<s2s4s4", d, pos)
  return e
end)
function O.spawn_ack(tmp, id, epoch) return pack("<BI4I4I2", O.SPAWN_ACK, tmp, id, epoch) end   -- id 0 = refused
O.read_spawn_ack = guard(function(d) local e = {}; e.tmp, e.id, e.epoch = unpack("<I4I4I2", d, 2); return e end)

function O.remove(id) return pack("<BI4", O.REMOVE, id) end
-- t = when the player did it, on their own clock, so that the first of two wins and not the one nearer to the host
function O.remove_req(id, t) return pack("<BI4i8", O.REMOVE_REQ, id, t) end
O.read_remove_req = guard(function(d) local id, t = unpack("<I4i8", d, 2); return { id = id, t = t } end)
function O.revoke(id, key) return pack("<BI4s1", O.REVOKE, id, key) end       -- somebody was quicker: give it back
O.read_revoke = guard(function(d) local id, key = unpack("<I4s1", d, 2); return { id = id, key = key } end)
function O.untaken(id) return pack("<BI4", O.UNTAKEN, id) end
-- text = what the host's copy of a container held when it was taken ("" for other things)
function O.remove_ack(id, ok, text) return pack("<BI4Bs4", O.REMOVE_ACK, id, ok and 1 or 0, text or "") end
O.read_id = guard(function(d) return (unpack("<I4", d, 2)) end)
O.read_remove_ack = guard(function(d) local id, ok, text = unpack("<I4Bs4", d, 2); return { id = id, ok = ok == 1, text = text } end)

-- load = it lies on something the sender moves
function O.claim(id, epoch, grab, t, load) return pack("<BI4I2Bi8", O.CLAIM, id, epoch, (grab and 1 or 0) + (load and 2 or 0), t) end
O.read_claim = guard(function(d) local id, epoch, g, t = unpack("<I4I2Bi8", d, 2); return { id = id, epoch = epoch, grab = g & 1 == 1, load = g & 2 == 2, t = t } end)
-- answer = this is the no to a claim of the receiver, not just news
function O.owner(id, epoch, owner, grab, answer) return pack("<BI4I2BB", O.OWNER, id, epoch, owner, (grab and 1 or 0) + (answer and 2 or 0)) end
O.read_owner = guard(function(d) local id, epoch, owner, g = unpack("<I4I2BB", d, 2); return { id = id, epoch = epoch, owner = owner, grab = g & 1 == 1, answer = g & 2 == 2 } end)

-- t = sender's clock in ms, so the resting place is reached after the movement that led there has been shown.
function O.release(id, t, sim, pose) return pack("<BI4i8B", O.RELEASE, id, t, sim and 1 or 0) .. pose_bytes(pose) end
O.read_release = guard(function(d)
  local id, t, sim, pos = unpack("<I4i8B", d, 2)
  return { id = id, t = t, sim = sim == 1, pose = (read_pose(d, pos)) }
end)
function O.rest(id, epoch, rev, source, t, sim, pose)
  return pack("<BI4I2I4Bi8B", O.REST, id, epoch, rev, source, t, sim and 1 or 0) .. pose_bytes(pose)
end
O.read_rest = guard(function(d)
  local id, epoch, rev, source, t, sim, pos = unpack("<I4I2I4Bi8B", d, 2)
  return { id = id, epoch = epoch, rev = rev, source = source, t = t, sim = sim == 1, pose = (read_pose(d, pos)) }
end)

-- Movement of several objects simulated by one player. list = { {id, epoch, pose}, ... }
O.STATES_MAX = 40
local ANG = 32768 / 180
local function pack_angle(a) return math.floor(((a + 180) % 360 - 180) * ANG + 0.5) & 0xFFFF end
local function read_angle(v) if v >= 32768 then v = v - 65536 end return v / ANG end
function O.states(source, t, list)
  local out = { pack("<BBi8B", O.STATES, source, t, #list) }
  for _, e in ipairs(list) do
    local p = e.pose
    out[#out + 1] = pack("<I4I2fffI2I2I2", e.id, e.epoch, p[1], p[2], p[3], pack_angle(p[4]), pack_angle(p[5]), pack_angle(p[6]))
  end
  return table.concat(out)
end
O.read_states = guard(function(d)
  local m, n, pos = { list = {} }, nil, nil
  m.source, m.t, n, pos = unpack("<Bi8B", d, 2)
  for i = 1, n do
    local id, epoch, x, y, z, a, b, c
    id, epoch, x, y, z, a, b, c, pos = unpack("<I4I2fffI2I2I2", d, pos)
    local p = { x, y, z, read_angle(a), read_angle(b), read_angle(c) }
    if not Pose.sane(p) then error("bad pose") end
    m.list[i] = { id = id, epoch = epoch, pose = p }
  end
  return m
end)

function O.digest(bucket, count, sum) return pack("<BBI4i8", O.DIGEST, bucket, count, sum) end
O.read_digest = guard(function(d) local b, n, s = unpack("<BI4i8", d, 2); return { bucket = b, count = n, sum = s } end)
function O.bucket_req(bucket) return pack("<BB", O.BUCKET_REQ, bucket) end
function O.bucket(bucket, list) return pack("<BB", O.BUCKET, bucket) .. O.manifest(list):sub(2) end
O.read_bucket_req = guard(function(d) return (unpack("<B", d, 2)) end)
O.read_bucket = guard(function(d) return { bucket = d:byte(2), list = read_list(d, 3) } end)

-- A player took things out of a container or put things in. out = keys, into = item texts. no = the sender's count.
function O.box_op(id, no, out, into)
  local t = { pack("<BI4I4I2", O.BOX_OP, id, no, #out) }
  for _, k in ipairs(out) do t[#t + 1] = pack("<s4", k) end
  t[#t + 1] = pack("<I2", #into)
  for _, it in ipairs(into) do t[#t + 1] = pack("<s4s4", it.key, it.text) end
  return table.concat(t)
end
O.read_box_op = guard(function(d)
  local m, n, pos = { out = {}, into = {} }, nil, nil
  m.id, m.no, n, pos = unpack("<I4I4I2", d, 2)
  for i = 1, n do m.out[i], pos = unpack("<s4", d, pos) end
  n, pos = unpack("<I2", d, pos)
  for i = 1, n do local it = {}; it.key, it.text, pos = unpack("<s4s4", d, pos); m.into[i] = it end
  return m
end)
-- What is in a container now. by, no = the change that led to it; denied = keys that player did not get.
function O.box(id, by, no, denied, text)
  local t = { pack("<BI4BI4I2", O.BOX, id, by, no, #denied) }
  for _, k in ipairs(denied) do t[#t + 1] = pack("<s4", k) end
  t[#t + 1] = pack("<s4", text)
  return table.concat(t)
end
O.read_box = guard(function(d)
  local m, n, pos = { denied = {} }, nil, nil
  m.id, m.by, m.no, n, pos = unpack("<I4BI4I2", d, 2)
  for i = 1, n do m.denied[i], pos = unpack("<s4", d, pos) end
  m.text = unpack("<s4", d, pos)
  return m
end)
function O.box_req(id) return pack("<BI4", O.BOX_REQ, id) end

return O
