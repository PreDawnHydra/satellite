// What the Windows installer does to files, without any window. The Linux installer (install.py) follows the same rules
// and the same record file, so either can update or remove what the other installed. Tests: tests/installer/run.sh.
//
// In a game folder:   dwmapi.dll, UE4SS.dll and UE4SS-settings.ini (the mod loader) next to the game's exe, the mod in Mods/VotVMP.
// In a mod manager's profile: only the mod, the manager brings the loader.
// A file that was there before and differs is moved to VotVMP-installer/backup and comes back on uninstall. The record is
// written before each change, so an interrupted run can be repeated or undone.
#pragma once
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <functional>
#include <map>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

namespace setup {
namespace fs = std::filesystem;
using Bytes = std::string;
struct Payload { std::map<std::string, Bytes> files; std::string version; };   // "loader/UE4SS.dll", "mod/Scripts/main.lua"
struct Problem : std::runtime_error { using std::runtime_error::runtime_error; };

inline const char* GAME_EXE = "VotV-Win64-Shipping.exe";
inline const char* GAME_VERSION = "0.9.0-n";                                    // what the mod is made for (installer.py has the same two)
inline const char* GAME_PAK = "56065b874f3bfc685e67b17e96cfcbbad9c55248";       // and how to tell: the checksum at the end of the game's pak file
inline const char* KEPT[] = { "config.txt", "servers.txt", "skins" };          // the player's own: never removed

inline std::string lower(std::string s) { for (auto& c : s) if (c >= 'A' && c <= 'Z') c += 32; return s; }
inline std::string utf8(const fs::path& p) { auto u = p.u8string(); return std::string(u.begin(), u.end()); }
inline fs::path from_utf8(const std::string& s) { return fs::path(std::u8string(s.begin(), s.end())); }

// Only to tell whether a file is still the one we wrote.
inline std::string hash(const Bytes& d) {
    uint32_t c = 0xffffffffu;
    for (unsigned char x : d) { c ^= x; for (int k = 0; k < 8; k++) c = (c >> 1) ^ (0xedb88320u & (0u - (c & 1))); }
    char out[40]; snprintf(out, sizeof out, "%08x-%llu", ~c, (unsigned long long)d.size()); return out;
}
inline Bytes read(const fs::path& p) {
    std::ifstream f(p, std::ios::binary); if (!f) throw Problem("Could not read " + utf8(p));
    std::ostringstream s; s << f.rdbuf(); return s.str();
}
// Written beside its place and then moved there, so that a file is never half there.
inline void write(const fs::path& p, const Bytes& d) {
    fs::create_directories(p.parent_path());
    fs::path t = p; t += ".new";
    { std::ofstream f(t, std::ios::binary | std::ios::trunc); f.write(d.data(), (std::streamsize)d.size()); f.flush();
      if (!f) { std::error_code e; f.close(); fs::remove(t, e); throw Problem("Could not write " + utf8(p) + ". Is the disk full or the folder protected?"); } }
    std::error_code e; fs::rename(t, p, e);
    if (e) { std::error_code e2; fs::remove(t, e2); throw Problem("Could not replace " + utf8(p) + ". Close the game and try again."); }
}
// The file of this name whatever its upper and lower case (the same loader is found as ue4ss.dll and UE4SS.dll).
inline fs::path find_file(const fs::path& dir, const std::string& name) {
    std::error_code e;
    for (auto& f : fs::directory_iterator(dir, e)) if (lower(utf8(f.path().filename())) == lower(name)) return f.path();
    return {};
}

struct Entry { std::string how, hash, path, backup; };                          // how: added, replaced
struct Record {
    fs::path dir; std::map<std::string, Entry> files;                          // by path relative to the exe's folder
    explicit Record(const fs::path& win64) : dir(win64 / "VotVMP-installer") {
        std::error_code e; if (!fs::exists(dir / "record.txt", e)) return;
        std::istringstream s(read(dir / "record.txt")); std::string line;
        while (std::getline(s, line)) {
            if (!line.empty() && line.back() == '\r') line.pop_back();
            std::vector<std::string> c; std::istringstream l(line); std::string part;
            while (std::getline(l, part, '\t')) c.push_back(part);
            if (c.size() >= 3 && (c[0] == "added" || c[0] == "replaced")) files[c[2]] = { c[0], c[1], c[2], c.size() > 3 ? c[3] : "" };
        }
    }
    void save(const std::string& version) const {
        std::string out = "version\t" + version + "\n";
        for (auto& [k, f] : files) out += f.how + "\t" + f.hash + "\t" + f.path + "\t" + f.backup + "\n";
        write(dir / "record.txt", out);
    }
};

// The folder with the game's exe, from any folder a person may point at. Empty when there is no game.
inline fs::path game_folder(const fs::path& from) {
    std::error_code e;
    for (const char* sub : { "", "VotV/Binaries/Win64", "Binaries/Win64", "WindowsNoEditor/VotV/Binaries/Win64" }) {
        fs::path d = *sub ? from / sub : from;
        if (fs::exists(d / GAME_EXE, e)) return d;
    }
    for (auto& f : fs::directory_iterator(from, fs::directory_options::skip_permission_denied, e))
        if (f.is_directory(e) && fs::exists(f.path() / "WindowsNoEditor/VotV/Binaries/Win64" / GAME_EXE, e)) return f.path() / "WindowsNoEditor/VotV/Binaries/Win64";
    return {};
}
// Is this game known to be another version than the mod is made for?
inline bool other_game(const fs::path& win64) {
    std::ifstream f(win64 / "../../Content/Paks/VotV-WindowsNoEditor.pak", std::ios::binary); if (!f) return true;
    char b[61], hex[41]; f.seekg(-221, std::ios::end); if (!f.read(b, 61)) return true;
    for (int i = 0; i < 20; i++) snprintf(hex + i * 2, 3, "%02x", (unsigned char)b[41 + i]);
    return std::string(hex, 40) != GAME_PAK;
}
// Where the loader lives: newer setups keep it in a folder of its own.
inline fs::path loader_root(const fs::path& win64) {
    std::error_code e; fs::path own = win64 / "ue4ss";
    return fs::is_directory(own, e) && !find_file(own, "UE4SS.dll").empty() ? own : win64;
}

inline bool has_mod(const fs::path& mods) { std::error_code e; return fs::exists(mods / "VotVMP/Scripts/main.lua", e); }

// The version of the mod in there, "" when it does not say.
inline std::string installed_version(const fs::path& mods) {
    try {
        std::string s = "\n" + read(mods / "VotVMP/Scripts/session.lua"), k = "\nS.MOD_VERSION = \""; size_t a = s.find(k);
        if (a != s.npos) { a += k.size(); return s.substr(a, s.find('"', a) - a); }
    } catch (const Problem&) {}
    return "";
}
inline bool newer(const std::string& a, const std::string& b) {
    auto parts = [](const std::string& v) { std::vector<int> n; bool in = false; for (char c : v) { if (c >= '0' && c <= '9') { if (!in) n.push_back(0); in = true; n.back() = n.back() * 10 + c - '0'; } else in = false; } return n; };
    return parts(a) > parts(b);
}
// The mods folder of a mod manager's profile, from the profile, its shimloader folder or the mods folder itself. Empty when it is none.
inline fs::path profile_mods(const fs::path& from) {
    std::error_code e;
    for (const char* sub : { "shimloader/mod", "mod", "" }) {
        fs::path d = *sub ? from / sub : from; if (d.filename().empty()) d = d.parent_path();
        if (lower(utf8(d.filename())) == "mod" && lower(utf8(d.parent_path().filename())) == "shimloader" && fs::is_directory(d, e)) return d;
    }
    return {};
}

inline void put_mod(const Payload& p, const fs::path& mods, const fs::path& settings_from) {
    fs::path mod = mods / "VotVMP", fresh = mod / "Scripts.new", old = mod / "Scripts.old";
    std::error_code e;
    fs::remove_all(fresh, e); fs::remove_all(old, e);
    for (auto& [name, data] : p.files) {
        if (name.rfind("mod/Scripts/", 0) == 0) write(fresh / from_utf8(name.substr(12)), data);
        else if (name.rfind("mod/", 0) == 0) {
            fs::path to = mod / from_utf8(name.substr(4));
            if (!fs::exists(to, e) || read(to) != data) write(to, data);
        }
    }
    std::vector<fs::path> gone;                                               // characters this version no longer brings
    for (auto& f : fs::directory_iterator(mod / "characters", e)) if (!p.files.count("mod/characters/" + utf8(f.path().filename()))) gone.push_back(f.path());
    for (auto& g : gone) { fs::remove_all(g, e); if (e) throw Problem("Could not remove " + utf8(g) + ". Close the game and try again."); }
    if (fs::exists(mod / "Scripts", e)) { fs::rename(mod / "Scripts", old, e); if (e) throw Problem("Could not replace the mod's files. Close the game and try again."); }
    fs::rename(fresh, mod / "Scripts", e); if (e) { std::error_code e2; fs::rename(old, mod / "Scripts", e2); throw Problem("Could not put the mod's files in place."); }
    fs::remove_all(old, e);
    // The player's name and permanent id come along from another place the mod was installed to: hosts know them by it.
    if (!fs::exists(mod / "config.txt", e) && !settings_from.empty())
        for (const char* k : { "config.txt", "servers.txt" })
            if (fs::exists(settings_from / "VotVMP" / k, e)) write(mod / k, read(settings_from / "VotVMP" / k));
    write(mod / "enabled.txt", "");
}

inline void remove_mod(const fs::path& mods) {
    std::error_code e; fs::path mod = mods / "VotVMP";
    if (!fs::exists(mod, e)) return;
    std::vector<fs::path> gone;
    for (auto& f : fs::directory_iterator(mod, e)) {
        bool keep = false; for (auto k : KEPT) keep |= lower(utf8(f.path().filename())) == k;
        if (!keep) gone.push_back(f.path());
    }
    for (auto& g : gone) { fs::remove_all(g, e); if (e) throw Problem("Could not remove " + utf8(g) + ". Close the game and try again."); }
    if (fs::is_empty(mod, e)) fs::remove(mod, e);
}

inline void put_loader_file(const Payload& p, Record& rec, const fs::path& win64, const fs::path& dir, const std::string& name) {
    const Bytes& data = p.files.at("loader/" + name);
    fs::path there = find_file(dir, name), to = dir / name;
    std::string rel = utf8(to.lexically_relative(win64)); for (auto& c : rel) if (c == '\\') c = '/';
    auto known = rec.files.find(rel);
    if (there.empty()) {
        if (known == rec.files.end() || known->second.how == "added") rec.files[rel] = { "added", hash(data), rel, "" };
        else known->second.hash = hash(data);
        rec.save(p.version); write(to, data); return;
    }
    Bytes now = read(there); std::string h = hash(now);
    if (now == data) return;                                                  // the same file: whoever put it there
    if (known != rec.files.end() && known->second.hash == h) {                 // an older one of ours
        known->second.hash = hash(data); rec.save(p.version); write(to, data); return;
    }
    // somebody else's: keep it
    std::string kept = utf8(there.filename()); fs::path b = rec.dir / "backup" / from_utf8(kept);
    write(b, now);
    rec.files[rel] = { "replaced", hash(data), rel, kept }; rec.save(p.version);
    std::error_code e;
    if (utf8(there.filename()) != name) { fs::remove(there, e); if (e) throw Problem("Could not replace " + utf8(there) + ". Close the game and try again."); }
    write(to, data);
}

inline void install_game(const Payload& p, const fs::path& win64, const fs::path& settings_from = {}) {
    Record rec(win64); fs::path root = loader_root(win64);
    // Files that would be ours are taken for ours only by the record; the record goes first.
    rec.save(p.version);
    put_mod(p, root / "Mods", settings_from);
    bool same_loader = false; { auto f = find_file(root, "UE4SS.dll"); same_loader = !f.empty() && read(f) == p.files.at("loader/UE4SS.dll"); }
    // settings that came with the same loader are the player's to change
    if (!same_loader || find_file(root, "UE4SS-settings.ini").empty()) put_loader_file(p, rec, win64, root, "UE4SS-settings.ini");
    put_loader_file(p, rec, win64, root, "UE4SS.dll");
    if (root == win64 || find_file(win64, "dwmapi.dll").empty()) put_loader_file(p, rec, win64, win64, "dwmapi.dll");
}

inline void uninstall_game(const fs::path& win64) {
    remove_mod(loader_root(win64) / "Mods"); if (loader_root(win64) != win64) remove_mod(win64 / "Mods");
    Record rec(win64); std::error_code e;
    bool left = false;
    for (auto& [rel, f] : rec.files) {
        fs::path at = win64 / from_utf8(rel);
        if (fs::exists(at, e) && hash(read(at)) != f.hash) { left |= f.how == "replaced"; continue; }   // changed since: not ours any more
        if (fs::exists(at, e)) { fs::remove(at, e); if (e) throw Problem("Could not remove " + utf8(at) + ". Close the game and try again."); }
        if (f.how == "replaced") write(at.parent_path() / from_utf8(f.backup), read(rec.dir / "backup" / from_utf8(f.backup)));
    }
    if (!left) fs::remove_all(rec.dir, e); else fs::remove(rec.dir / "record.txt", e);
    if (fs::is_empty(win64 / "Mods", e)) fs::remove(win64 / "Mods", e);
}

inline void install_profile(const Payload& p, const fs::path& mods, const fs::path& settings_from = {}) { put_mod(p, mods, settings_from); }
// mods = <profile>/shimloader/mod. False when the manager brings another version of the loader than the mod is made for.
inline bool profile_loader_fits(const Payload& p, const fs::path& mods) {
    fs::path f = find_file(mods.parent_path().parent_path(), "UE4SS.dll");
    return f.empty() || read(f) == p.files.at("loader/UE4SS.dll");
}
}
