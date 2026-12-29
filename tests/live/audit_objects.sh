#!/usr/bin/env bash
# audit_objects.sh <a> <b>     like audit.sh, for everything that is shared as an object: all values of each, and its lights, sounds and shapes
source "$(dirname "$0")/lib.sh"
for c in "$1" "$2"; do cat <<'L' | lua $c ${WAIT:-20} | tail -1
local f = io.open(require("util").mod_dir .. "audit.out", "wb"); local n, actors = 0, {}; local by = VotVMP.session.objects.core.by_h
for _, a in ipairs(FindAllOf("Actor") or {}) do if a:IsValid() then local o = by[VotVMPObj_FromAddress(a:GetAddress())]; if o then actors[a:GetAddress()] = { o = o, a = a, t = {} } end end end
for _, kind in ipairs{"StaticMeshComponent","PointLightComponent","SpotLightComponent","AudioComponent","ParticleSystemComponent"} do for _, c in ipairs(FindAllOf(kind) or {}) do if c:IsValid() then local w = c:GetOwner(); local e = w:IsValid() and actors[w:GetAddress()]
  if e then local r = c.RelativeRotation; e.t[#e.t + 1] = "part " .. c:GetFName():ToString():gsub("_%d+$", "") .. "=" .. tostring(c:IsVisible()) .. (kind == "AudioComponent" and (c:IsPlaying() and " plays" or " silent") or "") .. (kind == "StaticMeshComponent" and c:GetFName():ToString() ~= "StaticMesh" and string.format(" turned %.0f %.0f %.0f", r.Pitch, r.Yaw, r.Roll) or "") end end end end
for _, e in pairs(actors) do n = n + 1; f:write(e.o.class:match("[^%.]+$"), "\t", e.o.id, "\t", VotVMPValue_All(e.a:GetAddress()), "\31", table.concat(e.t, "\31"), "\n") end
f:close() P(n)
L
done
python3 -I <(sed -n "/^import sys,coll/,/^P\$/p" tests/live/audit.sh | sed "\$d") "$(bin "$1")/Mods/VotVMP/audit.out" "$(bin "$2")/Mods/VotVMP/audit.out"
