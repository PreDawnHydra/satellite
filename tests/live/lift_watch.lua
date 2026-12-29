WATCH=PICKED
function sample(secs) local t0,next_,flips,dir,last=os.clock(),0,0,LIFT_A.dir,nil local frames=0
 DEV_LOOP(function() frames=frames+1 local a=LIFT_A local t=os.clock()-t0
  if a.dir~=dir then flips=flips+1 dir=a.dir end
  if t>=next_ then next_=next_+1 local q=a.lift.ChildActor:K2_GetActorLocation() local s={}
   for _,id in ipairs(WATCH) do local o=VotVMP.session.objects.core.by_id[id] local x,y,z if o and o.h then x,y,z=VotVMPObj_Pose(o.h) end s[#s+1]=x and string.format('%s%d %.0f/%.0f',o.mode:sub(1,1),o.owner,z-q.Z,math.sqrt((x-q.X)^2+(y-q.Y)^2)) or 'GONE' end
   P(string.format('%4.1f z%.0f att%.0f %s%s al%.2f f%s | %s',t,q.Z,a.attach.RelativeLocation.Z+6269,a.dir and 'U' or 'D',a.moving and '*' or ' ',a.alpha,tostring(VotVMP.session.objects.core.lift_foreign),table.concat(s,'  '))) end
  if t>secs then P('dir changes',flips,'frames/s',math.floor(frames/t)) return true end return false end) end
