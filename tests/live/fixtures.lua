-- Every fixture's state on this copy, one line each; compare two copies with diff.
local c = VotVMP.session.fixtures.core
for _, f in ipairs(c.list) do P("FIX " .. f.name .. " " .. (c.w.read(f.i) or "GONE")) end
