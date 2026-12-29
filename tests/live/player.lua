-- Puppeteer helpers for live tests: put(x,y,yaw,pitch), walk(dx,dy,frames), nearest(class), grab(actor), release()
local G = VotVMP.game
function put(x, y, yaw, pitch) local p = G.local_player(); local l = p:K2_GetActorLocation()
  p:K2_SetActorLocation({ X = x, Y = y, Z = Z or 275 }, false, {}, true); G.controller():SetControlRotation({ Pitch = pitch or -20, Yaw = yaw or 0, Roll = 0 }) end
function walk(dx, dy, frames) local n = 0
  DEV_LOOP(function() n = n + 1; if n > frames then return true end
    local p = G.local_player(); if p then p:AddMovementInput({ X = dx, Y = dy, Z = 0 }, 1.0, false) end return false end) end
function nearest(class) local l = G.local_player():K2_GetActorLocation(); local best, bd
  for _, a in ipairs(FindAllOf(class) or {}) do if a:IsValid() then local q = a:K2_GetActorLocation(); local d = (q.X - l.X) ^ 2 + (q.Y - l.Y) ^ 2
    if not bd or d < bd then best, bd = a, d end end end return best, bd and math.sqrt(bd) end
function obj(a) local c = VotVMP.session.objects.core; return c.by_h[VotVMPObj_FromAddress(a:GetAddress())] end
function look() local a = G.local_player().lookAtActor; return a:IsValid() and a:GetFName():ToString() or "nothing" end
function press_use() key("InpActEvt_use_K2Node_InputActionEvent_42") end          -- grab what is looked at
function grabbed() local a = G.local_player().grabbing_actor; return a:IsValid() and obj(a) and obj(a).id or nil end
-- Grab an object the way a player does: look at it until the game says so, press use. a = actor; then fn(id).
function take_hold(a, fn) local n, state = 0, "aim"
  DEV_LOOP(function() n = n + 1
    if state == "done" then return true end
    if state == "aim" then
      if n % 6 == 0 then aim(a) end
      if n > 10 and n % 6 == 5 and G.local_player().lookAtActor:GetAddress() == a:GetAddress() then press_use(); state, n = "wait", 0 end
      if n > 200 then P("could not look at it, saw", look()); state = "done" end
    elseif n > 8 then
      state = "done"; P("holding", grabbed()); if grabbed() and fn then fn(grabbed()) end
    end
    return false end) end
function actor_of(id) local h = VotVMP.session.objects.core.by_id[id].h
  for _, a in ipairs(FindAllOf(VotVMP.session.objects.core.by_id[id].class:match("[^%.]+$"))) do if VotVMPObj_FromAddress(a:GetAddress()) == h then return a end end end
function beside(id, dx, dy) local o = VotVMP.session.objects.core.by_id[id]; put((o.cur or o.pose)[1] + (dx or -100), (o.cur or o.pose)[2] + (dy or 0), 0, -30) end
function let_go() key("InpActEvt_use_K2Node_InputActionEvent_41") end
function collect(id) local r = {}; G.local_player():putObjectInventory2(actor_of(id), true, r); P("collected", id, tostring(r["return"])) end
function bag() local c = FindFirstOf("mainGamemode_C").playerContainer; local t = {}; for i = 1, #c.nameData do t[#t + 1] = c.nameData[i]:ToString() end; table.sort(t); return "[" .. table.concat(t, ",") .. "]" end
function grab_direct(a) G.local_player():pickupObjectDirect(a, a:K2_GetRootComponent()) end
function where(id) local o = VotVMP.session.objects.core.by_id[id]; if not o then return "none" end
  local x, y, z = VotVMPObj_Pose(o.h); return string.format("%s owner=%d %.1f %.1f %.1f", o.mode, o.owner, x, y, z) end
function aim(a) local c = G.camera_location(); local o, e = {}, {}
  local l = a:K2_GetActorLocation(); a:GetActorBounds(false, o, e, false); if o.X then l = o end
  local dx, dy, dz = l.X - c.X, l.Y - c.Y, l.Z - c.Z
  G.controller():SetControlRotation({ Pitch = math.deg(math.atan(dz, math.sqrt(dx * dx + dy * dy))), Yaw = math.deg(math.atan(dy, dx)), Roll = 0 }) end
function key(ev, name) local p = G.local_player(); p[ev](p, { KeyName = FName(name or "E") }) end
function after(frames, fn) local n = 0; DEV_LOOP(function() n = n + 1; if n == frames then local ok, e = pcall(fn); if not ok then P("ERR", e) end return true end return false end) end
function stow(id, box) local a, r = actor_of(id), {}; actor_of(box).propInventory:addObject(a, -1, r, {}); P("stowed", tostring(r["return"])); if r["return"] and a:IsValid() then a:K2_DestroyActor() end end
function inside(box) local n = {}; local c = actor_of(box); for i = 1, #c.nameData do n[#n + 1] = c.nameData[i]:ToString() end; table.sort(n); return "[" .. table.concat(n, ",") .. "]" end
function take_out(box, i) actor_of(box):extract(i) end
