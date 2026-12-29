-- Every global name the mod uses has to exist: Lua's own, UE4SS's, or one the native part registers. A local function used
-- above the line that makes it is a global there, and nil: the Join button of 0.10.1 did nothing because of that.
local ROOT = arg[1]
local luac = ROOT .. "/tools/lua/luac"
local known = {}
for name in pairs(_G) do known[name] = true end
known.arg = nil
for name in ("FindAllOf FindFirstOf FName FText Key LoadAsset LoopInGameThreadAfterFrames RegisterConsoleCommandHandler RegisterKeyBind StaticConstructObject StaticFindObject"):gmatch("%S+") do known[name] = true end
-- made by the mod itself, on purpose
local made = { VotVMP = "main.lua", VotVMPNet_Send = "main.lua", DEV_LOOP = "dev.lua", P = "dev.lua", VotVMPNet_Poll = "bad_net.lua", VotVMPNet_PeerInfo = "bad_net.lua" }
for name in pairs(made) do known[name] = true end
local natives = 0
local cpp = io.popen(string.format("cat '%s'/src/native/votvmp/*.cpp '%s'/src/native/votvmp/*.hpp", ROOT, ROOT))
for name in cpp:read("a"):gmatch('"(VotVMP%w*_%w+)"') do known[name] = true; natives = natives + 1 end
cpp:close()
assert(natives > 50, "the native names were not found")

-- -> { { name, "GET" or "SET", line } }
local function globals_of(path)
  local p = io.popen(string.format("'%s' -l -l -p '%s' 2>&1", luac, path))
  local text, list = p:read("a"), {}
  assert(p:close(), text:sub(1, 300))
  for line, what, name in text:gmatch('%[(%-?%d+)%]%s+([GS]ET)TABUP[^\n]-_ENV "([^"\n]+)"') do list[#list + 1] = { name, what, line } end
  return list
end
local function wrong(path)
  local bad = {}
  for _, g in ipairs(globals_of(path)) do
    local file = path:match("[^/]+$")
    if not known[g[1]] then bad[#bad + 1] = string.format("%s:%s %s is not defined", file, g[3], g[1])
    elseif g[2] == "SET" and made[g[1]] ~= file then bad[#bad + 1] = string.format("%s:%s %s is made global", file, g[3], g[1]) end
  end
  return bad
end

-- the test itself has to notice the fault it is for
local probe = os.tmpname()
local f = io.open(probe, "w"); f:write("local function build() return later end\nlocal function later() end\nreturn build, later\n"); f:close()
local caught = wrong(probe); os.remove(probe)
assert(#caught == 1 and caught[1]:find("later is not defined"), "a function used above its definition was not noticed")

local files, failed, seen = io.popen(string.format("find '%s/src/lua' -name '*.lua'", ROOT)), 0, 0
for path in files:lines() do
  seen = seen + 1
  for _, b in ipairs(wrong(path)) do failed = failed + 1; print("FAIL  " .. b) end
end
assert(seen > 40, "the mod's files were not found")
print(string.format("%d files looked through, %d failed", seen, failed))
os.exit(failed == 0 and 0 or 1)
