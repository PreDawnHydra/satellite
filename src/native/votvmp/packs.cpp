#include "packs.hpp"

#include <array>
#include <cstdint>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <string>
#include <vector>

#define WIN32_LEAN_AND_MEAN
#include <windows.h>

using Lua = RC::LuaMadeSimple::Lua;
namespace fs = std::filesystem;

namespace
{
    std::wstring wide(std::string_view s)
    {
        int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
        std::wstring out(static_cast<size_t>(n), L'\0');
        MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), out.data(), n);
        return out;
    }
    std::string utf8(const std::wstring& w)
    {
        int n = WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), nullptr, 0, nullptr, nullptr);
        std::string out(static_cast<size_t>(n), '\0');
        WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), out.data(), n, nullptr, nullptr);
        return out;
    }

    // ---- SHA-256 ----------------------------------------------------------------------------------------------
    struct Sha
    {
        std::array<uint32_t, 8> h{0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19};
        std::array<uint8_t, 64> block{};
        size_t have = 0;
        uint64_t all = 0;
        static uint32_t r(uint32_t x, int n) { return (x >> n) | (x << (32 - n)); }
        void crunch(const uint8_t* p)
        {
            static const uint32_t k[64] = {
                0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74,
                0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d,
                0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e,
                0x92722c85, 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070, 0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5,
                0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2};
            uint32_t w[64];
            for (int i = 0; i < 16; ++i) w[i] = uint32_t(p[4 * i]) << 24 | uint32_t(p[4 * i + 1]) << 16 | uint32_t(p[4 * i + 2]) << 8 | p[4 * i + 3];
            for (int i = 16; i < 64; ++i)
                w[i] = w[i - 16] + (r(w[i - 15], 7) ^ r(w[i - 15], 18) ^ (w[i - 15] >> 3)) + w[i - 7] + (r(w[i - 2], 17) ^ r(w[i - 2], 19) ^ (w[i - 2] >> 10));
            auto v = h;
            for (int i = 0; i < 64; ++i)
            {
                uint32_t a = v[7] + (r(v[4], 6) ^ r(v[4], 11) ^ r(v[4], 25)) + ((v[4] & v[5]) ^ (~v[4] & v[6])) + k[i] + w[i];
                uint32_t b = (r(v[0], 2) ^ r(v[0], 13) ^ r(v[0], 22)) + ((v[0] & v[1]) ^ (v[0] & v[2]) ^ (v[1] & v[2]));
                v = {a + b, v[0], v[1], v[2], v[3] + a, v[4], v[5], v[6]};
            }
            for (int i = 0; i < 8; ++i) h[i] += v[i];
        }
        void add(const uint8_t* p, size_t n)
        {
            all += n;
            while (n)
            {
                size_t take = std::min(n, 64 - have);
                std::memcpy(block.data() + have, p, take);
                have += take; p += take; n -= take;
                if (have == 64) { crunch(block.data()); have = 0; }
            }
        }
        std::string hex()
        {
            uint64_t bits = all * 8;
            uint8_t one = 0x80, zero = 0, len[8];
            add(&one, 1);
            while (have != 56) add(&zero, 1);
            for (int i = 0; i < 8; ++i) len[i] = static_cast<uint8_t>(bits >> (56 - 8 * i));
            add(len, 8);
            std::string out;
            for (uint32_t x : h) for (int s = 28; s >= 0; s -= 4) out += "0123456789abcdef"[(x >> s) & 15];
            return out;
        }
    };

    // ---- taking a pack into the running game ------------------------------------------------------------------
    // The engine can do it (its own patching uses it) but does not offer it to scripts. The function is recognised by
    // its first instructions; the object it belongs to is found through the callback the engine keeps for it. When
    // either is not found, as after a game update, the pack simply counts from the next start of the game.
    using Mount = void* (*)(void* self, const void* path, int order);
    struct Text { const wchar_t* data; int num, max; };                    // the engine's string
    Mount g_mount = nullptr;
    void* g_files = nullptr;
    bool g_searched = false;

    bool peek(const void* at, void* out, size_t n)
    {
        SIZE_T got = 0;
        return ReadProcessMemory(GetCurrentProcess(), at, out, n, &got) && got == n;
    }
    void search()
    {
        if (g_searched) return;
        g_searched = true;
        auto* base = reinterpret_cast<uint8_t*>(GetModuleHandleW(nullptr));
        auto* nt = reinterpret_cast<IMAGE_NT_HEADERS*>(base + reinterpret_cast<IMAGE_DOS_HEADER*>(base)->e_lfanew);
        static const uint8_t code[] = {0x40, 0x53, 0x57, 0x41, 0x56, 0x41, 0x57, 0x48, 0x83, 0xEC, 0x48, 0x83, 0x7A, 0x08, 0x00, 0x48, 0x8D, 0x1D, 0, 0, 0, 0, 0x41, 0x8B, 0xF8, 0x4C, 0x8B, 0xF2, 0x4C, 0x8B, 0xF9, 0x74, 0x05};
        auto* sec = IMAGE_FIRST_SECTION(nt);
        const uint8_t* found = nullptr;
        int count = 0;
        for (int i = 0; i < nt->FileHeader.NumberOfSections; ++i)
        {
            if (std::memcmp(sec[i].Name, ".text", 6) != 0) continue;
            const uint8_t* p = base + sec[i].VirtualAddress;
            for (size_t k = 0; k + sizeof code <= sec[i].Misc.VirtualSize; ++k)
            {
                if (p[k] != code[0] || std::memcmp(p + k, code, 18) != 0 || std::memcmp(p + k + 22, code + 22, sizeof code - 22) != 0) continue;
                found = p + k; ++count;
            }
        }
        if (count != 1) return;
        for (int i = 0; i < nt->FileHeader.NumberOfSections; ++i)
        {
            if (std::memcmp(sec[i].Name, ".data", 6) != 0) continue;
            auto* p = reinterpret_cast<uint8_t* const*>(base + sec[i].VirtualAddress);
            for (size_t k = 0; k < sec[i].Misc.VirtualSize / 8; ++k)
            {
                uint8_t* call = p[k];
                void* parts[5];                                            // table, -, handle, object, function
                if (reinterpret_cast<uintptr_t>(call) < 0x10000 || reinterpret_cast<uintptr_t>(call) % 8 || !peek(call, parts, sizeof parts)) continue;
                if (parts[4] == found) { g_files = parts[3]; g_mount = reinterpret_cast<Mount>(const_cast<uint8_t*>(found)); return; }
            }
        }
    }
}

namespace votvmp
{
    void register_pack_api(const Lua& lua)
    {
        // VotVMPPack_Files(folder) -> "size<TAB>path" lines of every .pak in it and below
        lua.register_function("VotVMPPack_Files", [](const Lua& l) -> int {
            std::error_code e;
            std::string out;
            int n = 0;
            fs::recursive_directory_iterator it(fs::path(wide(l.get_string())), fs::directory_options::skip_permission_denied | fs::directory_options::follow_directory_symlink, e), end;
            for (; !e && it != end && n < 5000; it.increment(e))
            {
                if (it.depth() > 6) it.disable_recursion_pending();
                std::error_code f;
                if (!it->is_regular_file(f) || _wcsicmp(it->path().extension().c_str(), L".pak") != 0) continue;
                auto size = it->file_size(f);
                if (f) continue;
                out += std::to_string(size) + "\t" + utf8(it->path().generic_wstring()) + "\n";
                ++n;
            }
            l.set_string(out);
            return 1;
        });
        // VotVMPPack_CommandLine() -> the command line the game was started with (mod managers name their pack folder there)
        lua.register_function("VotVMPPack_CommandLine", [](const Lua& l) -> int { l.set_string(utf8(GetCommandLineW())); return 1; });
        // VotVMPPack_Hash(path) -> sha256 as 64 hex digits
        lua.register_function("VotVMPPack_Hash", [](const Lua& l) -> int {
            std::ifstream f(fs::path(wide(l.get_string())), std::ios::binary);
            if (!f) return 0;
            Sha sha;
            std::vector<char> buf(1 << 18);
            while (f.read(buf.data(), static_cast<std::streamsize>(buf.size())) || f.gcount()) sha.add(reinterpret_cast<uint8_t*>(buf.data()), static_cast<size_t>(f.gcount()));
            l.set_string(sha.hex());
            return 1;
        });
        // VotVMPPack_Mount(path) -> ok       from then on the pack's contents can be loaded
        lua.register_function("VotVMPPack_Mount", [](const Lua& l) -> int {
            std::wstring path = wide(l.get_string());
            search();
            bool ok = false;
            if (g_mount && g_files)
            {
                Text t{path.c_str(), static_cast<int>(path.size()) + 1, static_cast<int>(path.size()) + 1};
                ok = g_mount(g_files, &t, 50) != nullptr;
            }
            l.set_bool(ok);
            return 1;
        });
        // VotVMPPack_CanMount() -> bool
        lua.register_function("VotVMPPack_CanMount", [](const Lua& l) -> int { search(); l.set_bool(g_mount && g_files); return 1; });
    }
}
