local c=VotVMP.session.objects.core local q=LIFT_A.lift.ChildActor:K2_GetActorLocation()
local d={{-55,-130,50},{35,50,60},{35,50,170},{-60,60,50},{60,-140,50}} for i,v in ipairs(d) do local o=c.by_id[PICKED[i]]
 VotVMPObj_SetPose(o.h,q.X+v[1],q.Y+v[2],q.Z+v[3],0,0,0) VotVMPObj_Wake(o.h) end P('ids',table.concat(PICKED,' '))
