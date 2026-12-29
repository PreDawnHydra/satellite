-- Prints one line per shared object, sorted by id, and a summary. Compare the output of two copies with diff.
local c = VotVMP.session.objects.core
if not c then P("no object list") return end
local ids, modes = {}, {}
for id in pairs(c.by_id) do ids[#ids + 1] = id end
table.sort(ids)
for _, id in ipairs(ids) do
  local o = c.by_id[id]
  local x, y, z, a, b, r = VotVMPObj_Pose(o.h or 0)
  local sim, awake = VotVMPObj_Phys(o.h or 0)
  P(string.format("OBJ %d %s %s %s", id, o.class:match("[^%.]+$"), o.key:lower(),
    x and string.format("%.2f %.2f %.2f / %.3f %.3f %.3f sim=%s", x, y, z, a, b, r, tostring(sim)) or "MISSING"))
  modes[o.mode] = (modes[o.mode] or 0) + 1
end
local s = {}
for k, v in pairs(modes) do s[#s + 1] = k .. "=" .. v end
for k, v in pairs(c.stats) do s[#s + 1] = k .. "=" .. v end
table.sort(s)
P("SUM objects=" .. #ids .. " ready=" .. tostring(c.ready) .. " " .. table.concat(s, " "))
