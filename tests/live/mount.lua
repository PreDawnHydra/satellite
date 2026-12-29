-- Gets on the nearest vehicle the way a player does: stands beside it, looks at it, presses use.
local a=nearest("ATV_C"); local l=a:K2_GetActorLocation(); put(l.X-10,l.Y-150,90,-20); local p=VotVMP.game.local_player(); local z,n=0,0
DEV_LOOP(function() n=n+1
 if n%20==5 then local c=VotVMP.game.camera_location(); local t={l.X-10+(z%5-2)*20,l.Y,l.Z-10+(z//5)*15}; local dx,dy,dz=t[1]-c.X,t[2]-c.Y,t[3]-c.Z; VotVMP.game.controller():SetControlRotation({Pitch=math.deg(math.atan(dz,math.sqrt(dx*dx+dy*dy))),Yaw=math.deg(math.atan(dy,dx)),Roll=0}) z=z+1 end
 if n%20==15 then key("InpActEvt_use_K2Node_InputActionEvent_42") end
 if n%20==18 then key("InpActEvt_use_K2Node_InputActionEvent_41") end
 if p.atv:IsValid() then P("riding after",z) return true end
 if n>500 then P("could not get on") return true end return false end)
