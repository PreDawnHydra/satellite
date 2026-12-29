-- TAKE_AT (ms of the shared machine clock) and ID set before: grab or collect the object at exactly that moment.
local done = false
DEV_LOOP(function() if done then return true end
  if require("util").now_ms() >= TAKE_AT then done = true
    if HOW == "collect" then collect(ID) else press_use(); after(5, function() P("right after: holding", grabbed()) end) end end
  return false end)
