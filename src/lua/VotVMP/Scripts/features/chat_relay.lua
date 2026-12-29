-- Feature: text chat. Players send lines to the host, which cleans them and passes them to everyone.
local P = require("proto")
local Chat = require("chat")

return function(S)
  S.add_feature({
    name = "chat",
    messages = {
      [P.CHAT] = {
        host = function(_, player, data)
          local _, text = string.unpack("<Bs2", data)
          text = text:gsub("[%c]", " "):sub(1, 300)
          S.broadcast(P.chat_down(player.id, text))
          Chat.add(player.name .. ": " .. text)
        end,
        client = function(data)
          local _, id, text = string.unpack("<BBs2", data)
          Chat.add((S.players[id] and S.players[id].name or "?") .. ": " .. text)
        end,
      },
    },
  })

  function S.send_chat(text)
    if not S.joined then Chat.add("Not connected to a game."); return end
    if S.mode == "host" then
      S.broadcast(P.chat_down(1, text))
      Chat.add(S.players[1].name .. ": " .. text)
    else
      S.send_host(P.chat_up(text))
    end
  end
end
