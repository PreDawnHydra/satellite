-- The state of every loose object (without running numbers) by shared number; compare two copies with diff.
local c, D = VotVMP.session.object_states.core, require("drift")
local out = {}
for _, f in ipairs(c.list) do local t = c.w.read(f.i); if t then out[#out + 1] = ("ST " .. f.name .. " " .. VotVMP.session.objects.core.by_id[tonumber(f.name)].class:match("[^%.]+$") .. " " .. (D.split(t))) end end
local f = io.open(require("util").mod_dir .. "states.out", "wb"); f:write(table.concat(out, "\n")); f:close(); P("written", #out)
