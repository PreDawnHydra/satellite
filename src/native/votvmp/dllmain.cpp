// VotVMP native core. Loaded by UE4SS as a C++ mod (Mods/VotVMP/dlls/main.dll).
// It owns the network transport and exposes it to the mod's Lua scripts as VotVMPNet_* functions.
#include <Mod/CppUserModBase.hpp>
#include <DynamicOutput/DynamicOutput.hpp>
#include <LuaMadeSimple/LuaMadeSimple.hpp>

#include <chrono>
#include <filesystem>
#include <system_error>

#include "lz.hpp"
#include "net.hpp"
#include "objects.hpp"
#include "packs.hpp"
#include "voice.hpp"

// Declared here: windows.h and the engine's headers do not get along.
namespace win
{
    extern "C" __declspec(dllimport) void* __stdcall GetForegroundWindow();
    extern "C" __declspec(dllimport) unsigned long __stdcall GetWindowThreadProcessId(void*, unsigned long*);
    extern "C" __declspec(dllimport) unsigned long __stdcall GetCurrentProcessId();
    extern "C" __declspec(dllimport) short __stdcall GetAsyncKeyState(int);
    extern "C" __declspec(dllimport) int __stdcall GetSystemMetrics(int);
}

#define VOTVMP_NATIVE_VERSION 3

namespace { votvmp::Net g_net; }
void votvmp::net_quit() { g_net.close(); }

namespace
{
    using Lua = RC::LuaMadeSimple::Lua;

    int64_t now_ms()
    {
        using namespace std::chrono;
        return duration_cast<milliseconds>(steady_clock::now().time_since_epoch()).count();
    }

    void register_api(const Lua& lua)
    {
        lua.register_function("VotVMPNet_Version", [](const Lua& l) -> int {
            l.set_integer(VOTVMP_NATIVE_VERSION);
            return 1;
        });
        lua.register_function("VotVMPNet_TimeMs", [](const Lua& l) -> int {
            l.set_integer(now_ms());
            return 1;
        });
        // VotVMPNet_TimeUs() -> microseconds, for measuring what things cost
        lua.register_function("VotVMPNet_TimeUs", [](const Lua& l) -> int {
            l.set_integer(std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now().time_since_epoch()).count());
            return 1;
        });
        // VotVMPNet_Host(port, maxPeers) -> ok, err
        lua.register_function("VotVMPNet_Host", [](const Lua& l) -> int {
            auto port = static_cast<uint16_t>(l.get_integer());
            auto max_peers = static_cast<int>(l.get_integer());
            std::string err;
            bool ok = g_net.host(port, max_peers, err);
            l.set_bool(ok);
            l.set_string(err);
            return 2;
        });
        // VotVMPNet_Connect(address, port) -> ok, err
        lua.register_function("VotVMPNet_Connect", [](const Lua& l) -> int {
            std::string address{l.get_string()};
            auto port = static_cast<uint16_t>(l.get_integer());
            std::string err;
            bool ok = g_net.connect(address, port, err);
            l.set_bool(ok);
            l.set_string(err);
            return 2;
        });
        lua.register_function("VotVMPNet_Close", [](const Lua& l) -> int {
            g_net.close();
            return 0;
        });
        // VotVMPNet_Poll() -> kind, peer, channel, data   (kind 0 = nothing pending)
        lua.register_function("VotVMPNet_Poll", [](const Lua& l) -> int {
            votvmp::NetEvent ev;
            if (!g_net.poll(ev))
            {
                l.set_integer(0);
                return 1;
            }
            l.set_integer(static_cast<int>(ev.kind));
            l.set_integer(ev.peer);
            l.set_integer(ev.channel);
            l.set_string(ev.data.data(), ev.data.size());
            return 4;
        });
        // VotVMPNet_SendRaw(peer, channel, reliable, data, #data) -> ok   (peer < 0 = everyone)
        // The length is passed separately because LuaMadeSimple's get_string stops at the first NUL byte.
        // Lua code calls the VotVMPNet_Send wrapper defined in main.lua.
        lua.register_function("VotVMPNet_SendRaw", [](const Lua& l) -> int {
            auto peer = static_cast<int>(l.get_integer());
            auto channel = static_cast<int>(l.get_integer());
            bool reliable = l.get_bool();
            const char* ptr = l.get_string().data();
            auto len = static_cast<size_t>(l.get_integer());
            std::string data(ptr, len);
            l.set_bool(g_net.send(peer, channel, reliable, data));
            return 1;
        });
        // VotVMPData_Pack(data, #data) -> smaller      VotVMPData_Unpack(data, #data, size) -> data, or nothing if it is damaged
        lua.register_function("VotVMPData_Pack", [](const Lua& l) -> int {
            const char* ptr = l.get_string().data();
            const auto len = static_cast<size_t>(l.get_integer());
            const std::string out = lz::pack({ptr, len});
            l.set_string(out);
            return 1;
        });
        lua.register_function("VotVMPData_Unpack", [](const Lua& l) -> int {
            const char* ptr = l.get_string().data();
            const auto len = static_cast<size_t>(l.get_integer()), size = static_cast<size_t>(l.get_integer());
            if (size > (size_t{1} << 28)) return 0;
            const auto out = lz::unpack({ptr, len}, size);
            if (!out) return 0;
            l.set_string(*out);
            return 1;
        });
        lua.register_function("VotVMPNet_Kick", [](const Lua& l) -> int {
            g_net.kick(static_cast<int>(l.get_integer()));
            return 0;
        });
        // File helpers Lua's standard library lacks.
        // VotVMPFile_MakeDirs(path) -> ok        creates the folder and any missing parents
        // VotVMPInput_RightMouse() -> held down, while the game is the window in front. In menus the engine does not tell.
        lua.register_function("VotVMPInput_RightMouse", [](const Lua& l) -> int {
            unsigned long owner = 0; win::GetWindowThreadProcessId(win::GetForegroundWindow(), &owner);
            constexpr int SWAPPED = 23, LEFT = 1, RIGHT = 2;                // SM_SWAPBUTTON, VK_LBUTTON, VK_RBUTTON
            l.set_bool(owner == win::GetCurrentProcessId() && (win::GetAsyncKeyState(win::GetSystemMetrics(SWAPPED) ? LEFT : RIGHT) & 0x8000)); return 1;
        });
        lua.register_function("VotVMPFile_MakeDirs", [](const Lua& l) -> int {
            std::string path{l.get_string()};
            std::error_code ec;
            std::filesystem::create_directories(std::filesystem::u8path(path), ec);
            l.set_bool(!ec);
            return 1;
        });
        // VotVMPFile_Stamp(path) -> size, modifiedTicks   (nothing if the file does not exist)
        // Cheap way to notice that a file changed without reading it.
        lua.register_function("VotVMPFile_Stamp", [](const Lua& l) -> int {
            std::string path{l.get_string()};
            std::error_code ec;
            auto p = std::filesystem::u8path(path);
            auto size = std::filesystem::file_size(p, ec);
            if (ec) return 0;
            auto time = std::filesystem::last_write_time(p, ec);
            if (ec) return 0;
            l.set_integer(static_cast<int64_t>(size));
            l.set_integer(static_cast<int64_t>(time.time_since_epoch().count()));
            return 2;
        });
        // VotVMPNet_PeerInfo(peer) -> ip, rttMs   (nothing if unknown)
        lua.register_function("VotVMPNet_PeerInfo", [](const Lua& l) -> int {
            std::string ip;
            int rtt = 0;
            if (!g_net.peer_info(static_cast<int>(l.get_integer()), ip, rtt)) return 0;
            l.set_string(ip);
            l.set_integer(rtt);
            return 2;
        });
    }
}

class VotVMP : public RC::CppUserModBase
{
  public:
    VotVMP()
    {
        ModName = STR("VotVMP");
        ModVersion = STR("0.2.0");
        ModDescription = STR("Voices of the Void multiplayer");
        ModAuthors = STR("PreDawnHydra");
        RC::Output::send<RC::LogLevel::Normal>(STR("[VotVMP] native core loaded\n"));
    }

    ~VotVMP() override { g_net.close(); }

    auto on_unreal_init() -> void override { votvmp::objects_unreal_ready(); }

    auto on_lua_start(RC::StringViewType mod_name, Lua& lua, Lua& main_lua, Lua& async_lua, Lua* hook_lua) -> void override
    {
        if (mod_name != STR("VotVMP")) return;
        register_api(lua);
        votvmp::register_object_api(lua);
        votvmp::register_pack_api(lua);
        votvmp::register_voice_api(lua);
        RC::Output::send<RC::LogLevel::Normal>(STR("[VotVMP] network API registered for Lua\n"));
    }

    auto on_lua_stop(RC::StringViewType mod_name, Lua& lua, Lua& main_lua, Lua& async_lua, Lua* hook_lua) -> void override
    {
        if (mod_name != STR("VotVMP")) return;
        g_net.close();
        votvmp::voice_shutdown();
        votvmp::objects_shutdown();
    }
};

#define VOTVMP_API __declspec(dllexport)
extern "C"
{
    VOTVMP_API RC::CppUserModBase* start_mod() { return new VotVMP(); }
    VOTVMP_API void uninstall_mod(RC::CppUserModBase* mod) { delete mod; }
}
