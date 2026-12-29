-- Somebody playing with the keys, picture by picture, for walk_sim.cpp: "way <name>", then lines of
-- seconds, place x y, speed x y, turn of the body, look (degrees). The body turns as in the game (body_turn.lua).
package.path = arg[1] .. "/src/lua/VotVMP/Scripts/?.lua;" .. package.path
local T = require("body_turn")
if os.getenv("HIPS") then for i, v in ipairs({ 2, 3, 4 }) do T.HIPS[v][2] = tonumber((select(i, os.getenv("HIPS"):match("(%S+) (%S+) (%S+)")))) end end
local W, A, S, D, O = { 1, 0 }, { 0, -1 }, { -1, 0 }, { 0, 1 }, { 0, 0 }
local function plus(a, b) return { a[1] + b[1], a[2] + b[2] } end
-- keys and for how long, and how fast the mouse turns meanwhile (degrees a second)
local plans = {
  { "ahead", { W, 4, 0 } }, { "right", { D, 4, 0 } }, { "left", { A, 4, 0 } }, { "back", { S, 4, 0 } }, { "ahead right", { plus(W, D), 4, 0 } }, { "back right", { plus(S, D), 4, 0 } }, { "back left", { plus(S, A), 4, 0 } },
  { "left and right", { A, 0.7, 0 }, { D, 0.7, 0 }, { A, 0.5, 0 }, { D, 0.5, 0 }, { A, 0.3, 0 }, { D, 0.3, 0 }, { A, 0.7, 0 }, { D, 0.7, 0 } },
  { "ahead and back", { W, 0.8, 0 }, { S, 0.8, 0 }, { W, 0.5, 0 }, { S, 0.5, 0 }, { W, 0.3, 0 }, { S, 0.3, 0 }, { W, 0.8, 0 }, { S, 0.8, 0 } },
  { "round the keys", { W, 0.5, 0 }, { D, 0.5, 0 }, { S, 0.5, 0 }, { A, 0.5, 0 }, { W, 0.35, 0 }, { A, 0.35, 0 }, { S, 0.35, 0 }, { D, 0.35, 0 }, { plus(W, D), 0.4, 0 }, { plus(S, A), 0.4, 0 }, { plus(W, A), 0.4, 0 }, { plus(S, D), 0.4, 0 } },
  { "sharp turns with the mouse", { W, 0.8, 0 }, { W, 0.4, 300 }, { W, 0.8, 0 }, { W, 0.4, -450 }, { W, 0.8, 0 }, { D, 0.5, -250 }, { A, 0.5, 250 }, { S, 0.6, 300 }, { W, 0.6, 0 } },
  { "running, sharp turns", fast = 650, { W, 1, 0 }, { D, 0.6, 0 }, { S, 0.6, 0 }, { plus(S, A), 0.6, 0 }, { W, 0.6, 300 }, { A, 0.6, 0 }, { D, 0.6, 0 } },
  { "creeping", fast = 150, { W, 1.5, 0 }, { D, 1, 0 }, { S, 1, 0 }, { A, 1, 0 }, { plus(W, D), 1, 0 }, { O, 1, 0 } },
  { "short taps", { W, 0.15, 0 }, { O, 0.4, 0 }, { D, 0.15, 0 }, { O, 0.4, 0 }, { S, 0.2, 0 }, { O, 0.5, 0 }, { A, 0.2, 0 }, { O, 0.6, 0 }, { W, 0.3, 0 }, { O, 1, 0 } },
  { "standing, looking around", { O, 0.5, 0 }, { O, 0.5, 200 }, { O, 1.5, 0 }, { O, 0.3, -500 }, { O, 1.5, 0 }, { O, 2, 120 }, { O, 1, 0 } },
}
-- arg[2] = how many (arg[3] = which ones): instead of all that, somebody hammering on the keys: any keys at once or tapping them, from 2 to 20 hundredths of a second
-- each, now and then nothing or a longer walk, the mouse thrown about, creeping, walking and running, at 30 to 144 pictures a second
if arg[2] then
  local steady = {}
  for _, fast in ipairs({ 150, 400, 650 }) do for i = 1, 8 do local p = plans[i <= 7 and i or 1]; steady[#steady + 1] = { "steady " .. p[1] .. " " .. fast, fast = fast, { p[2][1], 3, 0 } } end end
  plans = steady
  math.randomseed(tonumber(arg[3]) or 20261226)
  local function some(a, b) return a + (b - a) * math.random() end
  for n = 1, tonumber(arg[2]) do
    local plan = { "mash " .. n, fast = ({ 400, 400, 650, 150 })[n % 4 + 1], dt = ({ 1 / 60, 1 / 144, 1 / 30 })[n % 3 + 1] }
    local turns = n % 2 == 0
    for _ = 1, 60 do
      local keys = { 0, 0 }; for _, k in ipairs({ W, A, S, D }) do if math.random() < 0.38 then keys = plus(keys, k) end end
      if n % 5 >= 3 and _ % 2 == 0 then keys = O end       -- tapping: nothing pressed between two keys
      plan[#plan + 1] = { keys, math.random() < 0.12 and some(0.3, 0.9) or some(0.02, 0.2), turns and math.random() < 0.3 and some(-500, 500) or 0 }
    end
    plans[#plans + 1] = plan
  end
end
for _, plan in ipairs(plans) do
  local DT = plan.dt or 1 / 60
  print("way " .. plan[1])
  local look, x, y, vx, vy = 0, 0, 0, 0, 0
  local body = T.new(0)
  for k = 2, #plan do local keys, long, mouse = plan[k][1], plan[k][2], plan[k][3]
    for _ = 1, math.floor(long / DT + 0.5) do
      look = T.wrap(look + mouse * DT)
      local a, l = math.rad(look), math.max(1e-6, math.sqrt(keys[1] ^ 2 + keys[2] ^ 2))
      local go = l > 0.1 and (tonumber(os.getenv("FAST")) or plan.fast or 400) or 0
      local wx, wy = (math.cos(a) * keys[1] - math.sin(a) * keys[2]) / l * go, (math.sin(a) * keys[1] + math.cos(a) * keys[2]) / l * go
      -- the game takes about a tenth of a second to any speed
      local dx, dy = wx - vx, wy - vy; local d = math.sqrt(dx * dx + dy * dy); local most = 4500 * DT
      if d > most then dx, dy = dx / d * most, dy / d * most end
      vx, vy = vx + dx, vy + dy; x, y = x + vx * DT, y + vy * DT
      print(string.format("%.5f %.2f %.2f %.1f %.1f %.2f %.2f", DT, x, y, vx, vy, T.update(body, look, vx, vy, DT * 1000), look))
    end
  end
end
