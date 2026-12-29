-- tools for lift tests
local G=VotVMP.game
LIFT_A=FindAllOf('cargoLift_C')[1]
function press() VotVMPValue_Call(LIFT_A:GetAddress(),'actionOptionIndex','action=NewEnumerator4\31') P('pressed') end
function lift_line() local a=LIFT_A local q=a.lift.ChildActor:K2_GetActorLocation() local c=VotVMP.session.objects.core
 local o=c.by_h[VotVMPObj_FromAddress(a.lift.ChildActor:GetAddress())]
 return string.format('z %.1f dir %s mov %s al %.3f at %.0f ign %s | platform %s owner %s %s', q.Z, a.dir and 'U' or 'D', a.moving and 1 or 0, a.alpha, a.attach.RelativeLocation.Z, a.ignoreCheck and 1 or 0, o and o.id or 'UNSHARED', o and o.owner or '-', o and o.mode or '-') end
function load_on() local c=VotVMP.session.objects.core local q=LIFT_A.lift.ChildActor:K2_GetActorLocation() local t={}
 for _,o in pairs(c.by_id) do local x,y,z=VotVMPObj_Pose(o.h or 0) if x and math.abs(x-q.X)<250 and math.abs(y-q.Y)<250 and z>q.Z-100 and z<q.Z+300 then t[#t+1]=string.format('%d %s %s/%d dz=%.1f xy=%.0f,%.0f sim=%s',o.id,o.class:match('[^%.]+$'),o.mode,o.owner,z-q.Z,x-q.X,y-q.Y,tostring((VotVMPObj_Phys(o.h)))) end end
 table.sort(t) return table.concat(t,'\n') end
-- the same things in every run: by class, the one with the lowest key (ids are given anew each time)
KEYS=KEYS or {}
function pick(cls,n) local l={} for _,o in pairs(VotVMP.session.objects.core.by_id) do if o.sim and o.class:match('[^%.]+$')==cls and o.pose and math.abs(o.pose[1]+2302)<3000 and math.abs(o.pose[2]-1452)<3000 then l[#l+1]=o end end
 table.sort(l,function(a,b) return a.key<b.key end) return l[n or 1] and l[n or 1].id end
if not PICKED then PICKED={pick('prop_mannequin_C'),pick('prop_container_oldCrate_C'),pick('prop_container_oldCrate_S_C'),pick('prop_bucket_C'),pick('prop_cannedFood_0_C'),pick('prop_ammobox_C')} end
