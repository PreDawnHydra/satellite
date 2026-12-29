-- Counts everything that appears from now on, and how often some of the game's own clock and event functions run.
VotVMPSpawn_Log(true)
SPAWNS, ORDER, CALLS = {}, {}, {}
local names = {} for i, n in ipairs({ "func_newMinute", "func_newHour", "createNewTask" }) do names[i] = VotVMP.game.gamemode().daynightCycle:GetClass():GetFullName():match("%S+$") .. ":" .. n end names[4] = VotVMP.game.gamemode().eventer:GetClass():GetFullName():match("%S+$") .. ":runEvent"
local nums = {}
for i, n in ipairs(names) do nums[i] = VotVMPGate_Add(n, "", ""); P(n, nums[i]) end
DEV_LOOP(function()
  for i, n in ipairs(nums) do if n ~= 0 then CALLS[i] = (CALLS[i] or 0) + VotVMPGate_Hits(n) end end
  for line in VotVMPSpawn_Take():gmatch("[^\n]+") do
    if not SPAWNS[line] then SPAWNS[line] = 0; ORDER[#ORDER + 1] = line end
    SPAWNS[line] = SPAWNS[line] + 1
  end
  return false end)
