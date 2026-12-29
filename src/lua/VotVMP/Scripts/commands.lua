-- Slash commands typed into chat, also reachable from the game console as "mp <command>".
local C = require("config")
local Chat = require("chat")
local S = require("session")
local M = {}

local help = {
  "/host [port]            host the current world (default port 7777)",
  "/join <address[:port]>  join a server",
  "/leave                  leave the game or stop hosting",
  "/name <name>            change your player name",
  "/players                list players",
}

function M.run(line)
  local cmd, arg = line:match("^/?(%S+)%s*(.-)%s*$")
  cmd = (cmd or ""):lower()
  if cmd == "host" then S.host(tonumber(arg))
  elseif cmd == "join" then
    if arg == "" then arg = C.get("last_server") end
    if arg == "" then Chat.add("Usage: /join <address[:port]>") else S.join(arg) end
  elseif cmd == "leave" then S.leave_saving(Chat.add)
  elseif cmd == "name" then
    if arg == "" then Chat.add("Player name: " .. C.get("name"))
    else C.set("name", arg:sub(1, 24)); Chat.add("Player name set to " .. C.get("name") .. ". Applies to the next session.") end
  elseif cmd == "players" then
    local names = S.player_names()
    Chat.add(#names == 0 and "Not connected to a game." or ("Players: " .. table.concat(names, ", ")))
  else
    for _, l in ipairs(help) do Chat.add(l) end
  end
end

-- Text entered in chat: a command if it starts with "/", otherwise a chat message.
function M.on_chat_submit(text)
  if text:sub(1, 1) == "/" then M.run(text) else S.send_chat(text) end
end

return M
