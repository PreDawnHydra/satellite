#include "reflect.hpp"

#include <chrono>

#include "voice.hpp"
#include "voice_device.hpp"

// Declared here: windows.h and the engine's headers do not get along.
namespace win
{
    extern "C" __declspec(dllimport) void* __stdcall GetForegroundWindow();
    extern "C" __declspec(dllimport) unsigned long __stdcall GetWindowThreadProcessId(void*, unsigned long*);
    extern "C" __declspec(dllimport) unsigned long __stdcall GetCurrentProcessId();
    extern "C" __declspec(dllimport) short __stdcall GetAsyncKeyState(int);
    extern "C" __declspec(dllimport) unsigned int __stdcall MapVirtualKeyW(unsigned int, unsigned int);
    extern "C" __declspec(dllimport) int __stdcall GetKeyNameTextW(long, wchar_t*, int);
    struct Rect { long left, top, right, bottom; }; struct Point { long x, y; };
    extern "C" __declspec(dllimport) int __stdcall ClipCursor(const Rect*);
    extern "C" __declspec(dllimport) int __stdcall GetClipCursor(Rect*);
    extern "C" __declspec(dllimport) int __stdcall GetClientRect(void*, Rect*);
    extern "C" __declspec(dllimport) int __stdcall ClientToScreen(void*, Point*);
    extern "C" __declspec(dllimport) int __stdcall SetCursorPos(int, int);
    extern "C" __declspec(dllimport) int __stdcall GetSystemMetrics(int);
}

namespace
{
    using namespace votvmp::voice;

    struct Voices { Engine engine; Devices devices{engine}; Acoustics acoustics{static_cast<uint32_t>(clock_ms())}; };
    std::unique_ptr<Voices> g_voice;
    struct Place { V3 at; float volume{1}; int kind{0}; };           // kind: 0 somewhere, 1 from nowhere (among the dead), 2 there is water between
    std::map<int, Place> g_places;
    std::string g_mic_file, g_out_file;
    bool g_files = false;

    Voices& voices() { if (!g_voice) { g_voice = std::make_unique<Voices>(); if (g_files) g_voice->devices.files(g_mic_file, g_out_file); } return *g_voice; }

    // ---- rays through the game's world ------------------------------------------------------------------------
    // The engine's own LineTraceSingle, with everything looked up once: this runs up to twenty times a frame.
    class Rays
    {
      public:
        std::vector<UObject*> ignored;                               // the players' bodies and what they sit on
        long done{0}, passed{0};

        bool ready(UObject* context)
        {
            UObject* lib = default_object(L"/Script/Engine.Default__KismetSystemLibrary");
            if (!lib || !context) return false;
            if (lib != m_lib)
            {
                m_lib = nullptr; m_fn = lib->GetFunctionByNameInChain(STR("LineTraceSingle"));
                if (!m_fn) return false;
                m_block.assign(static_cast<size_t>(m_fn->GetPropertiesSize()) + 64, 0);
                FStructProperty* hit = nullptr;
                m_context = m_start = m_end = m_ignore = m_result = m_at = m_normal = m_component = m_inside = m_physical = nullptr;
                for (FProperty* p : TFieldRange<FProperty>(m_fn, EFieldIterationFlags::None))
                {
                    if (!p->HasAnyPropertyFlags(CPF_Parm)) continue;
                    auto name = p->GetName(); uint8_t* at = p->ContainerPtrToValuePtr<uint8_t>(m_block.data());
                    if (name == STR("WorldContextObject")) m_context = at;
                    else if (name == STR("Start")) m_start = at;
                    else if (name == STR("End")) m_end = at;
                    else if (name == STR("ActorsToIgnore")) m_ignore = at;
                    else if (name == STR("OutHit")) { hit = CastField<FStructProperty>(p); m_hit = at; m_hit_size = static_cast<size_t>(p->GetSize()); }
                    else if (name == STR("ReturnValue")) m_result = at;
                }
                if (!hit) return false;
                for (FProperty* f : TFieldRange<FProperty>(hit->GetStruct().Get(), EFieldIterationFlags::IncludeSuper))
                {
                    auto name = f->GetName(); uint8_t* at = f->ContainerPtrToValuePtr<uint8_t>(m_hit);
                    if (name == STR("ImpactPoint")) m_at = at;
                    else if (name == STR("ImpactNormal")) m_normal = at;
                    else if (name == STR("Component")) m_component = at;
                    else if (name == STR("PhysMaterial")) m_physical = at;
                    else if (name == STR("bStartPenetrating")) { m_inside = at; m_inside_flag = CastField<FBoolProperty>(f); }
                }
                if (!m_context || !m_start || !m_end || !m_ignore || !m_result || !m_at || !m_normal || !m_component || !m_inside_flag) return false;
                m_lib = lib;
            }
            std::memcpy(m_context, &context, sizeof context);
            return true;
        }

        // made: of what (voice_materials.hpp). The game gives every surface a physical material and names them after what they are.
        bool operator()(V3 a, V3 b, V3& at, V3& normal, uint8_t& made)
        {
            Vec from{a.x * 100, a.y * 100, a.z * 100}, to{b.x * 100, b.y * 100, b.z * 100};
            const float whole = (b - a).len(); float in = 0, beyond = 0;
            const size_t usual = ignored.size();
            bool hit = false;
            for (int tries = 0; tries < 5; ++tries)
            {
                std::memcpy(m_start, &from, sizeof from); std::memcpy(m_end, &to, sizeof to);
                struct { UObject** data; int32 num, max; } list{ignored.data(), static_cast<int32>(ignored.size()), static_cast<int32>(ignored.size())};
                std::memcpy(m_ignore, &list, sizeof list);           // ours: the engine only reads it
                std::memset(m_hit, 0, m_hit_size); *m_result = 0;
                m_lib->ProcessEvent(m_fn, m_block.data()); ++done;
                hit = *m_result != 0;
                if (!hit) break;
                UObject* part = component();
                // things that are carried about, vehicles and bodies are no walls; and who is inside of something is not shut in by it
                bool inside = m_inside_flag->GetPropertyValue(m_inside);
                made = kind(object(m_physical));
                if (part && !inside && !loose(part) && made == static_cast<uint8_t>(Made::Open))
                {   // a fence or a grate stops no sound: on behind it
                    Vec p; std::memcpy(&p, m_at, sizeof p); in = (V3{p.x, p.y, p.z} * 0.01f - a).len() + 0.06f; if (in >= whole) { hit = false; break; }
                    const V3 q = a + (b - a) * (in / whole); from = {q.x * 100, q.y * 100, q.z * 100}; hit = false; beyond = in; continue;
                }
                if (!part || (!inside && !loose(part))) break;
                if (!loose(part))
                {   // inside of a part of a building: a little farther on. Never past the building itself, that is one thing with all its walls.
                    in += 0.3f; if (in >= whole || in > beyond + 1) break;
                    const V3 p = a + (b - a) * (in / whole); from = {p.x * 100, p.y * 100, p.z * 100}; hit = false; continue;
                }
                UObject* owner = part->GetOuterPrivate();
                if (!owner) break;
                ignored.push_back(owner); ++passed; hit = false;
            }
            ignored.resize(usual);
            struct { void* a; int32 b, c; } none{}; std::memcpy(m_ignore, &none, sizeof none);
            if (!hit) return false;
            Vec p, n; std::memcpy(&p, m_at, sizeof p); std::memcpy(&n, m_normal, sizeof n);
            at = V3{p.x, p.y, p.z} * 0.01f; normal = {n.x, n.y, n.z};
            if (normal.dot(b - a) > 0) normal = normal * -1;
            return true;
        }
        void forget() { m_kinds.clear(); }
        UObject* last_hit() { return m_lib ? component() : nullptr; }

      private:
        std::map<UObject*, uint8_t> m_kinds;                             // materials are few and stay loaded
        uint8_t kind(UObject* material)
        {
            if (!material) return 0;
            auto [it, fresh] = m_kinds.try_emplace(material, uint8_t{0});
            if (fresh) it->second = kind_of(to_utf8(material->GetName()));
            return it->second;
        }
        UObject* component() { return object(m_component); }
        UObject* object(const uint8_t* where)
        {
            if (!where) return nullptr;
            struct { int32 index, serial; } weak; std::memcpy(&weak, where, sizeof weak);
            if (weak.index < 0 || weak.serial == 0) return nullptr;
            FUObjectItem* slot = UObjectArray::IndexToObject(weak.index);
            if (!slot || slot->IsUnreachable()) return nullptr;
            return *reinterpret_cast<UObject* const*>(slot);
        }
        bool loose(UObject* part)
        {
            if (m_kind_at < 0)
            {
                auto* body = CastField<FStructProperty>(part->GetPropertyByNameInChain(L"BodyInstance"));
                if (!body) return false;
                for (FProperty* f : TFieldRange<FProperty>(body->GetStruct().Get(), EFieldIterationFlags::IncludeSuper))
                    if (f->GetName() == STR("ObjectType")) m_kind_at = body->GetOffset_Internal() + f->GetOffset_Internal();
                if (m_kind_at < 0) return false;
            }
            const uint8_t kind = reinterpret_cast<const uint8_t*>(part)[m_kind_at];
            return kind == 2 || kind == 5 || kind == 6 || kind == 7;     // ECC_Pawn, PhysicsBody, Vehicle, Destructible
        }
        UObject* m_lib{}; UFunction* m_fn{};
        std::vector<uint8_t> m_block;
        uint8_t *m_context{}, *m_start{}, *m_end{}, *m_ignore{}, *m_result{}, *m_hit{}, *m_at{}, *m_normal{}, *m_component{}, *m_inside{}, *m_physical{};
        FBoolProperty* m_inside_flag{};
        size_t m_hit_size{0}; int32 m_kind_at{-1};
    };
    Rays g_rays;

    // ---- keys ---------------------------------------------------------------------------------------------------
    bool in_front() { unsigned long owner = 0; win::GetWindowThreadProcessId(win::GetForegroundWindow(), &owner); return owner == win::GetCurrentProcessId(); }
    bool held(int code) { return code > 0 && code < 255 && (win::GetAsyncKeyState(code) & 0x8000); }
    std::string key_name(int code)
    {
        switch (code)
        {
        case 1: return "Left mouse"; case 2: return "Right mouse"; case 4: return "Middle mouse"; case 5: return "Mouse 4"; case 6: return "Mouse 5";
        case 0x14: return "Caps Lock"; case 0xA0: return "Left Shift"; case 0xA1: return "Right Shift"; case 0xA2: return "Left Ctrl"; case 0xA3: return "Right Ctrl";
        case 0xA4: return "Left Alt"; case 0xA5: return "Right Alt"; case 0x20: return "Space"; case 0x13: return "Pause"; case 0x90: return "Num Lock";
        case 0x21: return "Page Up"; case 0x22: return "Page Down"; case 0x23: return "End"; case 0x24: return "Home"; case 0x25: return "Left"; case 0x26: return "Up"; case 0x27: return "Right"; case 0x28: return "Down";
        case 0x2D: return "Insert"; case 0x2E: return "Delete";
        default: break;
        }
        if ((code >= '0' && code <= '9') || (code >= 'A' && code <= 'Z')) return std::string(1, static_cast<char>(code));
        if (code >= 0x60 && code <= 0x69) return "Num " + std::to_string(code - 0x60);
        if (code >= 0x70 && code <= 0x87) return "F" + std::to_string(code - 0x6F);
        wchar_t name[64]{}; int n = win::GetKeyNameTextW(static_cast<long>(win::MapVirtualKeyW(static_cast<unsigned>(code), 0) << 16), name, 64);
        return n > 0 ? to_utf8(std::wstring(name, static_cast<size_t>(n))) : "Key " + std::to_string(code);
    }

    Ears ears_from(float pitch, float yaw, float roll)               // same formulas as FRotationMatrix
    {
        const float k = PI / 180, sp = std::sin(pitch * k), cp = std::cos(pitch * k), sy = std::sin(yaw * k), cy = std::cos(yaw * k), sr = std::sin(roll * k), cr = std::cos(roll * k);
        return {{cp * cy, cp * sy, sp}, {sr * sp * cy - cr * sy, sr * sp * sy + cr * cy, -sr * cp}, {-(cr * sp * cy + sr * sy), cy * sr - cr * sp * sy, cr * cp}};
    }
    // Water takes nearly everything but a dull mumble.
    void drown(Hearing& h)
    {
        for (Arrival* a : {&h.straight, &h.around}) { a->gain *= 0.35f; a->cutoff = std::min(a->cutoff, 420.0f); }
        h.echoes.clear(); h.room_gain *= 0.2f;
    }
    float number(const Lua& l) { return static_cast<float>(l.get_number()); }
}

namespace votvmp
{
    void voice_shutdown() { g_voice.reset(); g_places.clear(); }

    void register_voice_api(const Lua& lua)
    {
        // VotVMPVoice_Files(microphone, speakers)   tests: raw sound files instead of devices. Before anything else.
        lua.register_function("VotVMPVoice_Files", [](const Lua& l) -> int {
            g_mic_file = std::string(l.get_string()); g_out_file = std::string(l.get_string()); g_files = true; voice_shutdown(); return 0;
        });
        // VotVMPVoice_Set(what, number)
        lua.register_function("VotVMPVoice_Set", [](const Lua& l) -> int {
            std::string what(l.get_string()); float v = number(l); Engine& e = voices().engine;
            if (what == "mode") e.mode(static_cast<Mode>(std::clamp(static_cast<int>(v), 0, 2)));
            else if (what == "boost") e.boost(v);
            else if (what == "sensitivity") e.sensitivity(v);
            else if (what == "volume") e.volume(v);
            else if (what == "usual") e.usual(std::clamp(v, -80.0f, 0.0f));
            else if (what == "clean") e.clean(v != 0);
            else if (what == "own") e.own(v);
            else if (what == "snow") voices().acoustics.set.snow = v != 0;
            else if (what == "myself") e.hear_myself(v != 0);
            else if (what == "online") { e.online(v != 0); if (v == 0) { e.forget_all(); voices().acoustics.clear(); g_places.clear(); g_rays.forget(); } }
            else if (what == "key") e.key(v != 0);
            if (e.wants_microphone() || e.wants_speakers()) voices().devices.start();
            return 0;
        });
        // VotVMPVoice_Choose(microphone, id)   "" = the usual one
        lua.register_function("VotVMPVoice_Choose", [](const Lua& l) -> int { bool mic = l.get_bool(); voices().devices.choose(mic, std::string(l.get_string())); return 0; });
        // VotVMPVoice_List(microphone) -> "id<tab>name" lines. Takes a moment.
        lua.register_function("VotVMPVoice_List", [](const Lua& l) -> int {
            std::string s; for (auto& d : voices().devices.list(l.get_bool())) { for (char& c : d.name) if (c == '\t' || c == '\n' || c == '\r') c = ' '; s += d.id + "\t" + d.name + "\n"; }
            l.set_string(s); return 1;
        });
        // VotVMPVoice_State() -> talking, level dB, dB it takes, usual loudness dB, microphone open, speakers open, what is wrong with either
        lua.register_function("VotVMPVoice_State", [](const Lua& l) -> int {
            Voices& v = voices();
            l.set_bool(v.engine.talking()); l.set_number(v.engine.level()); l.set_number(v.engine.need()); l.set_number(v.engine.usual());
            l.set_bool(v.devices.open(true)); l.set_bool(v.devices.open(false)); l.set_string(v.devices.problem(true)); l.set_string(v.devices.problem(false));
            return 8;
        });
        // VotVMPVoice_Take() -> number, flags, data   (nothing when there is nothing)
        lua.register_function("VotVMPVoice_Take", [](const Lua& l) -> int {
            Packet p; if (!g_voice || !g_voice->engine.take(p)) return 0;
            l.set_integer(p.seq); l.set_integer(p.flags); l.set_string(p.data.data(), p.data.size()); return 3;
        });
        // VotVMPVoice_Receive(player, number, flags, data, #data)
        lua.register_function("VotVMPVoice_Receive", [](const Lua& l) -> int {
            int id = static_cast<int>(l.get_integer()); Packet p;
            p.seq = static_cast<uint16_t>(l.get_integer()); p.flags = static_cast<uint8_t>(l.get_integer());
            const char* d = l.get_string().data(); int64_t n = l.get_integer();
            if (n > 0 && n <= LARGEST) { p.data.assign(d, static_cast<size_t>(n)); voices().engine.receive(id, std::move(p), clock_ms()); }
            return 0;
        });
        // VotVMPVoice_Active() -> two bytes for each player heard just now: number, 1 = talking at this moment
        lua.register_function("VotVMPVoice_Active", [](const Lua& l) -> int {
            std::string s;
            if (g_voice) { double now = clock_ms(); for (int id : g_voice->engine.active(now)) { s += static_cast<char>(id); s += static_cast<char>(g_voice->engine.speaking(id, now)); } }
            l.set_string(s.data(), s.size()); return 1;
        });
        // VotVMPVoice_Place(player, x, y, z, volume, kind)   for each of the active ones, every frame
        lua.register_function("VotVMPVoice_Place", [](const Lua& l) -> int {
            int id = static_cast<int>(l.get_integer()); Place p;
            p.at.x = number(l) * 0.01f; p.at.y = number(l) * 0.01f; p.at.z = number(l) * 0.01f; p.volume = number(l); p.kind = static_cast<int>(l.get_integer());
            g_places[id] = p; return 0;
        });
        // VotVMPVoice_Frame(any actor, x, y, z, pitch, yaw, roll of the listener's head, ignored actor, ...) -> rays, microseconds
        // Uses up what VotVMPVoice_Place told.
        lua.register_function("VotVMPVoice_Frame", [](const Lua& l) -> int {
            auto began = std::chrono::steady_clock::now();
            auto* world = reinterpret_cast<UObject*>(l.get_integer());
            V3 at; at.x = number(l) * 0.01f; at.y = number(l) * 0.01f; at.z = number(l) * 0.01f;
            float pitch = number(l), yaw = number(l), roll = number(l);
            g_rays.ignored.clear();
            while (l.is_integer()) if (auto* o = reinterpret_cast<UObject*>(l.get_integer())) g_rays.ignored.push_back(o);
            if (!g_voice) return 0;
            Voices& v = *g_voice; long before = g_rays.done;
            v.engine.ears(ears_from(pitch, yaw, roll));
            static std::map<int, bool> known;                        // who the acoustics know of
            for (auto it = known.begin(); it != known.end();) { auto p = g_places.find(it->first); if (p == g_places.end() || p->second.kind == 1) { v.acoustics.quiet(it->first); it = known.erase(it); } else ++it; }
            v.acoustics.myself(v.engine.answers());
            for (auto& [id, p] : g_places) if (p.kind != 1) { v.acoustics.talker(id, p.at); known[id] = true; }
            if (g_rays.ready(world)) v.acoustics.step(at, [](V3 a, V3 b, V3& hit, V3& n, uint8_t& made) { return g_rays(a, b, hit, n, made); });
            for (auto& [id, p] : g_places)
            {
                Hearing h; if (p.kind != 1) h = v.acoustics.hear(id);
                if (p.kind == 2) drown(h);
                v.engine.place(id, h, p.kind == 1, p.volume);
            }
            v.engine.own_room(v.acoustics.hear_myself(v.engine.late()));
            g_places.clear();
            l.set_integer(g_rays.done - before);
            l.set_integer(std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now() - began).count());
            return 2;
        });
        // VotVMPVoice_Forget(player)
        lua.register_function("VotVMPVoice_Forget", [](const Lua& l) -> int { int id = static_cast<int>(l.get_integer()); if (g_voice) { g_voice->engine.forget(id); g_voice->acoustics.quiet(id); } g_places.erase(id); return 0; });
        // VotVMPVoice_Story(player) -> how the line was; how this player is heard: clear, gain straight, cutoff, gain round, length round, ring seconds, room gain
        lua.register_function("VotVMPVoice_Story", [](const Lua& l) -> int {
            int id = static_cast<int>(l.get_integer()); if (!g_voice) return 0;
            Hearing h = g_voice->acoustics.hear(id);
            l.set_string(g_voice->engine.story());
            for (float f : {g_voice->acoustics.clearness(id), h.straight.gain, h.straight.cutoff, h.around.gain, h.around.length, h.here.middle(), h.room_gain}) l.set_number(f);
            return 8;
        });
        // VotVMPVoice_Room() -> the room around the listener: seconds it rings for each octave, loudness, metres across, share that is open   (tests)
        lua.register_function("VotVMPVoice_Room", [](const Lua& l) -> int {
            if (!g_voice) return 0;
            const Space& s = g_voice->acoustics.here(); const Ring r = s.ring();
            for (float f : r.seconds) l.set_number(f);
            l.set_number(s.loud()); l.set_number(s.free_path); l.set_number(s.open); return BANDS + 3;
        });
        // VotVMPVoice_Answers() -> is the room to be looked at for one's own voice
        lua.register_function("VotVMPVoice_Answers", [](const Lua& l) -> int { l.set_bool(g_voice && g_voice->engine.answers()); return 1; });
        // VotVMPVoice_Own() -> what the room makes of one's own voice: seconds it rings, how loud, echoes ("late gain" each); seconds from mouth to ears
        lua.register_function("VotVMPVoice_Own", [](const Lua& l) -> int {
            if (!g_voice) return 0;
            Hearing h = g_voice->acoustics.hear_myself(g_voice->engine.late()); std::string s;
            for (auto& e : h.echoes) s += std::to_string(e.delay) + " " + std::to_string(e.gain) + "; ";
            l.set_number(h.here.middle()); l.set_number(h.room_gain); l.set_string(s); l.set_number(g_voice->engine.late()); return 4;
        });
        // VotVMPVoice_Ray(any actor, x, y, z, x, y, z) -> centimetres to what is hit, its full name   (tests)
        lua.register_function("VotVMPVoice_Ray", [](const Lua& l) -> int {
            auto* world = reinterpret_cast<UObject*>(l.get_integer()); V3 a, b, at, n; uint8_t made = 0;
            for (float* f : {&a.x, &a.y, &a.z, &b.x, &b.y, &b.z}) *f = number(l) * 0.01f;
            if (!g_rays.ready(world) || !g_rays(a, b, at, n, made)) return 0;
            UObject* o = g_rays.last_hit(); l.set_number((at - a).len() * 100); l.set_string(o ? to_utf8(o->GetFullName()) : "?"); l.set_integer(made); return 3;
        });
        // VotVMPInput_Held(code) -> is this key or mouse button down, while the game is the window in front
        lua.register_function("VotVMPInput_Held", [](const Lua& l) -> int { int code = static_cast<int>(l.get_integer()); l.set_bool(held(code) && in_front()); return 1; });
        // VotVMPInput_Cursor(what)   0: the pointer may leave the window. 1: put it back to the middle, unless Alt or the Windows key is down
        lua.register_function("VotVMPInput_Cursor", [](const Lua& l) -> int {
            if (l.get_integer() == 0)
            {
                win::Rect r{}; constexpr int WIDTH = 78, HEIGHT = 79;          // of all screens together
                if (win::GetClipCursor(&r) && (r.right - r.left < win::GetSystemMetrics(WIDTH) || r.bottom - r.top < win::GetSystemMetrics(HEIGHT))) win::ClipCursor(nullptr);
                return 0;
            }
            if (!in_front() || held(0x12) || held(0x5B) || held(0x5C)) return 0;
            void* w = win::GetForegroundWindow(); win::Rect r{}; if (!win::GetClientRect(w, &r)) return 0;
            win::Point p{(r.right - r.left) / 2, (r.bottom - r.top) / 2}; if (win::ClientToScreen(w, &p)) win::SetCursorPos(p.x, p.y);
            return 0;
        });
        // VotVMPInput_Any() -> the code of a key that is down, or 0. Of Shift, Ctrl and Alt the left or right one.
        lua.register_function("VotVMPInput_Any", [](const Lua& l) -> int {
            int found = 0;
            if (in_front()) for (int code = 1; code < 255 && !found; ++code) if (code != 0x10 && code != 0x11 && code != 0x12 && held(code)) found = code;
            l.set_integer(found); return 1;
        });
        // VotVMPInput_Name(code) -> what is written on the key
        lua.register_function("VotVMPInput_Name", [](const Lua& l) -> int { l.set_string(key_name(static_cast<int>(l.get_integer()))); return 1; });
    }
}
