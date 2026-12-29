-- Test aid: makes a good connection behave like a bad one. Off unless dev.txt has lag=<ms>, jitter=<ms> or
-- loss=<percent>. Wraps VotVMPNet_Poll: messages are held back, the unreliable ones are sometimes dropped, and
-- the reliable ones keep their order per sender and channel.
local U = require("util")
local M = {}
function M.enable(lag, jitter, loss)
  local real, queue, last = VotVMPNet_Poll, {}, {}
  VotVMPNet_Poll = function()
    local now = U.now_ms()
    while true do
      local kind, peer, channel, data = real()
      if kind == 0 then break end
      if not (kind == 3 and channel == 1 and math.random() * 100 < loss) then
        local at = now + lag + math.random() * jitter
        if kind == 3 and channel == 1 then queue[#queue + 1] = { at, kind, peer, channel, data }
        else
          if kind == 3 and math.random() * 100 < loss then at = at + 2 * lag end     -- as if it had to be sent again
          at = math.max(at, last[peer] or 0); last[peer] = at
          queue[#queue + 1] = { at, kind, peer, channel, data }
        end
      end
    end
    local best
    for i, m in ipairs(queue) do if m[1] <= now and (not best or m[1] < queue[best][1]) then best = i end end
    if not best then return 0 end
    local m = table.remove(queue, best)
    return m[2], m[3], m[4], m[5]
  end
  -- the measured round trip has to show the pretended delay too
  local info = VotVMPNet_PeerInfo
  VotVMPNet_PeerInfo = function(peer) local ip, rtt = info(peer); return ip, rtt and rtt + 2 * lag end
  U.log("test aid: bad connection on (%d ms + up to %d ms, %d%% loss)", lag, jitter, loss)
end
return M
