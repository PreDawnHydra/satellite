-- The object sync logic: which computer simulates which object, and how every other copy is kept identical.
-- No game calls in here. The game is reached through `world` (features/objects.lua provides the real one, the
-- offline tests a simulated one) and the network through `send`.
--
-- The rules:
--   * The host has the list of all objects. Every object has one id, the same on every copy.
--   * At any moment exactly one copy simulates a moving object ("mine" there); on all others it is moved along
--     without physics ("follow"). An object nobody touches is at "rest": asleep, at one agreed pose, everywhere.
--   * Whoever grabs or bumps into a resting object takes it over at once, tells the host, and gives it back with
--     its final pose when it lies still. A grab beats a bump; between equals the host's order decides.
--   * What lies on or in something that is being moved belongs to whoever moves that, unless somebody holds it. Simulated by
--     two copies, the load and what carries it would grind through each other.
--   * An object at rest that moves on a copy where the local player has nothing to do with it is put back.
--   * Objects appear and disappear once, on the host's word. Taking one that somebody else already took is undone.
--   * Everything except movement in progress is sent reliably and in order. A rolling digest and a local audit
--     find and repair anything that still differs.
--
-- world:
--   events() -> { {kind="new"|"gone", h=handle}, ... }      moved() -> { {h=, pose=}, ... } changed since last call
--   describe(h) -> { class=, key= } or nil when the object is not one that is synced
--   set_key(h, key)   gives the object the key the host knows it by
--   wake(h)   (it is in somebody's hands: moves at once)
--   unsettled(h) -> true while the game is still setting the new object up
--   pose(h)  sim(h)  set_pose(h, pose)  set_sim(h, on)  sleep(h)  set_vel(h, v, w)
--   settles(h) -> does the game itself hold it where it lies, now or as soon as it sleeps
--   bears(h) -> nil: nothing that holds things by itself; otherwise whether it holds something just now (a loaded trash cart)
--   follow(h, on)   on: no physics and no pushing of other objects while it is moved along; off: as it was
--   box(h) -> contents text of a container, or nil (not a container, or not set up yet)   set_box(h, text)
--   carried_box(key) -> items in a container the player carries or wears, or nil   set_carried_box(key, items)
--   unpack_item(text) -> handle    puts an item from a container list on the floor next to the player
--   turns(class) -> does such a thing turn into another one when it touches something   calm(h, on)  keeps it from doing so
--   data(h) -> text, contents   spawn(class, data, contents, pose) -> handle or nil   destroy(h)
--   player() -> {x, y, z} or nil   held() -> { [handle] = true }   drop_held()
--   looked_at() -> handle of what the local player looks at, or nil, and whether the game lets the player take it
--   look_again()   has the game ask once more whether it can be taken
--   box_at(h) -> pose where a container is used, or nil: where it is
--   size(h) -> { middle x, y, z, half length, width, height } of its body, seen from the thing itself, or nil
--   owns(key) -> is it in the local player's inventory   untake(key) -> bool, takes it out again
local O = require("object_proto")
local Pose = require("pose")
local Box = require("contents")

local C = {
  DELAY = 100,              -- how far in the past others' movement is shown, ms
  SEND_MS = 50,
  BACKS = 4, BACK_MS = 10000,           -- put back this often within this time: held still until somebody is about to touch it
  TOUCH = 150, TOUCH_GRAB = 250,        -- that is: a player walks this close, or something in somebody's hands comes this close
  WAKE_MS = 200,            -- what is in somebody's hands is kept awake
  EPS_CM = 0.5, EPS_DEG = 0.5,          -- a resting object is out of place beyond this
  FINE_CM = 0.01, FINE_DEG = 0.02,      -- smaller creep than EPS but more than this is quietly undone
  STILL_CM = 0.3, STILL_DEG = 0.3, STILL_MS = 400,   -- less movement than this for this long is "lying still"
  ROCK_CM = 15, ROCK_DEG = 20, ROCK_MS = 5000,       -- rocking on the spot this long also counts as lying still
  TUMBLE_MS = 12000,        -- so does turning in any direction without leaving the spot, a paper on a heap for example
  ROCK_AGAIN = 15000,       -- and if it starts again by itself within this time, it is held still
  BLAME = 350,              -- something handled by another player this close is why an object at rest lost its hold
  BOX_ASK_MS = 3000,        -- the contents of one container are asked for this often at most when they turn out different here
  ASK_MS = 250,             -- what is looked at and can be taken again: the game is told this often at most
  BRACE_MS = 1500,          -- and it is held still for this long, or until the other player is done there
  LOOSE_MS = 10000,         -- what jumps this soon after it got its weight back, touched by nobody, lay a hair too deep in something
  AROUND = 250, AROUND_MS = 200, AROUND_REST = 450,      -- what lies this close to a thing others move is held still; looked for this often
  REACH = 400,              -- the local player can have bumped an object whose origin is this close
  CHAIN = 500, CHAIN_MS = 500,          -- so can an object this copy is moving
  TURN_CM = 150,            -- a thing that vanishes while another appears this close to it has turned into that one
  TURNS = 6, TURN_MS = 4000,            -- this often in the same place, each time within TURN_MS: it goes on forever and is stopped
  SPAWN_REACH = 1500,       -- new objects this close to the local player are taken to be the player's doing
  SETTLE_FRAMES = 2,        -- frames before a new object's saved state can be read
  JOIN_SLICE = 400,         -- objects put in place per frame after joining
  BUCKETS = 16, DIGEST_MS = 2000,
  AUDIT = 8,               -- resting objects checked per frame
  LIST_CHUNK = 400,
  CARRY_SIDE = 25, CARRY_OVER = 100,    -- what is at least twice this long and wide can carry; things this far above its top count as its load
  CARRY_MS = 250,           -- a load others still have is asked for this often
  HEAP_SPEED = 150,         -- what others move slower than this beside something of ours has landed: one copy moves the whole heap
  PAUSE_MS = 100,           -- a frame longer than this is the game standing still
  TIE_MS = 1500,            -- how long after a take somebody who was in fact earlier can still win it
  BOX_REACH = 700,          -- containers this close are watched for changes by the local player, one per frame
  BOX_FAR = 6,              -- and every this many frames one of all containers, to catch anything else
}

local Core = {}
Core.__index = Core
Core.C = C

-- cfg = { host = bool, me = player id, world =, send = fn(player id or "all" , data, reliable, except), log = fn }
-- On a client, send's first argument is ignored: everything goes to the host.
function Core.new(cfg)
  local buckets = {}
  for b = 0, C.BUCKETS - 1 do buckets[b] = {} end
  return setmetatable({
    buckets = buckets, squares = {}, boxes = {}, box_no = 0, ops = {}, frame = 0,
    host = cfg.host, me = cfg.me, w = cfg.world, tx = cfg.send, half_rtt = cfg.half_rtt or function() return 0 end, log = cfg.log or function() end,
    by_id = {}, by_h = {}, active = {}, count = 0,
    still = {}, fresh = {}, born = {}, was = {}, at = {}, next_id = 1, next_tmp = 1, tmp = {}, limbo = {},
    belongings = false,                             -- set when the local player's belongings changed; the owner clears it
    ready = cfg.host or false, peers = {},          -- host: player id -> true once it asked for the list
    clocks = {}, last_send = -math.huge, last_digest = -math.huge, bucket = 0, audit_key = nil,
    -- host: keys of removed objects and who removed them; refused second copies by player; ids given by request
    taken_keys = {}, taken_by = {}, taken_at = {}, void = {}, made = {},
    incoming = nil, place = {}, place_i = 1,
    stats = { put_back = 0, taken = 0, denied = 0, repaired = 0, untaken = 0 },
  }, Core)
end

---------------------------------------------------------------------------------------------------------------
-- Bookkeeping

local function bucket_of(id) return id % C.BUCKETS end

-- Where things lie, by squares of AROUND: to find what is around something without looking at everything.
local function square(x, y) return math.floor(x / C.AROUND) * 65536 + math.floor(y / C.AROUND) end
local function map_out(self, o)
  local at = o.square and self.squares[o.square]
  if at then at[o.id] = nil; if not next(at) then self.squares[o.square] = nil end end
  o.square = nil
end
local function map_in(self, o)
  local p = o.pose
  local k = p and square(p[1], p[2])
  if k == o.square then return end
  map_out(self, o)
  if not k then return end
  self.squares[k] = self.squares[k] or {}
  self.squares[k][o.id], o.square = o, k
end

function Core:put_on_map(o) map_in(self, o) end

-- Trash that lies against a cart becomes a pile, touches the cart, comes loose, lands, becomes a pile ... without end and
-- with a noise each time. After a few rounds the loose piece stays one, until somebody takes it.
local function restless(self, o)
  local w, p, now = self.w, o.cur or o.pose, self.now or 0
  if not self.ready and not self.host or not p or not w.turns or not w.turns(o.class) then return end
  self.turning = self.turning or {}
  local spot
  for i = #self.turning, 1, -1 do
    local t = self.turning[i]
    if now - t.at > C.TURN_MS then table.remove(self.turning, i)
    elseif Pose.dist2(t.p, p) < C.TURN_CM ^ 2 then spot = t end
  end
  if not spot then self.turning[#self.turning + 1] = { p = p, at = now, n = 1 }; return end
  spot.p, spot.at, spot.n = p, now, spot.n + 1
  if spot.n >= C.TURNS and o.h then o.calm = true; w.calm(o.h, true) end
end
local function add(self, o)
  map_in(self, o)
  self.by_id[o.id] = o
  self.buckets[bucket_of(o.id)][o.id] = o
  if o.h then self.by_h[o.h] = o end
  self.count = self.count + 1
  restless(self, o)
  if self.on_add then self.on_add(o) end
end
local function drop(self, o)
  if self.on_drop then self.on_drop(o) end
  map_out(self, o)
  if self.audit_key == o.id then self.audit_key = next(self.by_id, o.id) end
  if self.by_id[o.id] == o then self.by_id[o.id] = nil; self.buckets[bucket_of(o.id)][o.id] = nil; self.count = self.count - 1 end
  if o.h and self.by_h[o.h] == o then self.by_h[o.h] = nil end
  self.active[o.id] = nil
  self.still[o.id] = nil
  self.boxes[o.id] = nil
  if self.box_key == o.id then self.box_key = nil end
end
-- Containers. o.items = the contents all copies agree on, as far as this copy knows.
local function read_box(self, o)
  local text = o.h and self.w.box(o.h)
  if text then return Box.parse(text) end
end
local function box_changed(o, items) o.items, o.box = items, Box.sum(items) end
local function watch_box(self, o)
  local items, blanks = read_box(self, o)
  if items and blanks > 0 then self.w.set_box(o.h, items) end          -- older versions left blank items behind
  if items then self.boxes[o.id] = o; box_changed(o, items) end
end

-- A container made while playing has contents only after a moment.
function Core:watch(h)
  local o = self.by_h[h]
  if o and not o.items then watch_box(self, o) end
end

local function entry(o)
  return { id = o.id, key = o.key, class = o.class, epoch = o.epoch, rev = o.rev, owner = o.owner,
    box = o.box, sim = o.sim, pose = o.final and o.final.pose or o.cur or o.pose }
end
local function near(a, b, r) return a and b and Pose.dist2(a, b) <= r * r end
-- Can the local player be the one who changes what is in it? Some containers are not where they are used: world.box_at says where.
local function near_box(self, o)
  return near(self.player, o.h and self.w.box_at and self.w.box_at(o.h) or o.cur or o.pose, C.BOX_REACH)
end

---------------------------------------------------------------------------------------------------------------
-- The three states an object can be in on this copy

-- A pile that finds no rest here (it lies a hair differently than where it was sorted out) would be put back again and
-- again, and can be heard all the time. What keeps coming back is held still until somebody is about to touch it.
local function loosen(self, o)
  if not o.held_still then return end
  o.held_still, o.braced, o.around, o.quiet, o.loosed = nil, nil, nil, nil, self.now or 0; self.still[o.id] = nil
  if o.h then self.w.set_sim(o.h, o.sim) end
end
-- Takes its weight, so that it stays where it is. -> false where the game holds it by itself: what sleeps in a trash cart is fastened to
-- it. Without weight it would not be, and lie loose in the cart when that is pushed. Nor is a loaded cart held: without weight, what is
-- in it can be picked out of it one by one, and the game does not notice that it is gone.
local function bears(self, o)
  if o.bears == nil and self.w.bears then o.bears = self.w.bears(o.h) ~= nil end
  return o.bears and self.w.bears(o.h)
end
local function freeze(self, o)
  if self.w.settles and self.w.settles(o.h) or bears(self, o) then self.w.set_sim(o.h, o.sim); self.w.sleep(o.h); return false end
  o.held_still, self.still[o.id] = true, o
  self.w.set_sim(o.h, false)
  return true
end
local function hold_still(self, o, now)
  if not o.backs or o.backs == 0 or now - o.back_at > C.BACK_MS then o.backs, o.back_at = 0, now end
  o.backs = o.backs + 1
  if o.backs >= C.BACKS and o.sim and not o.held_still and o.h ~= self.looking then
    o.backs = 0
    freeze(self, o)
  end
end

local causes, carrier
-- Is somebody here about to touch what is held still, or does something that could hold it up or push it come or go?
-- (really = looking at it does not count)
local function touched(self, o, now, really)
  if not really and o.h == self.looking or self.w.held()[o.h] then return true end
  if self.player and self.walked and now - self.walked < C.CHAIN_MS and near(self.player, o.pose, C.TOUCH) then return true end
  for _, m in pairs(self.active) do
    if m ~= o and (m.grab or m.owner_grab) and near(m.cur or m.pose, o.pose, C.TOUCH_GRAB) then return true end
  end
  return false
end
-- Others are moving things right here: without weight until they are done (see hold_around).
local function hold_for_others(self, o)
  if freeze(self, o) then o.braced, o.around = self.now or 0, true end
end
local function others_busy(self, o)
  if not o.sim or not next(self.active) then return false end
  local mine, any = causes(self, o, self.now or 0)
  return any <= C.AROUND ^ 2 and any < mine
end
local function to_rest(self, o, pose)
  local w = self.w
  loosen(self, o)
  o.mode, o.pose, o.cur, o.track, o.final, o.grab, o.out, o.rise = "rest", pose, nil, nil, nil, false, nil, nil
  self.active[o.id] = nil
  map_in(self, o)
  if not o.h then return end
  w.set_pose(o.h, pose)
  w.follow(o.h, false)
  if others_busy(self, o) then return hold_for_others(self, o) end
  w.set_sim(o.h, o.sim)
  w.sleep(o.h)
end

local function to_mine(self, o, now, grab)
  loosen(self, o)
  if grab and o.calm then o.calm = nil; self.w.calm(o.h, false) end
  if o.mode == "follow" then self.w.follow(o.h, false, true); self.w.set_sim(o.h, o.sim) end
  o.mode, o.grab, o.track, o.final = "mine", grab or false, nil, nil
  o.cur = o.cur or o.pose
  o.mark, o.moved_at, o.out = o.cur, now, true
  o.spot, o.spot_at, o.place, o.place_at = o.cur, now, o.cur, now
  self.active[o.id] = o
end

local function to_follow(self, o, source)
  loosen(self, o)
  if o.mode ~= "follow" then
    if o.mode == "rest" then o.sim = self.w.sim(o.h) end
    if self.w.held()[o.h] then self.w.drop_held() end
    self.w.follow(o.h, true)
    o.mode, o.grab, o.around_at = "follow", false, nil
    o.cur = o.cur or self.w.pose(o.h) or o.pose
    o.track = nil
    self.active[o.id] = o
  end
  if o.source ~= source or not o.track then
    -- another computer's clock from here on: start a new track where the object is shown right now
    o.source, o.track, o.final, o.play = source, Pose.new_track(), nil, nil
  end
end

local function clock_of(self, source)
  local c = self.clocks[source]
  if not c then c = Pose.new_clock(); self.clocks[source] = c end
  return c
end

local function track_pose(self, o, t, pose, now)
  local tr = o.track
  if tr.n == 0 then
    local c = clock_of(self, o.source)
    -- what is on screen now belongs to the moment being shown now, so the first step blends from it
    local shown = now - (c.off or 0) - C.DELAY
    -- (never faster than about 15 m/s, however late the news is)
    local first = math.floor(math.min(shown, t - math.max(C.SEND_MS, math.sqrt(Pose.dist2(o.cur, pose)) / 1.5)))
    Pose.track_push(tr, first, o.cur)
    o.play = first
  end
  return Pose.track_push(tr, t, pose)
end

---------------------------------------------------------------------------------------------------------------
-- Host: authority over the list

local function host_all(self, data, except)
  for p in pairs(self.peers) do if p ~= except then self.tx(p, data, true) end end
end

local function host_set_owner(self, o, owner, grab)
  o.epoch = (o.epoch + 1) & 0xFFFF
  o.owner, o.owner_grab = owner, grab or false
  host_all(self, O.owner(o.id, o.epoch, owner, grab))
end

local function host_rest(self, o, pose, source, t, except)
  o.epoch = (o.epoch + 1) & 0xFFFF
  o.rev = (o.rev + 1) & 0xFFFFFFFF
  o.owner, o.owner_grab = 0, false
  host_all(self, O.rest(o.id, o.epoch, o.rev, source, t, o.sim, pose), except)
end

local function spawn_bytes(self, o)
  local data, contents = self.w.data(o.h)
  local e = entry(o)
  e.data, e.contents = data or "", contents
  return O.spawn(e)
end

local function host_register(self, h, d, pose, owner)
  local o = { id = self.next_id, h = h, class = d.class, key = d.key or "", epoch = 1, rev = 1, owner = owner or 0,
    sim = self.w.sim(h), pose = pose, mode = "rest" }
  self.next_id = self.next_id + 1
  add(self, o)
  watch_box(self, o)
  return o
end

-- Host: take in every object that exists when hosting starts.
function Core:begin_host(handles)
  for _, h in ipairs(handles) do
    local d = self.w.describe(h)
    if d then host_register(self, h, d, self.w.pose(h)) end
  end
  return self.count
end

-- Joiner: the world is loaded. Remember what is in it, then ask for the host's list. What the player picks up
-- before the list arrives is settled when it does.
function Core:begin_join(handles)
  self.early, self.early_gone, self.early_items = {}, {}, {}
  for _, h in ipairs(handles) do
    local d = self.w.describe(h)
    if d and d.key and d.key ~= "" then self.early[h] = d.key end
    local text = d and self.w.box(h)
    self.early_items[h] = text and Box.parse(text)
  end
  self.tx(nil, O.ready(), true)
end

local function host_remove(self, o, except)
  drop(self, o)
  host_all(self, O.remove(o.id), except)
end

-- How fast others last moved it, or nil when too little is known.
local function track_speed(o)
  if not o.track or o.track.n < 2 then return nil end
  local a, b = o.track[o.track.n - 1], o.track[o.track.n]
  local dt = (b.t - a.t) / 1000
  if dt > 0.005 and dt < 1 then return { (b.p[1] - a.p[1]) / dt, (b.p[2] - a.p[2]) / dt, (b.p[3] - a.p[3]) / dt } end
end

function Core:player_gone(id)
  self.peers[id] = nil
  self.clocks[id] = nil
  self.void[id], self.made[id] = nil, nil
  -- what that player had already let go of, but is still being shown on its way to its resting place
  local landing = {}
  for _, o in pairs(self.active) do if o.mode == "follow" and o.source == id and o.final then landing[#landing + 1] = o end end
  for _, o in ipairs(landing) do o.sim = o.final.sim; to_rest(self, o, o.final.pose) end
  if not self.host then return end
  local list = {}
  for _, o in pairs(self.by_id) do if o.owner == id then list[#list + 1] = o end end
  for _, o in ipairs(list) do
    -- the host carries on with whatever the player was moving, at the speed it last had
    local v = track_speed(o)
    host_set_owner(self, o, 0)
    to_mine(self, o, self.now or 0)
    if v and v[1] ^ 2 + v[2] ^ 2 + v[3] ^ 2 < 3000 ^ 2 then self.w.set_vel(o.h, v, { 0, 0, 0 }) end
  end
end

---------------------------------------------------------------------------------------------------------------
-- Taking an object over (this copy starts simulating it)

local function take(self, o, now, grab, load)
  if grab then o.grab_at = now end
  if self.host then
    if o.mode == "follow" then return false end
    if grab and (o.owner ~= self.me or not o.owner_grab) then host_set_owner(self, o, self.me, true) end
    if o.mode ~= "mine" then to_mine(self, o, now, grab) else o.grab = grab or o.grab end
    return true
  end
  o.await = (o.await or 0) + 1
  self.tx(nil, O.claim(o.id, o.epoch, grab, now, load), true)
  o.epoch, o.owner = (o.epoch + 1) & 0xFFFF, self.me
  if o.mode ~= "mine" then to_mine(self, o, now, grab) else o.grab = grab or o.grab end
  return true
end

-- Is the local player (or something the local player set in motion) the reason this object moved?
local function my_doing(self, o, pose, now)
  local p = self.player
  if near(p, o.pose, C.REACH) or near(p, pose, C.REACH) then return true end
  for _, m in pairs(self.active) do
    if m.mode == "mine" and now - m.moved_at < C.CHAIN_MS and near(m.cur, o.pose, C.CHAIN) then return true end
  end
  return false
end

-- What moves an object at rest? One heap has one owner at a time: next to something others are moving only our own hands and feet
-- count, not what they set in motion. Two copies that each move half of a heap never let it rest.
-- What others move is shown here without weight: it pushes and drops what touches it on this copy alone. What really becomes of
-- that is seen on the other copy.
-- -> squared distance to the nearest cause of ours, and to the nearest thing others have, however still
-- (what the local player looks at is about to be touched: the game lets nobody take hold of a thing without weight)
function causes(self, o, now, touched_only)
  if not touched_only and o.h and o.h == self.looking then return 0, 1e18 end
  local mine, any = 1e18, 1e18
  local on = carrier(self, o, o.pose)
  if on then if on.mode == "mine" then return 0, 1e18 end any = 0 end
  for _, m in pairs(self.active) do
    if m ~= o then
      local d = Pose.dist2(m.cur or m.pose, o.pose)
      if m.mode == "follow" then any = math.min(any, d)
      elseif m.grab then mine = math.min(mine, d) end
    end
  end
  local p = self.player
  if p and self.walked and now - self.walked < C.CHAIN_MS then mine = math.min(mine, Pose.dist2(p, o.pose)) end
  return mine, any
end
-- What others move has no weight here and does not give way: it would press what lies there into the table under it, and that
-- falls out below as soon as it is let go. So all of it is held still beforehand, until the other player is done there. What is
-- really pushed is pushed on the other copy, which says so.
local function hold_around(self, o, now)
  if o.around_at and now - o.around_at < C.AROUND_MS then return end
  o.around_at = now
  local p = o.cur or o.pose
  local x, y = math.floor(p[1] / C.AROUND), math.floor(p[2] / C.AROUND)
  for i = x - 1, x + 1 do for j = y - 1, y + 1 do
    for _, n in pairs(self.squares[i * 65536 + j] or {}) do
      if n.mode == "rest" and n.sim and n.h and not n.placing and near(p, n.pose, C.AROUND) then
        if n.held_still then if n.braced then n.braced, n.around = now, true end
        else
          local mine, any = causes(self, n, now)
          if any < mine then
            local pose = self.w.pose(n.h)                    -- it may be on its way already
            if pose and Pose.differs(pose, n.pose, C.FINE_CM, C.FINE_DEG) then self.w.set_pose(n.h, n.pose) end
            hold_for_others(self, n)
          end
        end
      end
    end
  end end
end
-- Things on the move that can carry others: a table on wheels, a crate without a lid. Looked up once per step.
local function carriers_step(self, now)
  local list = {}
  for _, m in pairs(self.active) do
    if m.h and m.size == nil then
      local b = self.w.size and self.w.size(m.h)
      m.size = b and b[4] >= C.CARRY_SIDE and b[5] >= C.CARRY_SIDE and b or false
    end
    if m.size and not m.final then
      list[#list + 1] = m
      local past = m.past
      if not past then past = {}; m.past = past end
      past[#past + 1] = { now, m.cur or m.pose }
      while past[2] and past[2][1] < now - 1000 do table.remove(past, 1) end
    end
  end
  self.carriers = list
end
local function aboard(m, at, p)
  local b = m.size
  local dx, dy, dz = p[1] - at[1], p[2] - at[2], p[3] - at[3]
  local reach = b[4] + b[5] + b[6] + math.abs(b[1]) + math.abs(b[2]) + math.abs(b[3]) + C.CARRY_OVER
  if dx * dx + dy * dy + dz * dz > reach * reach then return false end
  local v = Pose.seen_from(at, { dx, dy, dz })
  local z = v[3] - b[3]
  return math.abs(v[1] - b[1]) < b[4] and math.abs(v[2] - b[2]) < b[5] and z > -b[6] and z < b[6] + C.CARRY_OVER
end
-- What carries this one just now, if anything does. One that somebody here or elsewhere has in hand comes first.
function carrier(self, o, p)
  local best
  for _, m in ipairs(self.carriers or {}) do
    if m ~= o and (not o.size or o.size[4] * o.size[5] < m.size[4] * m.size[5]) and aboard(m, m.cur or m.pose, p) and (not best or m.grab) then best = m end
  end
  return best
end
local function speed_of(m)
  local past = m.past or {}
  local b = past[#past]
  for i = #past - 1, 1, -1 do
    local a = past[i]
    local dt = (b[1] - a[1]) / 1000
    if dt >= 0.08 then return { (b[2][1] - a[2][1]) / dt, (b[2][2] - a[2][2]) / dt, (b[2][3] - a[2][3]) / dt } end
  end
  return { 0, 0, 0 }
end

-- Lifts on their way. What is on one belongs to the copy that runs it (features/lifts.lua); the others wait for its word.
local function on_lift(self, o, pose)
  for _, l in ipairs(self.lifts or {}) do
    if o.h == l.h then return l end
    local p = pose or o.cur or o.pose
    if math.abs(p[1] - l.at[1]) < l.wide and math.abs(p[2] - l.at[2]) < l.wide and p[3] - l.at[3] > l.low and p[3] - l.at[3] < l.high then return l end
  end
end
local function board(self, now)
  self.lift_foreign = false
  local starts
  for _, l in ipairs(self.lifts or {}) do if l.moving and l.mine then starts = true end end
  if starts and not self.boarded then
    local list = {}
    for _, o in pairs(self.by_id) do if o.sim and o.mode == "rest" and o.h and not o.placing then local l = on_lift(self, o); if l and l.mine then list[#list + 1] = o end end end
    for _, o in ipairs(list) do take(self, o, now, false) end
  end
  self.boarded = starts
  if starts then for _, o in pairs(self.active) do if o.mode == "follow" and on_lift(self, o) then self.lift_foreign = true; break end end end
end
-- What others have put on what we move, and let go of: ours from now on.
local function take_load(self, now)
  if #self.carriers == 0 then return end
  local list = {}
  for _, o in pairs(self.active) do
    if o.mode == "follow" and not o.owner_grab and o.h and o.source ~= self.me and (not o.carry_at or now - o.carry_at >= C.CARRY_MS) then
      -- It is shown where it was a moment ago, on a table that was elsewhere then: compared with where the table was.
      local back = now - 2 * (self.half_rtt(o.source) + C.DELAY)
      for _, m in ipairs(self.carriers) do
        if m.mode == "mine" and m ~= o and now - m.moved_at < C.CHAIN_MS and not (o.size and o.size[4] * o.size[5] >= m.size[4] * m.size[5]) then
          local was = m.past[1][2]
          for _, e in ipairs(m.past) do if e[1] > back then break end was = e[2] end
          if aboard(m, was, o.cur) then list[#list + 1] = { o, m, was }; break end
        end
      end
    end
  end
  for _, e in ipairs(list) do
    local o, m, was = e[1], e[2], e[3]
    o.carry_at = now
    local p = Pose.moved_along(was, m.cur, o.cur)
    if self.host then host_set_owner(self, o, 0); to_mine(self, o, now) else take(self, o, now, false, true) end
    o.cur = p
    self.w.set_pose(o.h, p)
    self.w.set_vel(o.h, speed_of(m), { 0, 0, 0 })
  end
end
-- Things of two players in one heap: each copy holds still what lies beside the other's, both heaps hang on each other, and nothing of
-- it comes to rest with its weight on. So one of them moves all of it, the one with the lower number. What somebody has in hand stays
-- theirs, what still flies is left alone until it is down, and what lies on something on the move goes with that (take_load).
local function take_heap(self, now)
  local mine, list = nil, nil
  for _, m in pairs(self.active) do
    if m.mode == "mine" and not m.grab and not m.size then mine = mine or {}; mine[#mine + 1] = m end
  end
  if not mine then return end
  for _, o in pairs(self.active) do
    if o.mode == "follow" and not o.owner_grab and not o.final and not o.size and o.h and o.source and o.source > self.me
        and (not o.carry_at or now - o.carry_at >= C.CARRY_MS) then
      local v = track_speed(o)
      local on = carrier(self, o, o.cur or o.pose)
      if v and v[1] ^ 2 + v[2] ^ 2 + v[3] ^ 2 < C.HEAP_SPEED ^ 2 and not (on and on.mode == "follow") and not on_lift(self, o) then
        for _, m in ipairs(mine) do
          if near(m.cur, o.cur or o.pose, C.AROUND) then list = list or {}; list[#list + 1] = { o, v }; break end
        end
      end
    end
  end
  for _, e in ipairs(list or {}) do
    local o = e[1]
    o.carry_at = now
    if self.host then host_set_owner(self, o, 0); to_mine(self, o, now) else take(self, o, now, false, true) end
    self.w.set_vel(o.h, e[2], { 0, 0, 0 })
  end
end
local function displaced(self, o, pose, now)
  local lift = on_lift(self, o, pose)
  if lift then
    if lift.mine then o.cur = pose; take(self, o, now, false) end
    return
  end
  local mine, any = causes(self, o, now, true)
  local lost = any < C.BLAME ^ 2 and any < mine                       -- it leaned on something that others move
  if lost then
    self.stats.put_back = self.stats.put_back + 1
    to_rest(self, o, o.pose)
    -- held at once: put back again and again it would keep its neighbours moving, on this copy and through them on the others
    if o.sim and not o.held_still and o.h ~= self.looking and freeze(self, o) then o.braced = now end
  elseif o.sim and o.loosed and now - o.loosed < C.LOOSE_MS and mine > C.REACH ^ 2 then
    -- Let go on, it would drop through what it lies on. It stays as agreed until the local player touches something here.
    self.stats.put_back = self.stats.put_back + 1
    to_rest(self, o, o.pose)
    if o.h ~= self.looking then
      if o.held_still or freeze(self, o) then o.braced, o.around, o.quiet = nil, nil, true end
    end
  elseif o.rocked and now - o.rocked < C.ROCK_AGAIN and o.sim and not touched(self, o, now, true) then
    o.rocked = now
    self.stats.put_back = self.stats.put_back + 1
    to_rest(self, o, o.pose)
    -- Looked at it stays free, so that it can be taken, and is only put back whenever it stirs.
    if not o.held_still and o.h ~= self.looking then freeze(self, o) end
  elseif self.host then
    o.cur = pose
    to_mine(self, o, now)
  elseif my_doing(self, o, pose, now) then
    o.cur = pose
    take(self, o, now, false)
    self.stats.taken = self.stats.taken + 1
  else
    self.stats.put_back = self.stats.put_back + 1
    to_rest(self, o, o.pose)
    hold_still(self, o, now)
  end
end

local function settle(self, o, now)
  o.rocked = now - o.moved_at < C.STILL_MS and now or nil            -- it was still moving: stopped, not come to rest
  local pose = self.w.pose(o.h) or o.cur
  o.sim = self.w.sim(o.h)
  if self.host then
    to_rest(self, o, pose)
    host_rest(self, o, pose, 0, now)
  else
    self.tx(nil, O.release(o.id, now, o.sim, pose), true)
    o.owner = 0
    to_rest(self, o, pose)
  end
end

---------------------------------------------------------------------------------------------------------------
-- Objects appearing and disappearing on this copy

local check_near_boxes
local function put_away(self, key)                          -- did it go into a container next to the player?
  if key == "" then return false end
  for _, o in pairs(self.boxes) do
    if near_box(self, o) then
      for _, it in ipairs(read_box(self, o) or {}) do if it.key == key:lower() then return true end end
    end
  end
  return false
end
local function gone(self, h, now, turned)
  self.fresh[h], self.born[h], self.was[h], self.at[h] = nil, nil, nil, nil
  local t = self.tmp[h]
  if t then                                                  -- asked for an id, gone before the answer
    t.h, self.tmp[h] = nil, nil
    if t.key ~= "" then self.limbo[t.key:lower()] = t.tmp end
    return
  end
  local o = self.by_h[h]
  if not o then
    if not self.ready and self.early and self.early[h] then self.early_gone[self.early[h]] = true end
    return
  end
  if self.host then
    self.taken_keys[o.id], self.taken_by[o.id], self.taken_at[o.id] = o.key, self.me, now
    return host_remove(self, o)
  end
  local pose = o.cur or o.pose
  drop(self, o)
  if turned or o.mode == "mine" or near(self.player, pose, C.REACH) or self.w.owns(o.key) or put_away(self, o.key) then
    self.gone_ids = self.gone_ids or {}
    self.gone_ids[o.id] = o
    self.tx(nil, O.remove_req(o.id, now), true)
    self.belongings = true
  else
    self.tx(nil, O.ids(O.NEED, { o.id }), true)             -- not this player's doing: ask for it back
  end
end

-- Looks for changes the local game made to one container and passes them on.
local function check_box(self, o)
  local text = o.h and self.w.box(o.h)
  if text and text == o.box_text and o.items == o.box_items then return end      -- looked at before, nothing new
  local items = read_box(self, o)
  if not items then return end
  local out, into = Box.diff(o.items or {}, items)
  if #out == 0 and #into == 0 then o.box_text, o.box_items = text, o.items; return end
  if self.host then
    box_changed(o, items)
    host_all(self, O.box(o.id, 0, 0, {}, self.w.box(o.h)))
  elseif not self.player or near_box(self, o) then
    box_changed(o, items)
    self.box_no = self.box_no + 1
    o.pending = o.pending or {}
    o.pending[self.box_no] = true
    self.ops[self.box_no] = into
    self.belongings = true
    self.tx(nil, O.box_op(o.id, self.box_no, out, into), true)
  else
    -- Not this player's doing. Asked for now and then only: should the answer not put it right, this comes again with every answer.
    local now = self.now or 0
    if o.box_asked and now - o.box_asked < C.BOX_ASK_MS then return end
    o.box_asked = now
    self.stats.repaired = self.stats.repaired + 1
    self.tx(nil, O.box_req(o.id), true)
  end
end
function check_near_boxes(self)
  for _, o in pairs(self.boxes) do if near_box(self, o) then check_box(self, o) end end
end
local function boxes_step(self)
  self.frame = self.frame + 1
  if self.frame % 30 == 1 then
    self.near_boxes = {}
    for _, o in pairs(self.boxes) do if near_box(self, o) then self.near_boxes[#self.near_boxes + 1] = o end end
  end
  local n = #self.near_boxes
  if n > 0 then
    local o = self.near_boxes[self.frame % n + 1]
    if self.boxes[o.id] == o then check_box(self, o) end
  end
  if self.frame % C.BOX_FAR == 0 then
    local id, o = next(self.boxes, self.box_key)
    self.box_key = id
    if id then check_box(self, o) end
  end
end

local function appeared(self, h, now)
  local born, was = self.born[h], self.was[h]
  self.born[h], self.was[h] = nil, nil
  local d = self.w.describe(h)
  if not d then return end
  if d.fixed and not self.host then                          -- part of something that just came: the host names it
    local o = self.headless and self.headless[d.key]
    if o then self.headless[d.key] = nil; o.h = h; self.by_h[h] = o; to_rest(self, o, o.pose)
    else self.parts = self.parts or {}; self.parts[d.key] = h end
    return
  end
  local pose = self.w.pose(h)
  check_near_boxes(self)            -- if it came out of a container, that has to be told first
  if self.host then
    local o = host_register(self, h, d, pose)
    o.cur = pose
    if self.w.held()[h] then o.owner, o.owner_grab = self.me, true end
    host_all(self, spawn_bytes(self, o))
    to_mine(self, o, now, o.owner_grab)
  elseif not self.player or born or near(self.player, pose, C.SPAWN_REACH) or self.w.held()[h] then
    local t = { tmp = self.next_tmp, h = h, class = d.class, key = d.key or "" }
    self.next_tmp = self.next_tmp + 1
    self.tmp[h] = t
    self.tmp_by = self.tmp_by or {}
    self.tmp_by[t.tmp] = t
    local data, contents = self.w.data(h)
    t.items = contents and Box.parse(contents)
    self.belongings = true
    self.tx(nil, O.spawn_req({ tmp = t.tmp, prev = self.limbo[t.key:lower()] or was and was.tmp, was = was and was.id, sim = self.w.sim(h), pose = pose, class = d.class, data = data or "", contents = contents }), true)
  else
    self.w.destroy(h)                                       -- only the host's world makes things on its own
  end
end

-- Removes the local player's copy of an item that is somebody else's, wherever it is by now.
local function void_item(self, key)
  self.belongings = true
  for _, o in pairs(self.boxes) do                          -- put into a container in the meantime
    if o.pending and next(o.pending) and near_box(self, o) then
      local items = read_box(self, o)
      if items and Box.take(items, key:lower()) then self.w.set_box(o.h, items); box_changed(o, items); return end
    end
  end
  if self.w.untake(key) then self.stats.untaken = self.stats.untaken + 1; return end
  -- already thrown back into the world: that copy goes
  for h, t in pairs(self.tmp) do
    if t.key:lower() == key:lower() then self.tmp[h] = nil; t.h = nil; t.key = ""; self.w.destroy(h) end
  end
  for h in pairs(self.fresh) do
    local l = self.w.describe(h)
    if l and l.key and l.key:lower() == key:lower() then self.fresh[h] = nil; self.w.destroy(h) end
  end
end

-- What the local game made or removed since the last look. Also done before every message is handled, so that a
-- message is never judged against a world that has already moved on.
-- Whose doing a new thing is shows in where it is first seen: once the game has finished making it, it may have flown far.
local function ours(self, h)
  local pose = self.player and self.w.pose(h)
  if not pose then return false end
  if near(self.player, pose, C.SPAWN_REACH) then return true end
  for _, m in pairs(self.active) do if m.mode == "mine" and near(m.cur, pose, C.CHAIN) then return true end end      -- what we threw breaks
  return false
end
local function intake(self, now)
  local events = self.w.events()
  if #events > 0 then self.player = self.w.player() end
  local new = {}
  for _, e in ipairs(events) do
    if e.kind == "gone" then
      -- What appeared at the same moment in the same place is what it turned into. Every copy's game does that by itself:
      -- the host has to hear what it was before, or there is one of it from every copy.
      -- It may itself be so new that the host has not answered yet (tmp), or not even been asked (then: what that was made from).
      local o, turned = self.by_h[e.h], false
      local at = #new > 0 and not self.host and (o and (o.cur or o.pose) or self.at[e.h])
      if at then
        local was = o and { id = o.id } or self.tmp[e.h] and { tmp = self.tmp[e.h].tmp } or self.was[e.h]
        for _, n in ipairs(new) do
          if n.h ~= e.h and self.fresh[n.h] and near(n.pose, at, C.TURN_CM) then
            self.was[n.h] = was
            turned = turned or self.born[n.h] or false
          end
        end
      end
      gone(self, e.h, now, turned)
    elseif not self.by_h[e.h] then
      self.fresh[e.h] = 0; self.born[e.h] = ours(self, e.h) or nil
      local pose = self.w.pose(e.h)
      if pose and not self.host then new[#new + 1] = { h = e.h, pose = pose }; self.at[e.h] = pose end
    end
  end
end

---------------------------------------------------------------------------------------------------------------
-- Every frame

local function stream(self, now)
  if now - self.last_send < C.SEND_MS then return end
  self.last_send = now
  local list = {}
  local function flush()
    if #list == 0 then return end
    local data = O.states(self.host and 0 or self.me, now, list)
    if self.host then for p in pairs(self.peers) do self.tx(p, data, false) end else self.tx(nil, data, false) end
    list = {}
  end
  for _, o in pairs(self.active) do
    if o.mode == "mine" and o.out then
      o.out = false
      list[#list + 1] = { id = o.id, epoch = o.epoch, pose = o.cur }
      if #list == O.STATES_MAX then flush() end
    end
  end
  flush()
end

local function audit(self, now)
  for _ = 1, C.AUDIT do
    local id, o = next(self.by_id, self.audit_key)
    self.audit_key = id
    if not id then return end
    if o.mode == "rest" and not o.placing then
      local pose = o.h and self.w.pose(o.h)
      if not pose then
        self.stats.repaired = self.stats.repaired + 1
        if o.h then gone(self, o.h, now) end
        return
      elseif Pose.differs(pose, o.pose, C.EPS_CM, C.EPS_DEG) then displaced(self, o, pose, now)
      elseif Pose.differs(pose, o.pose, C.FINE_CM, C.FINE_DEG) then
        -- Crept a little. Undone only once it has stopped: it may be the start of a slow push.
        if o.crept and not Pose.differs(pose, o.crept[1], 0.001, 0.001) then
          if now - o.crept[2] > C.STILL_MS then o.crept = nil; to_rest(self, o, o.pose) end
        else o.crept = { pose, now } end
      end
    end
  end
end

local function digest_of(self, bucket)
  local n, sum = 0, 0
  for id, o in pairs(self.buckets[bucket]) do
    n = n + 1
    local x = (id * 0x9E3779B97F4A7C15) ~ (o.rev * 0xC2B2AE3D27D4EB4F) ~ ((o.box or 0) * 0x165667B19E3779F9)
    x = (x ~ (x >> 29)) * 0xBF58476D1CE4E5B9
    sum = sum + (x ~ (x >> 32))
  end
  return n, sum
end

-- The game stood still (it does while it saves): nothing happened in that time, so the short waits here did not run on either.
-- Otherwise everything that is held still around what others move would be let go at once.
local function after_pause(self, now)
  local gap = now - (self.last_update or now) - C.PAUSE_MS
  if gap <= 0 then return end
  for _, o in pairs(self.still) do if o.braced then o.braced = o.braced + gap end end
  for _, o in pairs(self.active) do
    if o.mode == "mine" then o.moved_at, o.spot_at, o.place_at = o.moved_at + gap, o.spot_at + gap, o.place_at + gap end
  end
  if self.walked then self.walked = self.walked + gap end
end

function Core:update(now)
  after_pause(self, now)
  self.dt = math.max(1, math.min(100, now - (self.last_update or now)))
  self.last_update, self.now = now, now
  local w = self.w
  self.player = w.player()
  if self.player and (not self.walk_from or Pose.dist2(self.walk_from, self.player) > 25) then
    if self.walk_from then self.walked = now end
    self.walk_from = self.player
  end
  local usable
  self.looking, usable = nil, nil
  if w.looked_at then self.looking, usable = w.looked_at() end
  intake(self, now)
  local moved = w.moved()
  if not self.ready then return end           -- a joiner that does not have the list yet leaves everything alone

  -- put a joined world in place, a slice per frame
  if self.place_i <= #self.place then
    local stop = math.min(#self.place, self.place_i + C.JOIN_SLICE - 1)
    for i = self.place_i, stop do
      local o = self.place[i]
      o.placing = nil
      if self.by_id[o.id] == o and o.mode == "rest" and o.h then to_rest(self, o, o.pose) end

    end
    self.place_i = stop + 1
    if self.place_i > #self.place then self.place, self.place_i = {}, 1 end
  end

  -- A container of ours that is still being announced: what comes out of it has to wait for that.
  local wait = false
  for _, t in pairs(self.tmp) do if t.items then wait = true end end
  if not self.host then
    for h in pairs(self.at) do
      if self.fresh[h] or self.tmp[h] then self.at[h] = w.pose(h) or self.at[h] else self.at[h] = nil end
    end
  end
  for h, n in pairs(self.fresh) do
    if wait and n >= C.SETTLE_FRAMES then goto next_fresh end
    if n >= C.SETTLE_FRAMES and (n > 120 or not w.unsettled(h)) then
      self.fresh[h] = nil
      appeared(self, h, now)
    else self.fresh[h] = n + 1 end
    ::next_fresh::
  end

  board(self, now)
  carriers_step(self, now)
  take_load(self, now)
  take_heap(self, now)
  local held = w.held()
  for h in pairs(held) do
    local o = self.by_h[h]
    if o then
      if o.mode == "follow" and w.may_take and w.may_take(h) then
        -- a vehicle still rolling on somebody's copy, with nobody on it: getting on is enough to have it
        if self.host then host_set_owner(self, o, self.me, true); to_mine(self, o, now, true) else take(self, o, now, true) end
      elseif o.mode == "follow" then w.drop_held()
      elseif not o.grab then take(self, o, now, true) end
    end
  end

  for _, m in ipairs(moved) do
    local o = self.by_h[m.h]
    if o and not o.placing then
      if o.mode == "mine" then
        o.cur, o.out = m.pose, true
        if Pose.differs(m.pose, o.mark, C.STILL_CM, C.STILL_DEG) then o.mark, o.moved_at = m.pose, now end
        if Pose.differs(m.pose, o.spot, C.ROCK_CM, C.ROCK_DEG) then o.spot, o.spot_at = m.pose, now end
        if Pose.dist2(m.pose, o.place) > C.ROCK_CM ^ 2 then o.place, o.place_at = m.pose, now end
      elseif o.mode == "rest" and Pose.differs(m.pose, o.pose, C.EPS_CM, C.EPS_DEG) then displaced(self, o, m.pose, now) end
    end
  end

  local done = {}
  for _, o in pairs(self.still) do
    local free
    if o.quiet then
      free = causes(self, o, now) <= C.REACH ^ 2
    elseif o.around then
      free = now - o.braced >= C.AROUND_REST
      if not free and (self.walked == now or o.h == self.looking) then local mine, any = causes(self, o, now); free = mine < any end
    elseif o.braced then free = now - o.braced >= C.BRACE_MS or o.h == self.looking or near(self.player, o.pose, C.REACH) and self.walked == now
    else free = touched(self, o, now) end
    free = free or bears(self, o)                                  -- something has been put into it since
    if free then loosen(self, o); w.sleep(o.h) end
  end
  -- The game asks a thing whether it can be taken when the eye falls on it, and keeps the answer until the eye leaves it. What had
  -- no weight at that moment said no: asked again as soon as it has.
  if self.looking and usable == false and now - (self.asked_at or -1e9) >= C.ASK_MS and w.sim(self.looking) then
    self.asked_at = now; w.look_again()
  end
  for _, o in pairs(self.active) do
    if o.mode == "mine" then
      if o.grab and (not o.woken or now - o.woken >= C.WAKE_MS) then o.woken = now; w.wake(o.h) end
      if o.grab and not held[o.h] then
        o.grab, o.moved_at, o.spot_at, o.place_at = false, now, now, now
        if not self.host then take(self, o, now, false) end      -- let go of: it may be somebody else's load now
        if self.host and o.owner == self.me then host_set_owner(self, o, 0) end
      end
      if not o.grab and (now - o.moved_at >= C.STILL_MS or now - o.spot_at >= C.ROCK_MS or now - o.place_at >= C.TUMBLE_MS) and not (self.lifts and self.lifts[1] and on_lift(self, o)) then done[#done + 1] = o end
    else
      hold_around(self, o, now)
      local c = clock_of(self, o.source)
      -- Play position in the track. When data runs out the object waits; when it comes again the object catches
      -- up a bit faster than real time instead of jumping.
      local want, newest = now - (c.off or 0) - C.DELAY, o.track.n > 0 and o.track[o.track.n].t or nil
      local at = want
      if o.play and want > o.play then at = math.min(want, o.play + math.max(1.5 * self.dt, 0.08 * (want - o.play))) end
      if newest and at > newest then at = newest end
      if newest then o.play = at end
      local pose, ended = Pose.track_at(o.track, at)
      -- on a lift: at the height it has over the platform there, not here, where the platform is a moment further on or behind
      local at_z = pose or o.cur
      local rise = self.lifts and self.lifts[1] and self.lifts.shift and o.h ~= self.lifts[1].h and self.lifts.shift(o.source, at_z[1], at_z[2], at_z[3]) or 0
      if pose and pose ~= o.cur or rise ~= (o.rise or 0) then
        o.cur, o.rise = at_z, rise
        w.set_pose(o.h, rise == 0 and at_z or { at_z[1], at_z[2], at_z[3] + rise, at_z[4], at_z[5], at_z[6] })
      end
      if o.final and (ended or o.track.n == 0) then done[#done + 1] = o end
    end
  end
  for _, o in ipairs(done) do
    if o.mode == "mine" then settle(self, o, now)
    else
      o.sim = o.final.sim
      to_rest(self, o, o.final.pose)
    end
  end

  stream(self, now)
  boxes_step(self)
  audit(self, now)
  if self.host and now - self.last_digest >= C.DIGEST_MS / C.BUCKETS then
    self.last_digest = now
    if next(self.peers) then
      local n, sum = digest_of(self, self.bucket)
      host_all(self, O.digest(self.bucket, n, sum))
    end
    self.bucket = (self.bucket + 1) % C.BUCKETS
  end
end

---------------------------------------------------------------------------------------------------------------
-- Messages. from = player id on the host, nil on a client.

local host_on, client_on = {}, {}

local function send_list(self, to, make, list)
  for i = 1, #list, C.LIST_CHUNK do
    local part = {}
    for j = i, math.min(#list, i + C.LIST_CHUNK - 1) do part[#part + 1] = list[j] end
    self.tx(to, make(part), true)
  end
end

host_on[O.READY] = function(self, from)
  local list = {}
  for _, o in pairs(self.by_id) do list[#list + 1] = entry(o) end
  send_list(self, from, O.manifest, list)
  self.tx(from, O.manifest_end(#list), true)
  self.peers[from] = true
end

host_on[O.NEED] = function(self, from, d)
  for _, id in ipairs(O.read_ids(d) or {}) do
    local o = self.by_id[id]
    if o then self.tx(from, spawn_bytes(self, o), true) else self.tx(from, O.remove(id), true) end
  end
end

host_on[O.BUCKET_REQ] = function(self, from, d)
  local b = O.read_bucket_req(d)
  if not b or b >= C.BUCKETS then return end
  local list = {}
  for id, o in pairs(self.by_id) do if bucket_of(id) == b then list[#list + 1] = entry(o) end end
  self.tx(from, O.bucket(b, list), true)
end

-- Keeps the estimate of a player's clock fresh while they touch nothing. t is the low 32 bits of their clock.
function Core:note_clock(id, t, now)
  local high = self.clock_high and self.clock_high[id] or 0
  Pose.clock_push(clock_of(self, id), high + t, now)
end

-- When a player did something, on the host's clock.
local function act_time(self, from, t, now)
  local c = clock_of(self, from)
  self.clock_high = self.clock_high or {}
  self.clock_high[from] = t & ~0xFFFFFFFF
  Pose.clock_push(c, t, now)
  return t + c.off - self.half_rtt(from)
end

host_on[O.CLAIM] = function(self, from, d, now)
  local m = O.read_claim(d)
  if not m then return end
  local o = self.by_id[m.id]
  if not o then self.tx(from, O.remove(m.id), true); return end
  local free = o.owner == 0 or o.owner == from
    or ((m.grab or m.load) and not o.owner_grab and o.owner ~= self.me)       -- a grab takes over what was only bumped
  local at = act_time(self, from, m.t, now)
  if not free and m.grab and o.owner_grab and o.grab_at and at < o.grab_at and now - o.grab_at < C.TIE_MS then
    free = true                                                -- both grabbed it, this one was first
    if o.owner == self.me then self.w.drop_held() end
  end
  if not free then
    self.stats.denied = self.stats.denied + 1
    self.tx(from, O.owner(o.id, o.epoch, o.owner, o.owner_grab, true), true)
    return
  end
  if o.mode == "rest" then o.cur = o.pose end
  if m.grab then o.grab_at = at end
  host_set_owner(self, o, from, m.grab)
  to_follow(self, o, from)
end

host_on[O.RELEASE] = function(self, from, d, now)
  local m = O.read_release(d)
  local o = m and self.by_id[m.id]
  if not o or o.owner ~= from then return end
  Pose.clock_push(clock_of(self, from), m.t, now)
  to_follow(self, o, from)
  o.sim = m.sim
  track_pose(self, o, m.t, m.pose, now)
  o.final = { pose = m.pose, sim = m.sim }
  o.pose = m.pose
  host_rest(self, o, m.pose, from, m.t)
end

host_on[O.STATES] = function(self, from, d, now)
  local m = O.read_states(d)
  if not m then return end
  Pose.clock_push(clock_of(self, from), m.t, now)
  local ok = {}
  for _, e in ipairs(m.list) do
    local o = self.by_id[e.id]
    if o and o.owner == from and o.epoch == e.epoch and o.mode == "follow" then
      track_pose(self, o, m.t, e.pose, now)
      ok[#ok + 1] = e
    end
  end
  if #ok == 0 then return end
  local relay = O.states(from, m.t, ok)
  for p in pairs(self.peers) do if p ~= from then self.tx(p, relay, false) end end
end

-- Is this key a second copy that player still has to give back?
local function is_void(self, from, key)
  key = key:lower()
  for _, k in pairs(self.void[from] or {}) do if k == key then return true end end
  return false
end

local function host_taken(self, o, by, at)
  self.taken_keys[o.id], self.taken_by[o.id], self.taken_at[o.id] = o.key, by, at
  local h = o.h
  host_remove(self, o, by)
  self.w.destroy(h)
end

-- Somebody already took this, but the request that just arrived was made earlier. Take it back if that is possible.
local function reverse_take(self, id, from, at, now)
  local by, when, key = self.taken_by[id], self.taken_at[id], self.taken_keys[id]
  if not by or by == from or not when or at >= when or now - when > C.TIE_MS or not key or key == "" then return false end
  for _, o in pairs(self.by_id) do if o.key:lower() == key:lower() then return false end end       -- back in the world
  if by == self.me then
    if not self.w.untake(key) then return false end
    self.stats.untaken = self.stats.untaken + 1
  else
    if not self.peers[by] then return false end
    self.void[by] = self.void[by] or {}
    self.void[by][id] = key:lower()
    self.tx(by, O.revoke(id, key), true)
  end
  self.taken_by[id], self.taken_at[id] = from, at
  return true
end

host_on[O.REMOVE_REQ] = function(self, from, d, now)
  local req = O.read_remove_req(d)
  local id = req and req.id
  local o = id and self.by_id[id]
  if not id then return end
  local ok = o and (o.owner == from or not o.owner_grab) or self.taken_by[id] == from
  local at = act_time(self, from, req.t, now)
  if not o and not ok then ok = reverse_take(self, id, from, at, now) end
  if ok and o and self.boxes[id] then check_box(self, o) end
  self.tx(from, O.remove_ack(id, ok, ok and o and self.boxes[id] and self.w.box(o.h) or ""), true)
  local key = o and o.key or self.taken_keys[id]
  if not ok and key and key ~= "" then
    -- That player now carries a second copy. Until they report it removed, anything they put into the world
    -- under this key is that copy and is refused.
    self.void[from] = self.void[from] or {}
    self.void[from][id] = key:lower()
  end
  if ok and o then host_taken(self, o, from, at)
  elseif o then self.tx(from, spawn_bytes(self, o), true) end      -- still exists: give the copy back
end

host_on[O.BOX_REQ] = function(self, from, d)
  local id = O.read_id(d)
  local o = id and self.boxes[id]
  if not o then return end
  check_box(self, o)
  self.tx(from, O.box(o.id, 0, 0, {}, self.w.box(o.h) or "()"), true)
end

host_on[O.BOX_OP] = function(self, from, d)
  local m = O.read_box_op(d)
  if not m then return end
  local o = self.boxes[m.id]
  if o then check_box(self, o) end                            -- what the host's own player did here came first
  local items = o and read_box(self, o)
  local denied = {}
  if items then
    for _, key in ipairs(m.out) do if not Box.take(items, key) then denied[#denied + 1] = key end end
    for _, it in ipairs(m.into) do
      local good = Box.parse("(x=(" .. it.text .. "))")
      if good and #good == 1 and not is_void(self, from, it.key) then items[#items + 1] = good[1] end
    end
    self.w.set_box(o.h, items)
    box_changed(o, items)
  else denied = m.out end                                     -- the whole container is gone
  if #denied > 0 then
    self.void[from] = self.void[from] or {}
    for i, key in ipairs(denied) do self.void[from]["box" .. m.no .. "." .. i] = key end
  end
  if not o then self.tx(from, O.box(m.id, from, m.no, denied, ""), true); return end      -- "" = gone
  self.tx(from, O.box(o.id, from, m.no, denied, self.w.box(o.h) or "()"), true)
  host_all(self, O.box(o.id, 0, 0, {}, self.w.box(o.h) or "()"), from)
end

host_on[O.UNTAKEN] = function(self, from, d)
  local id = O.read_id(d)
  if not id or not self.void[from] then return end
  if id < 0x80000000 then self.void[from][id] = nil; return end
  local prefix = "box" .. (id & 0x7FFFFFFF) .. "."            -- everything refused in that container change
  for k in pairs(self.void[from]) do if type(k) == "string" and k:sub(1, #prefix) == prefix then self.void[from][k] = nil end end
end

host_on[O.SPAWN_REQ] = function(self, from, d, now)
  local e = O.read_spawn_req(d)
  if not e then return end
  local made = self.made[from] or {}
  self.made[from] = made
  made[e.tmp] = 0
  if e.prev ~= 0 then
    -- the player took the earlier one back up before we answered; that one goes first, if it is still theirs
    local old = self.by_id[made[e.prev] or 0]
    if not old or (old.owner ~= from and old.owner_grab) then self.tx(from, O.spawn_ack(e.tmp, 0, 0), true); return end
    host_taken(self, old, from, now)
  end
  -- made from something that is still there, or that somebody else has already turned into something
  if e.was ~= 0 and (self.by_id[e.was] or self.taken_by[e.was] and self.taken_by[e.was] ~= from) then
    self.stats.doubles = (self.stats.doubles or 0) + 1
    self.tx(from, O.spawn_ack(e.tmp, 0, 0), true)
    return
  end
  local h = self.w.spawn(e.class, e.data, e.contents, e.pose)
  local desc = h and self.w.describe(h)
  if desc and desc.key then
    if is_void(self, from, desc.key) then desc = nil end
  end
  if not desc then
    if h then self.w.destroy(h) end
    self.log("refused a new object from player %s: %s", tostring(from), e.class)
    self.tx(from, O.spawn_ack(e.tmp, 0, 0), true)
    return
  end
  local o = host_register(self, h, desc, e.pose, from)
  made[e.tmp] = o.id
  o.sim, o.cur = e.sim, e.pose
  self.tx(from, O.spawn_ack(e.tmp, o.id, o.epoch), true)
  host_all(self, spawn_bytes(self, o), from)
  to_follow(self, o, from)
  o.sim = e.sim
end

-- Client -------------------------------------------------------------------------------------------------------

client_on[O.MANIFEST] = function(self, d)
  if self.ready then return end
  self.incoming = self.incoming or {}
  for _, e in ipairs(O.read_manifest(d) or {}) do self.incoming[#self.incoming + 1] = e end
end

local function client_add(self, e, h)
  local o = { id = e.id, h = h, class = e.class, key = e.key or "", epoch = e.epoch, rev = e.rev, owner = e.owner,
    sim = e.sim, pose = e.pose, mode = "rest" }
  add(self, o)
  return o
end

-- The complete list has arrived: pair it with the objects this copy loaded from the host's save.
client_on[O.MANIFEST_END] = function(self, d)
  if self.ready then return end
  local list = self.incoming or {}
  self.incoming = nil
  if O.read_manifest_end(d) ~= #list then self.log("object list incomplete, asking again"); self.tx(nil, O.ready(), true); return end
  local w = self.w
  local by_key, by_class = {}, {}
  for _, h in ipairs(w.list()) do
    local l = w.describe(h)
    if l then
      l.h, l.pose = h, w.pose(h)
      if l.key ~= "" then
        local k = l.class .. "|" .. l.key:lower()          -- the engine's names ignore case
        by_key[k] = by_key[k] or {}; table.insert(by_key[k], l)
      end
      by_class[l.class] = by_class[l.class] or {}; table.insert(by_class[l.class], l)
    end
  end
  local function closest(cands, pose, limit, keyless)
    local best, bd
    for _, l in ipairs(cands or {}) do
      if not l.used and l.pose and not (keyless and l.key ~= "") then
        local q = Pose.dist2(l.pose, pose)
        if (not limit or q <= limit * limit) and (not bd or q < bd) then best, bd = l, q end
      end
    end
    return best
  end
  local boxed                                                 -- keys of everything in containers here, if needed
  local function was_put_away(key)
    local early
    for k in pairs(self.early_gone or {}) do if k:lower() == key:lower() then early = true end end
    if not early then return false end
    if not boxed then
      boxed = {}
      for h in pairs(self.early_items or {}) do
        for _, it in ipairs(Box.parse(w.box(h) or "()") or {}) do boxed[it.key] = true end
      end
    end
    return boxed[key:lower()] == true
  end
  local left, need = {}, {}
  for _, e in ipairs(list) do
    local l = e.key ~= "" and closest(by_key[e.class .. "|" .. e.key:lower()], e.pose)
    if l then l.used = true; e.h = l.h else left[#left + 1] = e end
  end
  for _, e in ipairs(left) do
    local l = e.key == "" and closest(by_class[e.class], e.pose, 100, true)
    -- Some things get a new key every time the world is loaded: the same kind of thing in the same place is it.
    if not l and e.key ~= "" then
      l = closest(by_class[e.class], e.pose, 5)
      if l then w.set_key(l.h, e.key) end
    end
    if l then l.used = true; e.h = l.h
    elseif w.owns(e.key) or was_put_away(e.key) then         -- picked up here before the list arrived
      self.gone_ids = self.gone_ids or {}
      self.gone_ids[e.id] = e
      self.tx(nil, O.remove_req(e.id, self.now or 0), true)
    else need[#need + 1] = e.id end
  end
  for _, e in ipairs(list) do
    if e.h then
      local o = client_add(self, e, e.h)
      o.placing, o.listed_box = true, e.box
      self.place[#self.place + 1] = o
    end
  end
  local extra = 0
  for _, ls in pairs(by_class) do for _, l in ipairs(ls) do
    if l.used then self.fresh[l.h] = nil
    elseif not self.fresh[l.h] then extra = extra + 1; w.destroy(l.h) end     -- fresh ones were dropped here just now
  end end
  self.ready = true
  local listed = {}
  for _, e in ipairs(list) do listed[e.key:lower()] = true end
  for key in pairs(self.early_gone or {}) do if not listed[key:lower()] then void_item(self, key) end end
  -- Containers: first tell what the player changed in them since the world was loaded, then get what differs.
  for _, o in ipairs(self.place) do
    local items = self.early_items and self.early_items[o.h]
    if items then
      self.boxes[o.id] = o
      box_changed(o, items)
      check_box(self, o)
      if o.box ~= o.listed_box then self.tx(nil, O.box_req(o.id), true) end
    end
  end
  self.early, self.early_gone, self.early_items = nil, nil, nil
  for i = 1, #need, 1000 do self.tx(nil, O.ids(O.NEED, table.move(need, i, math.min(#need, i + 999), 1, {})), true) end
  self.log("objects: %d listed by the host, %d missing here, %d extra here", #list, #need, extra)
end

client_on[O.SPAWN] = function(self, d, now)
  local e = O.read_spawn(d)
  if not e then return end
  local o = self.by_id[e.id]
  if o then return end
  if self.gone_ids then self.gone_ids[e.id] = nil end
  local part = e.data and e.data:sub(1, 6) == "hinge/" and e.data
  local h = part and self.parts and self.parts[part] or self.w.spawn(e.class, e.data, e.contents, e.pose)
  if h and part and not self.w.pose(h) then h = nil end
  if not h and not part then self.log("could not create object %d (%s)", e.id, e.class) end
  local desc = h and self.w.describe(h)
  e.key = desc and desc.key or part or ""
  o = client_add(self, e, h)
  if part then
    if h then self.parts[part] = nil else self.headless = self.headless or {}; self.headless[part] = o end
  end
  if h then
    to_rest(self, o, e.pose)
    if e.contents ~= "" then                                  -- a container; the game may still be setting it up
      local items = Box.parse(e.contents)
      if items then self.boxes[o.id] = o; box_changed(o, items) end
    end
  end
end

client_on[O.SPAWN_ACK] = function(self, d, now)
  local m = O.read_spawn_ack(d)
  local t = m and self.tmp_by and self.tmp_by[m.tmp]
  if not t then return end
  self.tmp_by[m.tmp] = nil
  if self.limbo[t.key:lower()] == m.tmp then self.limbo[t.key:lower()] = nil end
  if t.h then self.tmp[t.h], self.at[t.h] = nil, nil end
  if m.id == 0 then
    self.log("the host refused a new object: %s", t.class)
    if t.h then self.w.destroy(t.h) elseif t.key ~= "" then self.w.untake(t.key) end
    return
  end
  if not t.h then
    self.gone_ids = self.gone_ids or {}
    self.gone_ids[m.id] = t
    self.tx(nil, O.remove_req(m.id, now), true)
    return
  end
  local pose = self.w.pose(t.h)
  local o = { id = m.id, h = t.h, class = t.class, key = t.key, epoch = m.epoch, rev = 1, owner = self.me, sim = self.w.sim(t.h),
    pose = pose, cur = pose, mode = "rest" }
  add(self, o)
  if t.items then                                             -- what was in it when it was announced; then what changed since
    self.boxes[o.id] = o
    box_changed(o, t.items)
    check_box(self, o)
  end
  to_mine(self, o, now, self.w.held()[t.h])
  if o.grab then o.await = 1; self.tx(nil, O.claim(o.id, o.epoch, true, now), true); o.epoch = (o.epoch + 1) & 0xFFFF end
end

client_on[O.REMOVE] = function(self, d)
  local id = O.read_id(d)
  local o = id and self.by_id[id]
  if not o then return end
  if o.h and self.w.held()[o.h] then self.w.drop_held() end
  if self.boxes[id] then check_box(self, o) end               -- we took something out just before it went
  drop(self, o)
  if o.h and not self.w.pose(o.h) then
    -- picked up here in this very frame, but somebody else had it first
    if o.key ~= "" and self.w.owns(o.key) then void_item(self, o.key) end
    return
  end
  if o.h then self.w.destroy(o.h) end
end

client_on[O.REMOVE_ACK] = function(self, d)
  local m = O.read_remove_ack(d)
  local o = m and self.gone_ids and self.gone_ids[m.id]
  if not o then return end
  self.gone_ids[m.id] = nil
  if m.ok and m.text ~= "" and o.items and o.key ~= "" then
    -- We took a container. Somebody else may have changed what is in it just before: bring ours up to date.
    local want = Box.parse(m.text)
    local out, into = Box.diff(o.items, want or o.items)
    if #out > 0 or #into > 0 then
      local mine, put = self.w.carried_box(o.key), nil
      if mine then put = function(items) self.w.set_carried_box(o.key, items) end
      else                                                    -- already put down again
        local function on_floor(h)
          local l = self.w.describe(h)
          if l and l.key:lower() == o.key:lower() then
            mine = Box.parse(self.w.box(h) or "()")
            put = function(items) self.w.set_box(h, items) end
          end
        end
        for h in pairs(self.tmp) do on_floor(h) end
        for h in pairs(self.fresh) do on_floor(h) end
        for _, b in pairs(self.boxes) do if b.h then on_floor(b.h) end end
      end
      if mine then
        local lost = {}
        for _, key in ipairs(out) do if not Box.take(mine, key) then lost[#lost + 1] = key end end
        for _, it in ipairs(into) do mine[#mine + 1] = it end
        put(mine)
        for _, key in ipairs(lost) do void_item(self, key) end
      end
    end
  end
  if m.ok or o.key == "" then return end
  void_item(self, o.key)
  self.tx(nil, O.untaken(m.id), true)
end

client_on[O.REVOKE] = function(self, d)
  local m = O.read_revoke(d)
  if not m then return end
  void_item(self, m.key)
  self.tx(nil, O.untaken(m.id), true)
end

client_on[O.OWNER] = function(self, d, now)
  local m = O.read_owner(d)
  local o = m and self.by_id[m.id]
  if not o then return end
  if o.owner == self.me and (o.await or 0) > 0 then
    -- the answer to a claim of ours, or a change that happened before the host saw our claim
    if m.owner == self.me then
      o.await = o.await - 1
      if o.await == 0 then o.epoch = m.epoch end
      return
    end
    if not m.answer then return end                           -- news from before the host saw our claim
    o.await = o.await - 1
    if o.await > 0 then return end                            -- a later claim of ours is still to be answered
    self.stats.denied = self.stats.denied + 1
  end
  o.epoch, o.owner, o.owner_grab = m.epoch, m.owner, m.grab
  if not o.h then return end
  o.placing = nil
  if m.owner == self.me then
    -- a late yes to a claim we had given up on: carry on with it, or it settles and goes back by itself
    if o.mode ~= "mine" then to_mine(self, o, now, self.w.held()[o.h]) end
    return
  end
  local source = m.owner == 1 and 0 or m.owner        -- the host's own player is simulated by the host
  if o.mode ~= "rest" or source ~= 0 then to_follow(self, o, source) end
end

client_on[O.STATES] = function(self, d, now)
  local m = O.read_states(d)
  if not m then return end
  Pose.clock_push(clock_of(self, m.source), m.t, now)
  for _, e in ipairs(m.list) do
    local o = self.by_id[e.id]
    if o and o.h and o.epoch == e.epoch and o.mode ~= "mine" then
      o.placing = nil
      to_follow(self, o, m.source)
      if not o.final then track_pose(self, o, m.t, e.pose, now) end
    end
  end
end

client_on[O.REST] = function(self, d, now)
  local m = O.read_rest(d)
  local o = m and self.by_id[m.id]
  if not o then return end
  o.rev = m.rev
  if o.owner == self.me and (o.await or 0) > 0 then return end        -- from before our claim
  o.epoch, o.owner = m.epoch, 0
  if not o.h then o.pose, o.sim = m.pose, m.sim; return end
  if o.mode == "rest" then
    o.sim = m.sim
    if m.source == self.me or not Pose.differs(o.pose, m.pose, 0.01, 0.01) then
      if Pose.differs(o.pose, m.pose, 0, 0) then to_rest(self, o, m.pose) else o.pose = m.pose end
      return
    end
  end
  o.placing = nil
  local source = m.source
  Pose.clock_push(clock_of(self, source), m.t, now)
  to_follow(self, o, source)
  o.pose = m.pose
  o.sim = m.sim
  track_pose(self, o, m.t, m.pose, now)
  o.final = { pose = m.pose, sim = m.sim }
end

client_on[O.BOX] = function(self, d)
  local m = O.read_box(d)
  if not m then return end
  local o = self.boxes[m.id]
  if m.by == self.me and #m.denied > 0 then
    self.stats.denied = self.stats.denied + 1
    for _, key in ipairs(m.denied) do void_item(self, key) end
    self.tx(nil, O.untaken(0x80000000 | m.no), true)
  end
  if m.by == self.me then
    if m.text == "" then
      -- Somebody else took the whole container away before our things got into it: they are on the floor.
      for _, it in ipairs(self.ops[m.no] or {}) do
        if not o or not o.h then
          local h = self.w.unpack_item(it.text)
          if h then self.fresh[h] = 0 end
        end
      end
    end
    self.ops[m.no] = nil
  end
  if not o or m.text == "" then return end
  if m.by == self.me and o.pending then o.pending[m.no] = nil end
  check_box(self, o)                                          -- changes made here since then go out first
  if o.pending and next(o.pending) then return end            -- the answer to those will bring the full state
  local items = Box.parse(m.text)
  if not items then return end
  local here = read_box(self, o)
  if not here or Box.sum(items) ~= Box.sum(here) then self.w.set_box(o.h, items) end
  box_changed(o, items)
end

client_on[O.DIGEST] = function(self, d)
  local m = O.read_digest(d)
  if not m or not self.ready then return end
  local n, sum = digest_of(self, m.bucket)
  -- objects on their way in or out make the lists differ for a moment; only a difference that stays is one
  self.bad = self.bad or {}
  if n == m.count and sum == m.sum then self.bad[m.bucket] = nil; return end
  self.bad[m.bucket] = (self.bad[m.bucket] or 0) + 1
  if self.bad[m.bucket] >= 2 then self.bad[m.bucket] = nil; self.tx(nil, O.bucket_req(m.bucket), true) end
end

client_on[O.BUCKET] = function(self, d, now)
  local m = O.read_bucket(d)
  if not m then return end
  local seen, need = {}, {}
  for _, e in ipairs(m.list) do
    seen[e.id] = true
    local o = self.by_id[e.id]
    if not o then
      if not (self.gone_ids and self.gone_ids[e.id]) then need[#need + 1] = e.id end
    elseif o.rev ~= e.rev and o.mode ~= "mine" then
      self.stats.repaired = self.stats.repaired + 1
      o.rev, o.epoch, o.owner, o.sim = e.rev, e.epoch, e.owner, e.sim
      if o.h then to_rest(self, o, e.pose) end
    end
    if o and self.boxes[e.id] and o.box ~= e.box and not (o.pending and next(o.pending)) then
      self.stats.repaired = self.stats.repaired + 1
      self.tx(nil, O.box_req(e.id), true)
    end
  end
  for id, o in pairs(self.by_id) do
    if bucket_of(id) == m.bucket and not seen[id] then
      self.stats.repaired = self.stats.repaired + 1
      drop(self, o)
      if o.h then self.w.destroy(o.h) end
    end
  end
  if #need > 0 then self.stats.repaired = self.stats.repaired + #need; self.tx(nil, O.ids(O.NEED, need), true) end
end

function Core:receive(from, data, now)
  self.now = now
  intake(self, now)
  local kind = data:byte(1)
  if self.host then
    local f = host_on[kind]
    if f then f(self, from, data, now) end
  else
    local f = client_on[kind]
    if f and (self.ready or kind == O.MANIFEST or kind == O.MANIFEST_END) then f(self, data, now) end
  end
end

-- Something outside gave the object a saved state, which sets up its physics anew: put that back in order.
function Core:after_load(o)
  if not o.h then return end
  if o.mode == "rest" then to_rest(self, o, o.pose)
  elseif o.mode == "follow" then self.w.set_sim(o.h, false) end
end

-- The session ends: give every object back to this copy's own physics.
function Core:stop()
  for _, o in pairs(self.active) do if o.mode == "follow" and o.h then self.w.follow(o.h, false); self.w.set_sim(o.h, o.sim) end end
  for _, o in pairs(self.still) do loosen(self, o) end
  self.active, self.by_id, self.by_h, self.still = {}, {}, {}, {}
end

return Core
