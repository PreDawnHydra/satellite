-- pull.lua: watches a pile; TAKE = n-th thing (by height) is grabbed here after 1.5 s, lifted, let go. The player floats there without a body: with one it would stand in the pile and push it.
local G=VotVMP.game local U=require("util") local c=VotVMP.session.objects.core local p,pc=G.local_player(),G.controller()
p.CharacterMovement:SetMovementMode(5,0) p:SetActorEnableCollision(false) p:K2_SetActorLocation({X=PX-(SIDE or 180),Y=PY,Z=PZ+60},false,{},true)
local L={} for id,o in pairs(c.by_id) do local q=o.cur or o.pose if o.h and o.sim and (q[1]-PX)^2+(q[2]-PY)^2+(q[3]-PZ)^2<380^2 then L[#L+1]={id=id,o=o,q=c.w.pose(o.h),d=0,z=0} end end
table.sort(L,function(a,b) return a.q[3]<b.q[3] end) local t0,held,a=U.now_ms(),nil,nil
if TAKE then local h=L[TAKE].o.h for _,x in ipairs(FindAllOf(L[TAKE].o.class:match("[^.]+$"))) do if VotVMPObj_FromAddress(x:GetAddress())==h then a=x end end end
DEV_LOOP(function() local t=U.now_ms()-t0 p.CharacterMovement.Velocity={X=0,Y=0,Z=0}
 if a then local e=p.Camera:K2_GetComponentLocation() local q=L[TAKE].q local x,y,z=q[1]-e.X,q[2]-e.Y,q[3]+math.max(0,math.min(120,(t-1500)*0.08))-e.Z
  pc:SetControlRotation({Pitch=math.deg(math.atan(z,math.sqrt(x*x+y*y))),Yaw=math.deg(math.atan(y,x)),Roll=0})
  if t>1500 and not held then held=true p:pickupObjectDirect(a,a.RootComponent) end if t>4000 and held==true then held=1 p["InpActEvt_use_K2Node_InputActionEvent_41"](p,{KeyName=FName("E")}) end end
 for _,x in ipairs(L) do local q=x.o.h and c.w.pose(x.o.h) if q then x.f=q x.d=math.max(x.d,math.sqrt((q[1]-x.q[1])^2+(q[2]-x.q[2])^2+(q[3]-x.q[3])^2)) x.z=math.min(x.z,q[3]-x.q[3]) end end
 if t>7500 then local f=io.open(U.mod_dir.."pull.txt","w") for _,x in ipairs(L) do f:write(string.format("%d %.1f %.1f %.1f %.1f %.1f %s\n",x.id,x.d,x.z,x.f[1],x.f[2],x.f[3],x.o.mode)) end f:close() p:K2_SetActorLocation({X=PX,Y=PY,Z=PZ+2500},false,{},true) return true end return false end)
