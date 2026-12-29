-- Host: remembers where everything stands on first use, puts it all back on later uses.
local c = VotVMP.session.objects.core
if not ROOM then ROOM = {}; for id, o in pairs(c.by_id) do ROOM[id] = { table.unpack(o.pose) } end P("room remembered") return end
for id, p in pairs(ROOM) do local o = c.by_id[id]; if o and o.h then VotVMPObj_SetVel(o.h, 0, 0, 0, 0, 0, 0); VotVMPObj_SetPose(o.h, table.unpack(p)); VotVMPObj_Sleep(o.h) end end
P("room reset")
