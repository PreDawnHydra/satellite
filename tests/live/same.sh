#!/usr/bin/env bash
# same.sh <a> <b> <class> [nth]     what differs between two copies in one thing: all its values, lights, sounds and shapes
source "$(dirname "$0")/lib.sh"; T=$(mktemp -d)
for c in "$1" "$2"; do cat <<L | lua "$c" 3 > "$T/$c"
local n=0 for _,a in ipairs(FindAllOf("$3") or {}) do if a:IsValid() then n=n+1 if n==${4:-1} then
 for k in (VotVMPValue_All(a:GetAddress()).."\31"):gmatch("([^\31]*)\31") do P(k) end
 for _,kind in ipairs{"StaticMeshComponent","SkeletalMeshComponent","PointLightComponent","SpotLightComponent","AudioComponent","ParticleSystemComponent","BoxComponent"} do for _,c in ipairs(FindAllOf(kind) or {}) do if c:IsValid() and c:GetOwner():IsValid() and c:GetOwner():GetAddress()==a:GetAddress() then
  local l,r=c.RelativeLocation,c.RelativeRotation P("part "..c:GetFName():ToString(),"visible",c:IsVisible(),kind=="AudioComponent" and "plays "..tostring(c:IsPlaying()) or "",string.format("%.0f %.0f %.0f / %.0f %.0f %.0f",l.X,l.Y,l.Z,r.Pitch,r.Yaw,r.Roll),kind:find("Light") and string.format("%.1f",c.Intensity) or "") end end end end end end
L
done
diff <(sort "$T/$1") <(sort "$T/$2") && echo "the same"; rm -rf "$T"
