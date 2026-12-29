-- height of the other player's figure over the platform, on this copy
local lo,hi,n,sum=1e9,-1e9,0,0 local t0=os.clock() DEV_LOOP(function() local q=nil for id,p in pairs(require('puppets').list) do q=p end local a=LIFT_A local z=a.lift.ChildActor:K2_GetActorLocation().Z
 if q and q.actor and q.actor:IsValid() then local d=q.actor:K2_GetActorLocation().Z-z lo=math.min(lo,d) hi=math.max(hi,d) n=n+1 sum=sum+d end if os.clock()-t0>17 then P(string.format('figure over platform: %.1f to %.1f, mean %.1f, %d frames',lo,hi,sum/n,n)) return true end return false end)
