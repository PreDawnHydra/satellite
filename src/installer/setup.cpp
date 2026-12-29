// The Windows installer: one window around core.hpp, looking like the game's own menus. Everything it installs is inside the exe.
// window.py shows the same window on Linux: change both.
//   VotVMP-Setup.exe [/game DIR | /profile DIR] [/uninstall] /quiet /log FILE      without a window, for tests and scripts
//   /updates URL    look for newer versions there instead (for tests); "none" does not look
//   /start    with the window, but begins at once (after asking for administrator rights)
#include "core.hpp"
#include <windows.h>
#include <commctrl.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <tlhelp32.h>
#include <uxtheme.h>
#include <winhttp.h>
#include <bcrypt.h>
#include <optional>
#include <thread>
using namespace setup;

static std::wstring wide(const std::string& s) { int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), 0, 0); std::wstring w(n, 0); MultiByteToWideChar(CP_UTF8, 0, s.data(), (int)s.size(), w.data(), n); return w; }

static Payload payload() {
    HRSRC r = FindResourceW(0, L"PAYLOAD", MAKEINTRESOURCEW(10)); if (!r) throw Problem("The installer is corrupted. Download it again.");
    const char* d = (const char*)LockResource(LoadResource(0, r)); size_t size = SizeofResource(0, r), at = 0;
    auto num = [&] { uint32_t v; if (at + 4 > size) throw Problem("The installer is corrupted. Download it again."); memcpy(&v, d + at, 4); at += 4; return v; };
    auto str = [&] { uint32_t n = num(); if (n > size - at) throw Problem("The installer is corrupted. Download it again."); std::string s(d + at, n); at += n; return s; };
    Payload p; for (uint32_t n = num(); n; n--) { std::string name = str(); p.files[name] = str(); }
    p.version = p.files.at("version.txt"); while (!p.version.empty() && p.version.back() <= ' ') p.version.pop_back();
    return p;
}

static bool game_running() {
    HANDLE s = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0); PROCESSENTRY32W e{ sizeof e }; bool found = false;
    for (BOOL ok = Process32FirstW(s, &e); ok && !found; ok = Process32NextW(s, &e)) found = !_wcsicmp(e.szExeFile, L"VotV-Win64-Shipping.exe");
    CloseHandle(s); return found;
}

struct Target { std::wstring label; bool profile; fs::path at; fs::path mods() const { return profile ? at : loader_root(at) / "Mods"; } };

static fs::path known(REFKNOWNFOLDERID id) { PWSTR p = 0; fs::path out; if (SHGetKnownFolderPath(id, 0, 0, &p) == S_OK) out = p; CoTaskMemFree(p); return out; }
static const wchar_t* KEY = L"Software\\VotVMP";

static void search(const fs::path& d, int depth, ULONGLONG until, const std::function<void(const fs::path&)>& out) {
    std::error_code e;
    if (fs::exists(d / GAME_EXE, e)) { out(d); return; }
    if (depth == 0 || GetTickCount64() > until) return;
    for (fs::directory_iterator i(d, fs::directory_options::skip_permission_denied, e), end; !e && i != end; i.increment(e)) {
        if (GetTickCount64() > until) return;
        std::error_code e2; if (!i->is_directory(e2) || i->is_symlink(e2)) continue;
        std::string n = lower(utf8(i->path().filename()));
        if (n[0] == '.' || n[0] == '$' || n == "windows" || n == "engine" || n == "content" || n == "node_modules" || n == "appdata" || n == "programdata") continue;
        search(i->path(), depth - 1, until, out);
    }
}

// The most likely first. Calls found for each as soon as it is known.
static void find_targets(const std::function<void(const Target&)>& found) {
    std::vector<fs::path> games; fs::path roaming = known(FOLDERID_RoamingAppData); std::error_code e;
    auto game = [&](const fs::path& g) {
        for (auto& o : games) { std::error_code e2; if (fs::equivalent(g, o, e2)) return; }
        games.push_back(g); found({ L"Game folder", false, g });
    };
    for (auto& [dir, who] : std::vector<std::pair<fs::path, std::wstring>>{
             { roaming / "r2modmanPlus-local/VotV/profiles", L"r2modman" }, { roaming / "Thunderstore Mod Manager/DataFolder/VotV/profiles", L"Thunderstore Mod Manager" } })
        for (auto& p : fs::directory_iterator(dir, e))
            if (fs::is_directory(p.path() / "shimloader/mod", e)) found({ who + L" profile \"" + p.path().filename().wstring() + L"\"", true, p.path() / "shimloader/mod" });
    wchar_t last[1024]; DWORD n = sizeof last;
    if (RegGetValueW(HKEY_CURRENT_USER, KEY, L"Game", RRF_RT_REG_SZ, 0, last, &n) == ERROR_SUCCESS) if (auto g = game_folder(last); !g.empty()) game(g);
    wchar_t self[1024]; GetModuleFileNameW(0, self, 1024);
    ULONGLONG until = GetTickCount64() + 6000;
    search(fs::path(self).parent_path(), 5, until, game);
    search(roaming / "itch/apps", 6, until, game);
    for (auto id : { FOLDERID_Downloads, FOLDERID_Desktop, FOLDERID_Documents }) search(known(id), 5, until, game);
    wchar_t drives[256]; GetLogicalDriveStringsW(256, drives);
    for (wchar_t* d = drives; *d; d += wcslen(d) + 1) if (GetDriveTypeW(d) == DRIVE_FIXED) search(d, 5, until, game);
}

static bool has_settings(const Target& t) { std::error_code e; return fs::exists(t.mods() / "VotVMP/config.txt", e); }
static fs::path settings_from(const std::vector<Target>& all, const Target& t) {
    for (auto& o : all) if (o.at != t.at && has_settings(o)) return o.mods();
    return {};
}
static bool runtime_missing() {
    wchar_t s[MAX_PATH]; GetSystemDirectoryW(s, MAX_PATH); std::error_code e;
    for (auto f : { L"msvcp140.dll", L"msvcp140_atomic_wait.dll", L"msvcp140_codecvt_ids.dll", L"vcruntime140_1.dll" }) if (!fs::exists(fs::path(s) / f, e)) return true;
    return false;
}

static std::string install(const Payload& p, const std::vector<Target>& all, const Target& t) {
    if (game_running()) throw Problem("The game is running. Close it and try again.");
    fs::path from = settings_from(all, t); std::string note;
    if (t.profile) {
        install_profile(p, t.at, from);
        if (!profile_loader_fits(p, t.at)) note = "\n\nThis profile uses a different mod loader version. If Multiplayer does not appear in the main menu, update \"unreal_shimloader\" in your mod manager.";
    } else {
        install_game(p, t.at, from);
        std::wstring w = t.at.wstring(); RegSetKeyValueW(HKEY_CURRENT_USER, KEY, L"Game", REG_SZ, w.c_str(), DWORD(w.size() * 2 + 2));
    }
    return "Version " + p.version + " installed.\nStart the game and select Multiplayer in the main menu." + note;
}
static std::string uninstall(const Target& t) {
    if (game_running()) throw Problem("The game is running. Close it and try again.");
    if (t.profile) remove_mod(t.at); else { uninstall_game(t.at); RegDeleteKeyW(HKEY_CURRENT_USER, KEY); }
    return "Mod removed.\nSaves, settings and downloaded characters were kept.";
}

static bool other_game(const std::vector<Target>& all, const Target& t) {     // nothing is said when a profile's game is not known
    if (!t.profile) return setup::other_game(t.at);
    const Target* game = 0; for (auto& o : all) if (!o.profile) { if (game) return false; game = &o; }
    return game && setup::other_game(game->at);
}

// ---- newer versions --------------------------------------------------------------------------------------------------
// Each release carries update.txt (scripts/package.sh): the version, then for each system the file, its sha256 and its size.
static const wchar_t* RELEASES = L"https://github.com/PreDawnHydra/satellite/releases";
struct Update { std::string version, game, sha256; std::wstring url, name; size_t size = 0; };

static std::string fetch(const std::wstring& url, size_t limit, int seconds, const std::function<void(size_t)>& progress = {}) {
    struct Handle { HINTERNET h; ~Handle() { if (h) WinHttpCloseHandle(h); } };
    auto must = [](bool ok) { if (!ok) throw Problem(GetLastError() == ERROR_WINHTTP_TIMEOUT ? "no answer" : "no connection"); };
    URL_COMPONENTS u{ sizeof u }; wchar_t host[256], path[2048]; u.lpszHostName = host; u.dwHostNameLength = 256; u.lpszUrlPath = path; u.dwUrlPathLength = 2048;
    must(WinHttpCrackUrl(url.c_str(), 0, 0, &u));
    Handle s{ WinHttpOpen(L"VotVMP-Setup", WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, 0, 0, 0) }; must(s.h); WinHttpSetTimeouts(s.h, seconds * 1000, seconds * 1000, seconds * 1000, seconds * 1000);
    Handle c{ WinHttpConnect(s.h, host, u.nPort, 0) }; must(c.h);
    Handle r{ WinHttpOpenRequest(c.h, L"GET", path, 0, 0, 0, u.nScheme == INTERNET_SCHEME_HTTPS ? WINHTTP_FLAG_SECURE : 0) }; must(r.h);
    must(WinHttpSendRequest(r.h, 0, 0, 0, 0, 0, 0)); must(WinHttpReceiveResponse(r.h, 0));
    DWORD code = 0, n = sizeof code; must(WinHttpQueryHeaders(r.h, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER, 0, &code, &n, 0)); if (code != 200) throw Problem("answer " + std::to_string(code));
    std::string out; std::vector<char> b(1 << 16);
    for (;;) { DWORD got = 0; must(WinHttpReadData(r.h, b.data(), (DWORD)b.size(), &got)); if (!got) return out; out.append(b.data(), got); if (out.size() > limit) throw Problem("too large"); if (progress) progress(out.size()); }
}
static std::string sha256(const std::string& d) {
    BCRYPT_ALG_HANDLE a = 0; BCRYPT_HASH_HANDLE h = 0; unsigned char out[32]{}; char hex[65];
    bool ok = !BCryptOpenAlgorithmProvider(&a, BCRYPT_SHA256_ALGORITHM, 0, 0) && !BCryptCreateHash(a, &h, 0, 0, 0, 0, 0) && !BCryptHashData(h, (PUCHAR)d.data(), (ULONG)d.size(), 0) && !BCryptFinishHash(h, out, 32, 0);
    if (h) BCryptDestroyHash(h); if (a) BCryptCloseAlgorithmProvider(a, 0); if (!ok) throw Problem("it could not be checked");
    for (int i = 0; i < 32; i++) snprintf(hex + i * 2, 3, "%02x", out[i]); return std::string(hex, 64);
}
// The newest release when it is newer than this installer. Throws when it cannot be found out.
static std::optional<Update> look_for_update(const std::wstring& base, const std::string& mine) {
    std::istringstream s(fetch(base + L"/latest/download/update.txt", 1 << 16, 6)); std::string line; Update u; u.game = GAME_VERSION;
    while (std::getline(s, line)) {
        if (!line.empty() && line.back() == '\r') line.pop_back();
        std::vector<std::string> c; std::istringstream l(line); std::string part; while (std::getline(l, part, '\t')) c.push_back(part);
        if (c.size() == 2 && c[0] == "version") u.version = c[1]; else if (c.size() == 2 && c[0] == "game") u.game = c[1].substr(0, 16);
        else if (c.size() == 4 && c[0] == "windows") { u.name = wide(c[1]); u.sha256 = c[2]; u.size = strtoull(c[3].c_str(), 0, 10); }
    }
    auto only = [](const std::string& s, const char* more) { for (char c : s) if (!(c >= '0' && c <= '9') && !strchr(more, c)) return false; return !s.empty() && s[0] != '.'; };
    if (!only(u.version, ".") || !only(utf8(u.name), ".-_abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ") || !u.size || u.size > 200u << 20) throw Problem("not an update file");
    u.url = base + L"/download/v" + wide(u.version) + L"/" + u.name;
    if (!newer(u.version, mine)) return {};
    return u;
}
static fs::path download(const Update& u, const std::function<void(int)>& progress) {
    try {
        std::string d = fetch(u.url, u.size, 20, [&](size_t n) { progress(int(n * 100 / u.size)); });
        if (sha256(d) != u.sha256) throw Problem("the file arrived damaged");
        fs::path p = fs::temp_directory_path() / "VotVMP" / u.name; write(p, d); return p;
    } catch (const std::exception& e) { throw Problem("Version " + u.version + " could not be downloaded (" + e.what() + ")."); }
}

// ---- the window ------------------------------------------------------------------------------------------------------
enum { LIST = 101, BROWSE, REMOVE, SECOND, FIRST };
enum { FOUND = WM_APP + 1, SEARCHED, CHECKED, PROGRESS, FETCHED, DONE };
static const COLORREF ORANGE = RGB(255, 140, 0), WHITE = RGB(255, 255, 255), GREY = RGB(154, 154, 154), RED = RGB(255, 74, 58), BACK = RGB(26, 26, 26);
static const int W = 640, H = 400, HEAD = 46;
static const std::string OTHER_GAME = std::string("This game does not appear to be version ") + GAME_VERSION + ". The mod is made for that version and may not work.";
static const char* NOT_FOUND = "Voices of the Void was not found in this folder. Select the folder that contains VotV.exe.";
static HWND win, list; static HFONT font, small_font, button_font, message_font, title_font; static int dpi = 96;
static Payload pack; static std::vector<Target> targets;
static bool choosing = true, busy = false, searching = true, checking = false, picked = false, bad = false, status_bad = false; static std::optional<Update> update; static std::wstring message, status;
static std::function<void()> on_first, on_second;
struct Job { Target t; bool in; bool any_game = false; bool ok = false; std::string text; fs::path program; }; static std::optional<Job> waiting;
static int px(int v) { return MulDiv(v, dpi, 96); }
static HWND item(int id) { return GetDlgItem(win, id); }

static void fill(HDC dc, int x, int y, int w, int h, COLORREF c) { RECT r{ x, y, x + w, y + h }; SetDCBrushColor(dc, c); FillRect(dc, &r, (HBRUSH)GetStockObject(DC_BRUSH)); }
// An edge of thickness t inside the rectangle: top and left, then right and bottom.
static void edge(HDC dc, RECT r, int t, COLORREF top, COLORREF left, COLORREF right, COLORREF bottom) {
    int w = r.right - r.left, h = r.bottom - r.top;
    fill(dc, r.left, r.top, t, h, left); fill(dc, r.right - t, r.top, t, h, right); fill(dc, r.left, r.top, w, t, top); fill(dc, r.left, r.bottom - t, w, t, bottom);
}
static void text(HDC dc, const std::wstring& s, RECT r, HFONT f, COLORREF c, UINT how) {
    SelectObject(dc, f); HFONT other = 0;                                      // the menu font knows Latin letters only
    std::vector<WORD> g(s.size() + 1); GetGlyphIndicesW(dc, s.c_str(), (int)s.size(), g.data(), GGI_MARK_NONEXISTING_GLYPHS);
    for (size_t i = 0; i < s.size(); i++) if (s[i] >= 32 && g[i] == 0xffff) {
        LOGFONTW l; GetObjectW(f, sizeof l, &l); wcscpy_s(l.lfFaceName, L"Segoe UI"); SelectObject(dc, other = CreateFontIndirectW(&l)); break; }
    SetBkMode(dc, TRANSPARENT); SetTextColor(dc, c); DrawTextW(dc, s.c_str(), (int)s.size(), &r, how | DT_NOPREFIX);
    if (other) { SelectObject(dc, f); DeleteObject(other); }
}
static RECT box(int x, int y, int w, int h) { return { px(x), px(y), px(x + w), px(y + h) }; }

static void paint(HDC dc) {
    fill(dc, 0, 0, px(W), px(H), BACK); const COLORREF light = RGB(145, 145, 145), lighter = RGB(165, 165, 165), dark = RGB(88, 88, 88); int t = std::max(1, px(2));
    edge(dc, box(0, 0, W, H), t, light, light, light, lighter); edge(dc, box(2, 2, W - 4, H - 4), t, dark, dark, dark, dark);
    fill(dc, px(4), px(HEAD), px(W - 8), t, lighter); fill(dc, px(4), px(HEAD) + t, px(W - 8), t, dark);
    // worn places, as on the game's windows
    fill(dc, px(18), px(HEAD) - t, px(148), t, lighter); fill(dc, px(W - 4), px(96), t, px(150), lighter); fill(dc, px(2), px(24), t, px(40), BACK); fill(dc, px(2), px(260), t, px(90), lighter); fill(dc, px(470), px(2), px(120), t, BACK);
    text(dc, L"Voices of the Void Multiplayer", box(4, 4, W - 8, HEAD - 6), title_font, WHITE, DT_CENTER | DT_VCENTER | DT_SINGLELINE);
    if (choosing) {
        text(dc, L"Install location", box(24, 66, 300, 22), font, WHITE, DT_SINGLELINE | DT_VCENTER);
        text(dc, L"Version " + wide(update ? update->version : pack.version) + L" for game version " + wide(update ? update->game : GAME_VERSION), box(W - 424, 66, 400, 22), font, GREY, DT_SINGLELINE | DT_VCENTER | DT_RIGHT);
        fill(dc, px(22), px(92), px(W - 44), px(178), RGB(14, 14, 14)); edge(dc, box(22, 92, W - 44, 178), t, RGB(51, 51, 51), RGB(51, 51, 51), dark, dark);
        text(dc, status, box(24, 280, W - 48, 48), font, status_bad ? RED : GREY, DT_WORDBREAK);
    } else {
        RECT r = box(36, 0, W - 72, 0), all = box(36, HEAD + 10, W - 72, 338 - HEAD - 20); SelectObject(dc, message_font);
        DrawTextW(dc, message.c_str(), (int)message.size(), &r, DT_WORDBREAK | DT_EDITCONTROL | DT_CENTER | DT_NOPREFIX | DT_CALCRECT);
        int h = r.bottom - r.top, free = all.bottom - all.top; if (h < free) all.top += (free - h) / 2;
        text(dc, message, all, message_font, bad ? RED : WHITE, DT_WORDBREAK | DT_EDITCONTROL | DT_CENTER);
    }
}
static void draw_button(const DRAWITEMSTRUCT* d) {
    bool off = d->itemState & ODS_DISABLED, down = d->itemState & ODS_SELECTED, hover = !off && GetPropW(d->hwndItem, L"hover"); RECT r = d->rcItem; int t = std::max(1, px(2));
    auto g = [](int v) { return RGB(v, v, v); };
    fill(d->hDC, 0, 0, r.right, r.bottom, g(off ? 42 : down ? 44 : hover ? 83 : 64));
    if (off) edge(d->hDC, r, t, g(58), g(51), g(38), g(38)); else if (down) edge(d->hDC, r, t, g(51), g(51), g(85), g(106)); else edge(d->hDC, r, t, g(106), g(85), g(51), g(51));
    if ((d->itemState & ODS_FOCUS) && !off) { RECT i = r; InflateRect(&i, -t, -t); COLORREF c = RGB(138, 84, 16); edge(d->hDC, i, std::max(1, px(1)), c, c, c, c); }
    wchar_t s[64]; GetWindowTextW(d->hwndItem, s, 64); if (down) OffsetRect(&r, px(1), px(1));
    text(d->hDC, s, r, button_font, off ? g(106) : ORANGE, DT_CENTER | DT_VCENTER | DT_SINGLELINE);
}
static void draw_row(const DRAWITEMSTRUCT* d) {
    if (d->itemID >= targets.size()) return;
    const Target& t = targets[d->itemID]; bool on = d->itemState & ODS_SELECTED; RECT r = d->rcItem; int w = r.right - r.left, h = r.bottom - r.top;
    HDC dc = CreateCompatibleDC(d->hDC); HBITMAP b = CreateCompatibleBitmap(d->hDC, w, h); HGDIOBJ was = SelectObject(dc, b), f = GetCurrentObject(dc, OBJ_FONT);
    fill(dc, 0, 0, w, h, on ? RGB(59, 42, 20) : RGB(14, 14, 14));
    std::wstring state = L"Not installed"; if (has_mod(t.mods())) { std::string v = installed_version(t.mods()); state = v.empty() ? L"Installed" : wide(v) + L" installed"; }
    text(dc, t.label, { px(10), px(6), w - px(170), px(28) }, font, on ? ORANGE : WHITE, DT_SINGLELINE | DT_VCENTER | DT_END_ELLIPSIS);
    text(dc, state, { w - px(166), px(6), w - px(10), px(28) }, font, GREY, DT_SINGLELINE | DT_VCENTER | DT_RIGHT);
    fs::path shown = t.at; if (!t.profile && lower(utf8(t.at.parent_path().parent_path().filename())) == "votv") shown = t.at.parent_path().parent_path().parent_path();     // the one with VotV.exe in it
    text(dc, shown.make_preferred().wstring(), { px(10), px(28), w - px(10), px(50) }, small_font, GREY, DT_SINGLELINE | DT_VCENTER | DT_PATH_ELLIPSIS);
    BitBlt(d->hDC, r.left, r.top, w, h, dc, 0, 0, SRCCOPY); SelectObject(dc, f); SelectObject(dc, was); DeleteObject(b); DeleteDC(dc);
}

static int chosen() { int i = (int)SendMessageW(list, LB_GETCURSEL, 0, 0); return i >= 0 && i < (int)targets.size() ? i : -1; }
static void refresh() {
    int i = chosen(); bool in = i >= 0 && has_mod(targets[i].mods()); std::string there = in ? installed_version(targets[i].mods()) : ""; std::string mine = update ? update->version : pack.version; bool later = in && newer(there, mine), profiles = false;
    for (auto& t : targets) profiles |= t.profile;
    EnableWindow(item(FIRST), i >= 0); EnableWindow(item(REMOVE), in);
    SetWindowTextW(item(FIRST), !in || later ? L"Install" : newer(mine, there) ? L"Update" : L"Reinstall");
    status = later ? L"A newer version (" + wide(there) + L") is installed here."
        : targets.empty() ? searching ? L"Searching for the game..." : L"Game not found. Select Browse and choose the folder that contains VotV.exe."
        : profiles && targets.size() > 1 ? L"Mod manager users: select your profile. Otherwise, select the game folder."
        : update ? L"Version " + wide(mine) + L" is available and will be downloaded." : L"";      // the newer installer looks at the game itself
    status_bad = i >= 0 && !update && other_game(targets, targets[i]); if (status_bad) status = wide(OTHER_GAME);
    InvalidateRect(win, 0, 0); InvalidateRect(list, 0, 0);
}
static void buttons(const wchar_t* second, std::function<void()> does_second, const wchar_t* first, std::function<void()> does_first) {
    on_second = does_second; on_first = does_first;
    for (auto& [id, s] : { std::pair{ SECOND, second }, std::pair{ FIRST, first } }) { SetWindowTextW(item(id), s ? s : L""); EnableWindow(item(id), 1); ShowWindow(item(id), s ? SW_SHOW : SW_HIDE); }
    for (int id : { (int)LIST, (int)BROWSE, (int)REMOVE }) ShowWindow(item(id), choosing ? SW_SHOW : SW_HIDE);
    SetFocus(first ? item(FIRST) : second ? item(SECOND) : win); InvalidateRect(win, 0, 0);
}
static void start(bool in);
static void choose() { choosing = true; buttons(L"Close", [] { DestroyWindow(win); }, L"Install", [] { start(true); }); refresh(); }
static void tell(const std::string& s, bool wrong = false, const wchar_t* second = L"Back", std::function<void()> does_second = choose, const wchar_t* first = 0, std::function<void()> does_first = {}) {
    choosing = false; bad = wrong; message = wide(s); buttons(second, does_second, first, does_first);
}
static void select(int i) { SendMessageW(list, LB_SETCURSEL, i, 0); if (choosing) { refresh(); SetFocus(item(FIRST)); } }
static int add_target(const Target& t) {
    for (size_t i = 0; i < targets.size(); i++) { std::error_code e; if (targets[i].at == t.at || fs::equivalent(targets[i].at, t.at, e)) return (int)i; }
    targets.push_back(t); SendMessageW(list, LB_ADDSTRING, 0, (LPARAM)(t.label + L" " + t.at.wstring()).c_str()); return (int)targets.size() - 1;
}
static std::optional<Target> target_at(const fs::path& p) {
    if (auto g = game_folder(p); !g.empty()) return Target{ L"Game folder", false, g };
    if (auto m = profile_mods(p); !m.empty()) return Target{ L"Mod manager profile", true, m };
    return {};
}
static void browse() {
    IFileOpenDialog* d = 0; if (CoCreateInstance(CLSID_FileOpenDialog, 0, CLSCTX_ALL, IID_PPV_ARGS(&d)) != S_OK) return;
    DWORD o; d->GetOptions(&o); d->SetOptions(o | FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM); d->SetTitle(L"Select the folder that contains VotV.exe");
    IShellItem* it = 0; PWSTR p = 0;
    if (d->Show(win) == S_OK && d->GetResult(&it) == S_OK && it->GetDisplayName(SIGDN_FILESYSPATH, &p) == S_OK) {
        if (auto t = target_at(p)) { picked = true; select(add_target(*t)); } else tell(NOT_FOUND, true);
    }
    CoTaskMemFree(p); if (it) it->Release(); d->Release();
}
static bool may_write(const fs::path& d) {
    fs::path t = d / "votvmp-test.tmp"; HANDLE h = CreateFileW(t.c_str(), GENERIC_WRITE, 0, 0, CREATE_ALWAYS, FILE_FLAG_DELETE_ON_CLOSE, 0);
    if (h == INVALID_HANDLE_VALUE) return false; CloseHandle(h); return true;
}
static void elevate(const Target& t, bool in) {
    wchar_t self[1024]; GetModuleFileNameW(0, self, 1024); std::wstring a = (t.profile ? L"/profile \"" : L"/game \"") + t.at.wstring() + L"\" /start" + (in ? L"" : L" /uninstall");
    if ((INT_PTR)ShellExecuteW(win, L"runas", self, a.c_str(), 0, SW_SHOW) > 32) DestroyWindow(win); else choose();
}
// The work itself, beside the window. The result comes back as DONE.
static void work(Job j) {
    std::thread([j, all = targets]() mutable {
        try { j.text = j.in ? install(pack, all, j.t) : uninstall(j.t); j.ok = true; } catch (const std::exception& e) { j.text = e.what(); }
        PostMessageW(win, DONE, 0, (LPARAM) new Job(j));
    }).detach();
}
static void fetch_newer(Job j) {
    tell("Downloading version " + update->version + "...", false, 0, {});
    std::thread([j, u = *update]() mutable {
        int last = -1;
        try { j.program = download(u, [&](int percent) { if (percent != last) PostMessageW(win, PROGRESS, last = percent, 0); }); j.ok = true; } catch (const std::exception& e) { j.text = e.what(); }
        PostMessageW(win, FETCHED, 0, (LPARAM) new Job(j));
    }).detach();
}
static void begin(const Job& j);
// Begins the job that waits, once everything it needs is known.
static void go_on() {
    if (!waiting) return;
    Job j = *waiting; bool known = has_settings(j.t); for (auto& o : targets) known |= has_settings(o);
    // the player's name and permanent id come along from another place the mod is in, so that has to be found first
    bool wait = j.in && (checking || (searching && !known));
    message = !j.in ? L"Removing..." : checking ? L"Checking for updates..." : wait ? L"Checking for earlier installations..." : L"Installing..."; InvalidateRect(win, 0, 0);
    if (wait) return;
    waiting.reset();
    if (j.in && update) fetch_newer(j);
    else if (j.in && !j.any_game && other_game(targets, j.t)) { busy = false; j.any_game = true; tell(OTHER_GAME, true, L"Back", choose, L"Install anyway", [j] { begin(j); }); }
    else work(j);
}
static void begin(const Job& j) {
    if (busy) return;
    if (!may_write(j.t.at)) {
        if (IsUserAnAdmin()) return tell("This folder is write-protected.", true);
        return tell("This folder requires administrator rights.", false, L"Cancel", choose, L"Continue", [j] { elevate(j.t, j.in); });
    }
    busy = true; tell(j.in ? "Installing..." : "Removing...", false, 0, {}); waiting = j; go_on();
}
static void start(bool in) { int i = chosen(); if (i >= 0) begin({ targets[i], in }); }

static LRESULT CALLBACK hover(HWND h, UINT m, WPARAM w, LPARAM l, UINT_PTR, DWORD_PTR) {
    if (m == WM_MOUSEMOVE && !GetPropW(h, L"hover")) { TRACKMOUSEEVENT t{ sizeof t, TME_LEAVE, h, 0 }; TrackMouseEvent(&t); SetPropW(h, L"hover", (HANDLE)1); InvalidateRect(h, 0, 0); }
    if (m == WM_MOUSELEAVE || m == WM_DESTROY) { RemovePropW(h, L"hover"); InvalidateRect(h, 0, 0); }
    if (m == WM_ERASEBKGND) return 1;
    return DefSubclassProc(h, m, w, l);
}
static LRESULT CALLBACK proc(HWND h, UINT m, WPARAM w, LPARAM l) {
    switch (m) {
    case WM_PAINT: {
        PAINTSTRUCT p; HDC to = BeginPaint(h, &p), dc = CreateCompatibleDC(to); HBITMAP b = CreateCompatibleBitmap(to, px(W), px(H)); HGDIOBJ was = SelectObject(dc, b), f = GetCurrentObject(dc, OBJ_FONT);
        paint(dc); BitBlt(to, 0, 0, px(W), px(H), dc, 0, 0, SRCCOPY); SelectObject(dc, f); SelectObject(dc, was); DeleteObject(b); DeleteDC(dc); EndPaint(h, &p); return 0; }
    case WM_ERASEBKGND: return 1;
    case WM_MEASUREITEM: ((MEASUREITEMSTRUCT*)l)->itemHeight = px(56); return 1;
    case WM_DRAWITEM: if (w == LIST) draw_row((DRAWITEMSTRUCT*)l); else draw_button((DRAWITEMSTRUCT*)l); return 1;
    case WM_CTLCOLORLISTBOX: SetDCBrushColor((HDC)w, RGB(14, 14, 14)); return (LRESULT)GetStockObject(DC_BRUSH);
    case WM_NCHITTEST: { POINT p{ (short)LOWORD(l), (short)HIWORD(l) }; ScreenToClient(h, &p); return p.y < px(HEAD) ? HTCAPTION : HTCLIENT; }   // the head moves the window
    case DM_GETDEFID: { int id = GetDlgCtrlID(GetFocus()); return MAKELONG(id >= BROWSE && id <= FIRST ? id : FIRST, DC_HASDEFID); }                 // Enter
    case WM_COMMAND:
        if (LOWORD(w) == LIST) { if (HIWORD(w) == LBN_SELCHANGE) { picked = true; refresh(); } return 0; }
        if (busy || HIWORD(w) != BN_CLICKED) return 0;
        if (LOWORD(w) == BROWSE) browse();
        else if (LOWORD(w) == REMOVE) tell("Remove the mod?\nSaves, settings and downloaded characters are kept.", false, L"Cancel", choose, L"Remove", [] { start(false); });
        else if (LOWORD(w) == FIRST && on_first && IsWindowEnabled(item(FIRST))) { auto f = on_first; f(); }
        else if ((LOWORD(w) == SECOND || LOWORD(w) == IDCANCEL) && on_second) { auto f = on_second; f(); }
        return 0;
    case FOUND: {
        std::unique_ptr<Target> t((Target*)l); add_target(*t); if (picked || busy) return 0;       // the first one, or the first that has the mod already
        int best = 0; for (size_t i = targets.size(); i-- > 0;) if (has_mod(targets[i].mods())) { best = (int)i; picked = true; }
        select(best); return 0; }
    case SEARCHED: searching = false; if (choosing) refresh(); go_on(); return 0;
    case CHECKED: { std::unique_ptr<Update> u((Update*)l); checking = false; if (u) update = *u; if (choosing) refresh(); go_on(); return 0; }
    case PROGRESS: if (busy && update) { message = L"Downloading version " + wide(update->version) + L"... " + std::to_wstring(w) + L"%"; InvalidateRect(h, 0, 0); } return 0;
    case FETCHED: {                                                            // the newer installer goes on in place of this one
        std::unique_ptr<Job> j((Job*)l); std::wstring a = (j->t.profile ? L"/profile \"" : L"/game \"") + j->t.at.wstring() + L"\" /start"; busy = false;
        if (j->ok && (INT_PTR)ShellExecuteW(h, L"open", j->program.c_str(), a.c_str(), 0, SW_SHOW) > 32) { DestroyWindow(h); return 0; }
        update.reset(); tell(j->ok ? "The new installer could not be started." : j->text, true, L"Back", choose, (new std::wstring(L"Install " + wide(pack.version)))->c_str(), [t = j->t] { begin({ t, true }); }); return 0; }
    case DONE: {
        std::unique_ptr<Job> j((Job*)l); busy = false; InvalidateRect(list, 0, 0);
        if (!j->ok) tell(j->text, true, L"Back", choose, L"Try again", [k = Job{ j->t, j->in, j->any_game }] { begin(k); });
        else if (j->in && runtime_missing()) tell(j->text + "\n\nMicrosoft's Visual C++ Runtime is also required and is not installed.", false, L"Close", [] { DestroyWindow(win); }, L"Download",
            [] { ShellExecuteW(win, L"open", L"https://aka.ms/vs/17/release/vc_redist.x64.exe", 0, 0, SW_SHOW); });
        else tell(j->text, false, L"Back", choose, L"Close", [] { DestroyWindow(win); });
        return 0; }
    case WM_CLOSE: if (!busy) DestroyWindow(h); return 0;
    case WM_DESTROY: PostQuitMessage(0); return 0;
    }
    return DefWindowProcW(h, m, w, l);
}

int WINAPI wWinMain(HINSTANCE inst, HINSTANCE, PWSTR, int) {
    int argc; PWSTR* argv = CommandLineToArgvW(GetCommandLineW(), &argc);
    std::optional<Target> given; std::wstring updates = RELEASES; bool quiet = false, remove = false, now = false; fs::path log;
    for (int i = 1; i < argc; i++) {
        std::wstring a = argv[i]; bool more = i + 1 < argc;
        if (a == L"/quiet") quiet = true; else if (a == L"/uninstall") remove = true; else if (a == L"/start") now = true;
        else if (a == L"/updates" && more) updates = argv[++i];
        else if (a == L"/log" && more) log = argv[++i];
        else if (a == L"/game" && more) given = Target{ L"Game folder", false, argv[++i] };
        else if (a == L"/profile" && more) given = Target{ L"Mod manager profile", true, argv[++i] };
    }
    auto say = [&](const std::string& s) { if (!log.empty()) { std::ofstream f(log, std::ios::binary); f << s << "\n"; } };
    std::string wrong;
    try {
        pack = payload();
        if (given) {
            fs::path at = given->profile ? profile_mods(given->at) : game_folder(given->at);
            if (at.empty()) throw Problem(given->profile ? utf8(given->at) + " is not a mod manager profile." : "Voices of the Void was not found in " + utf8(given->at) + ".");
            given->at = at;
        }
        if (quiet) {
            if (!given) throw Problem("Specify a location with /game or /profile.");
            say(remove ? uninstall(*given) : install(pack, {}, *given) + (other_game({}, *given) ? "\n\n" + OTHER_GAME : "")); return 0;
        }
    } catch (const std::exception& e) { wrong = e.what(); say(wrong); if (quiet) return 1; }
    if (pack.version.empty()) { MessageBoxW(0, L"The installer is corrupted. Download it again.", L"Voices of the Void Multiplayer", MB_ICONERROR); return 1; }
    CoInitializeEx(0, COINIT_APARTMENTTHREADED);

    INITCOMMONCONTROLSEX ic{ sizeof ic, ICC_STANDARD_CLASSES }; InitCommonControlsEx(&ic);
    HDC dc = GetDC(0); dpi = GetDeviceCaps(dc, LOGPIXELSY); ReleaseDC(0, dc);
    if (HRSRC r = FindResourceW(0, L"FONT", MAKEINTRESOURCEW(10))) { DWORD n = 0; AddFontMemResourceEx(LockResource(LoadResource(0, r)), SizeofResource(0, r), 0, &n); }
    auto make = [](int size) { return CreateFontW(-px(size), 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET, 0, 0, ANTIALIASED_QUALITY, FIXED_PITCH | FF_MODERN, L"Share Tech Mono"); };
    font = make(16); small_font = make(14); button_font = make(17); message_font = make(18); title_font = make(24);
    WNDCLASSW c{}; c.style = CS_DROPSHADOW; c.lpfnWndProc = proc; c.hInstance = inst; c.lpszClassName = L"VotVMPSetup"; c.hCursor = LoadCursorW(0, (LPCWSTR)IDC_ARROW); c.hIcon = LoadIconW(inst, MAKEINTRESOURCEW(1)); RegisterClassW(&c);
    win = CreateWindowExW(WS_EX_CONTROLPARENT | WS_EX_APPWINDOW, c.lpszClassName, L"Voices of the Void Multiplayer Setup", WS_POPUP | WS_SYSMENU | WS_MINIMIZEBOX | WS_CLIPCHILDREN,
        (GetSystemMetrics(SM_CXSCREEN) - px(W)) / 2, (GetSystemMetrics(SM_CYSCREEN) - px(H)) / 2, px(W), px(H), 0, 0, inst, 0);
    auto add = [&](const wchar_t* cls, const wchar_t* label, DWORD style, int x, int y, int w, int h, int id) {
        HWND b = CreateWindowExW(0, cls, label, WS_CHILD | WS_TABSTOP | style, px(x), px(y), px(w), px(h), win, (HMENU)(INT_PTR)id, inst, 0); SendMessageW(b, WM_SETFONT, (WPARAM)font, 1); return b; };
    list = add(L"LISTBOX", L"Install location", WS_VSCROLL | LBS_NOTIFY | LBS_NOINTEGRALHEIGHT | LBS_OWNERDRAWFIXED | LBS_HASSTRINGS, 24, 94, W - 48, 174, LIST); SetWindowTheme(list, L"DarkMode_Explorer", 0);
    for (auto& [id, s, x, w] : { std::tuple{ (int)BROWSE, L"Browse...", 22, 118 }, std::tuple{ (int)REMOVE, L"Remove", 148, 96 }, std::tuple{ (int)SECOND, L"Close", W - 286, 106 }, std::tuple{ (int)FIRST, L"Install", W - 172, 150 } })
        SetWindowSubclass(add(L"BUTTON", s, BS_OWNERDRAW, x, 344, w, 34, id), hover, 1, 0);
    choose();
    if (given && wrong.empty()) { picked = true; select(add_target(*given)); }
    std::thread([] { try { find_targets([](const Target& t) { PostMessageW(win, FOUND, 0, (LPARAM) new Target(t)); }); } catch (const std::exception&) {} PostMessageW(win, SEARCHED, 0, 0); }).detach();
    if (!now && updates != L"none") { checking = true; std::thread([updates] { Update* u = 0; try { if (auto n = look_for_update(updates, pack.version)) u = new Update(*n); } catch (const std::exception&) {} PostMessageW(win, CHECKED, 0, (LPARAM)u); }).detach(); }
    ShowWindow(win, SW_SHOW); SetForegroundWindow(win);
    if (!wrong.empty()) tell(wrong, true); else if (given && now) start(!remove); else SetFocus(item(FIRST));
    MSG m; while (GetMessageW(&m, 0, 0, 0) > 0) if (!IsDialogMessageW(win, &m)) { TranslateMessage(&m); DispatchMessageW(&m); }
    return 0;
}
