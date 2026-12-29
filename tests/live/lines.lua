-- Where a feature's Lua time goes: samples the running line every 50 instructions. FEATURE = its name.
local hits, all, n, f = {}, 0, 0; for _, x in ipairs(VotVMP.session.features) do if x.name == (FEATURE or "objects") then f = x end end
local real = f.on_update; f.on_update = function(...) debug.sethook(function() local i = debug.getinfo(2, "Sl"); local k = i.short_src:match("[^/\\]+$") .. ":" .. (i.currentline or 0); hits[k] = (hits[k] or 0) + 1; all = all + 1 end, "", 50); real(...); debug.sethook() end
DEV_LOOP(function() n = n + 1; if n < 300 then return false end f.on_update = real; local l = {}; for k, c in pairs(hits) do l[#l + 1] = { k, c } end table.sort(l, function(a, b) return a[2] > b[2] end)
  P("samples per frame", all // n); for i = 1, math.min(12, #l) do P(l[i][1], l[i][2] * 100 // all .. "%") end return true end)
