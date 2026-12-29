# Helpers for dying: source tests/live/lib.sh first.
#   life <copies...>      one line each: dead list, lying, health, bag, watching, banner
#   gather <copy> <n>     puts the n nearest loose things in the player's inventory
#   setclock <hour>       host: moves the clock on to the next time it is <hour> o'clock
#   kill_player <copy>
life() { for c in "$@"; do echo -n "$c: "; { cat tests/live/player.lua; cat <<'L'
local G = VotVMP.game; local L = VotVMP.session.life; local p = G.local_player(); local d = {}
for id in pairs(L.dead) do d[#d+1] = id end table.sort(d)
if not p then P("map", G.map_name(), "session", tostring(VotVMP.session.mode)) return end
local ss = G.gamemode().saveSlot; local a = p:K2_GetActorLocation(); local c = G.camera_location(); local clk = G.clock_read()
local pups = {} for id, q in pairs(require("puppets").list) do pups[#pups+1] = id .. ":" .. (q.lying and "lying" or "up") .. (q.pos and string.format("@%.0f,%.0f", q.pos.x, q.pos.y) or "") end
P(string.format("dead={%s} down=%s rag=%s real=%s inv=%s hp=%.0f food=%.0f bag=%d at=%.0f,%.0f,%.0f cam=%.0f,%.0f,%.0f watch=%s day=%d %.2fh pups=%s | %s", table.concat(d, ","), tostring(L.is_down()), tostring(p.isRagdoll), tostring(p.dead), tostring(p.startInvinc), ss.health, ss.food,
  #G.gamemode().playerContainer.nameData, a.X, a.Y, a.Z, c.X, c.Y, c.Z, tostring(L.watching()), clk.day_number, clk.day / clk.max * 24, table.concat(pups, " "), tostring(require("banner").text()):gsub("\n", " / ")))
L
} | lua $c 1 | grep -v "^OK"; done; }
gather() { { cat tests/live/player.lua; echo "N=$2"; cat <<'L'
local G = VotVMP.game; local l = G.local_player():K2_GetActorLocation(); local t = {}
for _, o in pairs(VotVMP.session.objects.core.by_id) do if o.h and o.mode == "rest" and not o.class:find("container") then local p = o.pose; t[#t+1] = { o.id, (p[1]-l.X)^2 + (p[2]-l.Y)^2 } end end
table.sort(t, function(a, b) return a[2] < b[2] end)
for i = 1, math.min(N, #t) do local r = {}; local a = actor_of(t[i][1]); if a then G.local_player():putObjectInventory2(a, true, r) end end
P("bag", #G.gamemode().playerContainer.nameData)
L
} | lua $1 3 | grep -v "^OK"; }
setclock() { { echo "H=$1"; cat <<'L'
local G = VotVMP.game; local gm = G.gamemode(); local c = gm.daynightCycle; local want = H / 24 * c.MaxTime
if want <= c.Day then gm.saveSlot.savedtime.Z = gm.saveSlot.savedtime.Z + 1 end
c.Day = want; P("clock", gm.saveSlot.savedtime.Z, H)
L
} | lua main 1 | grep -v "^OK"; }
kill_player() { echo 'VotVMP.game.local_player():kill()' | lua $1 0 >/dev/null; }
