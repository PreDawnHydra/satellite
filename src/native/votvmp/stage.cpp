#include "stage.hpp"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <random>
#include <fstream>
#include <map>
#include <thread>
#include <unordered_set>

#include "reflect.hpp"

namespace
{
    // What a script is pointed at to make it do nothing: "return, no value".
    uint8_t g_nothing[] = {0x04, 0x0B, 0x53, 0x53};

    // ---- which part of an actor is reported -------------------------------------------------------------------
    enum class Kind : uint8_t { Bool, Plain, Name, Object, Text };
    struct Field { FProperty* p; Kind kind; int32 size; bool lasting; };   // lasting: still true for a script that starts afresh
    // What a creature is (given when it was made) and how hurt it is stays; what it was in the middle of does not:
    // "busy attacking" without the attack behind it would leave it standing there for good.
    bool lasting(FProperty* p)
    {
        if (p->HasAnyPropertyFlags(CPF_ExposeOnSpawn)) return true;
        auto n = p->GetName();
        for (auto& c : n) c = static_cast<wchar_t>(towlower(c));
        for (const wchar_t* w : {L"health", L"key", L"hostile", L"type", L"variant", L"skin", L"color", L"name", L"tier", L"level"}) if (n.find(w) != std::wstring::npos) return true;
        return n == L"hp";
    }
    using Layout = std::vector<Field>;
    std::unordered_map<UObject*, Layout> g_layouts;
    std::vector<std::wstring> g_deep;                      // classes whose lists and records are reported too; set once

    struct Actor
    {
        UObject* a;
        FUObjectItem* slot;
        bool husk;
        std::unordered_map<uint16_t, std::string> sent;    // field number -> value last reported
    };
    std::unordered_map<uint32_t, Actor> g_actors;
    std::unordered_map<UObject*, uint32_t> g_by_actor;     // of the living only
    std::unordered_set<UObject*> g_husks;
    std::unordered_map<UObject*, bool> g_quiet;            // functions a husk still answers
    std::unordered_map<UObject*, bool> g_forward;          // functions a husk passes on to its owner
    std::unordered_map<UObject*, bool> g_idle_class;       // classes whose scripts do not run on this copy
    std::vector<std::wstring> g_idle_names;
    std::vector<std::wstring> g_living;                    // saved classes that act by themselves; set once, for good
    std::unordered_set<UObject*> g_echoes;                 // see VotVMPStage_Spawn
    std::vector<UObject*> g_discard;
    std::unordered_set<std::wstring> g_aware;              // classes whose scripts look up the player
    std::unordered_map<UObject*, bool> g_aware_class;
    std::unordered_map<UObject*, bool> g_trigger;          // functions that start a level actor
    bool g_deflect = false;                                // host: what looks for a player is started where the lot falls
    std::vector<UObject*> g_taken;                         // functions that are reported instead of run
    std::string g_news;
    uint32_t g_next = 1;
    bool g_on = false, g_making_husk = false, g_bypass = false, g_looped = false;
    unsigned long g_thread = 0;
    UObject* g_dying = nullptr;
    bool g_keep_playing = false;
    FName g_name_end, g_name_load, g_name_drop;
    UObject *g_load_level = nullptr, *g_lib_end = nullptr;
    uint64_t g_calls = 0;                                  // script calls since the mod last looked
    struct Running { UObject* object; UObject* fn; };
    // What the player of this copy does with a husk only for themself, such as opening its inventory: runs here, not at the owner's.
    struct OwnUse { std::wstring cls, fn; int action; };   // action: only this choice of the menu, or -1
    std::vector<OwnUse> g_own_uses;                        // set once
    Running g_own{};                                       // the one running now
    bool g_visitor = false;                                // the owner's copy runs what another player did: no screens and hints here
    std::vector<Running> g_running;

    UObject* class_of(UObject* o) { return reinterpret_cast<UObject*>(o->GetClassPrivate()); }
    std::wstring path_of(UObject* o) { auto n = o->GetFullName(); auto i = n.find(L' '); return i == std::wstring::npos ? n : n.substr(i + 1); }
    bool starts(const std::wstring& s, const wchar_t* with) { return s.compare(0, wcslen(with), with) == 0; }

    bool alive(const Actor& t) { return t.slot && *reinterpret_cast<UObject* const*>(t.slot) == t.a && !t.slot->IsUnreachable(); }
    Actor* find(uint32_t h)
    {
        auto it = g_actors.find(h);
        return it != g_actors.end() && alive(it->second) ? &it->second : nullptr;
    }
    Actor* arg(const Lua& l) { return find(static_cast<uint32_t>(l.get_integer())); }

    const Layout& layout_of(UObject* actor)
    {
        UObject* cls = class_of(actor);
        auto it = g_layouts.find(cls);
        if (it != g_layouts.end()) return it->second;
        Layout out;
        bool deep = false;
        for (UStruct* s = static_cast<UStruct*>(cls); s; s = s->GetSuperStruct()) deep = deep || std::find(g_deep.begin(), g_deep.end(), s->GetName()) != g_deep.end();
        for (UStruct* s = static_cast<UStruct*>(cls); s && starts(path_of(s), L"/Game/"); s = s->GetSuperStruct())
            for (FProperty* p : TFieldRange<FProperty>(s, EFieldIterationFlags::None))
            {
                if (out.size() >= 4000) break;
                if (p->GetArrayDim() != 1) continue;
                const bool given = p->HasAnyPropertyFlags(CPF_ExposeOnSpawn);      // by whoever made it: some do not even start without
                if (CastField<FBoolProperty>(p)) out.push_back({p, Kind::Bool, 1, lasting(p)});
                else if (CastField<FNumericProperty>(p) || CastField<FEnumProperty>(p)) out.push_back({p, Kind::Plain, p->GetSize(), lasting(p)});
                else if (CastField<FNameProperty>(p)) out.push_back({p, Kind::Name, 0, lasting(p)});
                else if (auto* st = CastField<FStructProperty>(p))
                {
                    const auto n = st->GetStruct()->GetName();
                    const auto before = out.size();
                    for (const wchar_t* ok : {L"Vector", L"Rotator", L"LinearColor", L"Color", L"Vector2D", L"Quat", L"Transform", L"IntVector"})
                        if (n == ok) out.push_back({p, Kind::Plain, p->GetSize(), lasting(p)});
                    if ((deep || given) && out.size() == before && p->GetName() != L"UberGraphFrame") out.push_back({p, Kind::Text, 0, true});
                }
                else if ((deep || given) && (CastField<FArrayProperty>(p) || p->GetClass().GetName() == L"StrProperty" || p->GetClass().GetName() == L"TextProperty")) out.push_back({p, Kind::Text, 0, true});
                else if (p->GetClass().GetName() == L"ObjectProperty") out.push_back({p, Kind::Object, 8, lasting(p)});
            }
        return g_layouts.emplace(cls, std::move(out)).first->second;
    }

    // ---- components -------------------------------------------------------------------------------------------
    // Looking a field up by name walks through every class above; the answer is always the same for a class.
    FProperty* prop_of(UObject* o, const wchar_t* name)
    {
        static std::unordered_map<UObject*, std::vector<std::pair<const wchar_t*, FProperty*>>> known;
        auto& list = known[class_of(o)];
        for (auto& [n, p] : list) if (n == name) return p;                 // the names are constants: the address will do
        FProperty* p = o->GetPropertyByNameInChain(name);
        list.push_back({name, p});
        return p;
    }
    template <typename T> T* field(UObject* o, const wchar_t* name)
    {
        FProperty* p = prop_of(o, name);
        return p && p->GetSize() >= static_cast<int32>(sizeof(T)) ? p->ContainerPtrToValuePtr<T>(o) : nullptr;
    }
    int bool_field(UObject* o, const wchar_t* name)
    {
        auto* p = CastField<FBoolProperty>(prop_of(o, name));
        return p ? p->GetPropertyValue(p->ContainerPtrToValuePtr<void>(o)) : -1;
    }
    bool is_asset(const std::wstring& path) { return (starts(path, L"/Game/") || starts(path, L"/Engine/")) && path.find(L':') == std::wstring::npos; }
    std::string asset(UObject* o)
    {
        if (!o) return "-";
        static std::unordered_map<UObject*, std::pair<FName, std::string>> known;
        auto it = known.find(o);
        if (it != known.end() && it->second.first == o->GetNamePrivate()) return it->second.second;
        auto p = path_of(o);
        std::string s = is_asset(p) ? to_utf8(p) : "";
        if (known.size() > 4096) known.clear();
        known[o] = {o->GetNamePrivate(), s};
        return s;
    }
    // An asset, or something that stands in the level and so has the same name on every copy.
    std::string reference(UObject* o)
    {
        auto p = path_of(o);
        if (is_asset(p)) return to_utf8(p);
        return p.find(L":PersistentLevel.") != std::wstring::npos && p.find(L"_C_21474") == std::wstring::npos && p.size() < 400 ? to_utf8(p) : "";
    }
    template <typename T> std::string raw(const T& v) { return std::string(reinterpret_cast<const char*>(&v), sizeof(T)); }

    enum Part : uint16_t { Whole = 0, Place = 1, Visible = 2, Hidden = 3, Active = 4, Mesh = 5, Bright = 6, Color = 7, Playing = 8, Montage = 9, Sim = 10 };

    UObject* call_object(UObject* o, const wchar_t* fn)
    {
        Call c(o, fn);
        if (!c) return nullptr;
        c.run();
        return c.get<UObject*>(L"ReturnValue");
    }

    bool is_sound(UObject* c)
    {
        static UObject* cls = nullptr;
        if (!cls) cls = default_object(L"/Script/Engine.AudioComponent");
        return cls && c && c->IsA(static_cast<UClass*>(cls));
    }
    void read_component(UObject* c, bool root, uint16_t base, bool full, const std::function<void(uint16_t, std::string&&)>& put)
    {
        if (auto* loc = field<Vec>(c, L"RelativeLocation"))
        {
            auto* rot = field<Vec>(c, L"RelativeRotation");
            auto* scale = field<Vec>(c, L"RelativeScale3D");
            if (rot && scale) put(base + Place, root ? raw(*scale) : raw(*loc) + raw(*rot) + raw(*scale));
            if (int v = bool_field(c, L"bVisible"); v >= 0) put(base + Visible, std::string(1, static_cast<char>(v)));
            if (int v = bool_field(c, L"bHiddenInGame"); v >= 0) put(base + Hidden, std::string(1, static_cast<char>(v)));
        }
        // sounds are told when they start (note_part), a glance now and then would miss short ones; only newcomers are told what is on
        if (int v = bool_field(c, L"bIsActive"); v >= 0 && (full || !is_sound(c))) put(base + Active, std::string(1, static_cast<char>(v)));
        for (const wchar_t* n : {L"SkeletalMesh", L"StaticMesh", L"Sound", L"Template"})
            if (auto** m = field<UObject*>(c, n)) { if (auto s = asset(*m); !s.empty()) put(base + Mesh, std::move(s)); break; }
        if (auto* v = field<float>(c, L"Intensity")) put(base + Bright, raw(*v));
        if (auto* v = field<uint32_t>(c, L"LightColor")) put(base + Color, raw(*v));
        if (auto** ai = field<UObject*>(c, L"AnimScriptInstance"); ai && *ai)
        {
            if (auto** now = field<UObject*>(*ai, L"CurrentAsset")) { if (auto s = asset(*now); s.size() > 1) put(base + Playing, std::move(s)); }
            auto s = asset(call_object(*ai, L"GetCurrentActiveMontage"));
            if (!s.empty()) put(base + Montage, std::move(s));
        }
    }

    UObject* load(const std::string& path)
    {
        return path.size() > 1 ? default_object(to_wide(path).c_str()) : nullptr;
    }
    template <typename T> void call_with(UObject* o, const wchar_t* fn, const wchar_t* param, const T& v)
    {
        Call c(o, fn);
        if (c && c.set(param, v)) c.run();
    }
    void call_switch(UObject* o, const wchar_t* fn, std::initializer_list<std::pair<const wchar_t*, bool>> args)
    {
        Call c(o, fn);
        if (!c) return;
        for (auto& [name, v] : args) c.set_bool(name, v);
        c.run();
    }

    void write_component(UObject* c, bool root, uint16_t part, const std::string& v)
    {
        auto on = !v.empty() && v[0];
        switch (part)
        {
        case Place:
            if (root ? v.size() != 12 : v.size() != 36) return;
            if (!root)
            {
                Call m(c, L"K2_SetRelativeLocationAndRotation");
                if (m) { Vec a, b; std::memcpy(&a, v.data(), 12); std::memcpy(&b, v.data() + 12, 12); m.set(L"NewLocation", a); m.set(L"NewRotation", b); m.set_bool(L"bTeleport", true); m.run(); }
            }
            { Vec s; std::memcpy(&s, v.data() + v.size() - 12, 12); call_with(c, L"SetRelativeScale3D", L"NewScale3D", s); }
            return;
        case Visible: return call_switch(c, L"SetVisibility", {{L"bNewVisibility", on}, {L"bPropagateToChildren", false}});
        case Hidden: return call_switch(c, L"SetHiddenInGame", {{L"NewHidden", on}, {L"bPropagateToChildren", false}});
        case Active:
            // things that would move the husk by themselves stay off
            if (c->GetPropertyByNameInChain(L"UpdatedComponent")) return;
            return call_switch(c, L"SetActive", {{L"bNewActive", on}, {L"bReset", on}});
        case Mesh:
            if (UObject* m = load(v))
            {
                if (c->GetPropertyByNameInChain(L"SkeletalMesh")) { Call k(c, L"SetSkeletalMesh"); if (k) { k.set(L"NewMesh", m); k.set_bool(L"bReinitPose", false); k.run(); } }
                else if (c->GetPropertyByNameInChain(L"StaticMesh")) call_with(c, L"SetStaticMesh", L"NewMesh", m);
                else if (c->GetPropertyByNameInChain(L"Sound")) call_with(c, L"SetSound", L"NewSound", m);
                else call_with(c, L"SetTemplate", L"NewTemplate", m);
            }
            return;
        case Bright: { float f; if (v.size() == 4) { std::memcpy(&f, v.data(), 4); call_with(c, L"SetIntensity", L"NewIntensity", f); } return; }
        case Color:
            if (v.size() == 4)
                if (auto* mine = field<uint32_t>(c, L"LightColor"))
                {
                    std::memcpy(mine, v.data(), 4);
                    if (auto* b = field<float>(c, L"Intensity")) { float f = *b; call_with(c, L"SetIntensity", L"NewIntensity", f + 0.001f); call_with(c, L"SetIntensity", L"NewIntensity", f); }
                }
            return;
        case Playing:
            if (UObject* m = load(v)) { Call k(c, L"PlayAnimation"); if (k) { k.set(L"NewAnimToPlay", m); k.set_bool(L"bLooping", true); k.run(); } }
            return;
        case Montage:
            if (auto** ai = field<UObject*>(c, L"AnimScriptInstance"); ai && *ai)
            {
                if (UObject* m = load(v)) { Call k(*ai, L"Montage_Play"); if (k) { k.set(L"MontageToPlay", m); k.set(L"InPlayRate", 1.0f); k.set_bool(L"bStopAllMontages", true); k.run(); } }
                else { Call k(*ai, L"Montage_Stop"); if (k) { k.set(L"InBlendOutTime", 0.2f); k.run(); } }
            }
            return;
        default: return;
        }
    }

    bool part_of(UObject* c, UObject* actor)       // a component of this very actor
    {
        return c && c->GetOuterPrivate() == actor && prop_of(c, L"bIsActive");
    }

    void put_field(std::string& out, uint16_t n, const std::string& v)
    {
        uint16_t len = static_cast<uint16_t>(std::min<size_t>(v.size(), 0xFFFF));
        out.append(reinterpret_cast<const char*>(&n), 2);
        out.append(reinterpret_cast<const char*>(&len), 2);
        out.append(v, 0, len);
    }

    std::string export_state(Actor& t, bool full)
    {
        std::string out;
        auto put = [&](uint16_t n, std::string&& v) {
            auto it = t.sent.find(n);
            if (it != t.sent.end() && it->second == v) { if (full) put_field(out, n, v); return; }
            put_field(out, n, v);
            t.sent[n] = std::move(v);
        };
        const Layout& all = layout_of(t.a);
        UObject* root = root_of(t.a);
        if (int v = bool_field(t.a, L"bHidden"); v >= 0) put(0, std::string(1, static_cast<char>(v)));
        for (size_t i = 0; i < all.size(); ++i)
        {
            const Field& f = all[i];
            const auto base = static_cast<uint16_t>((i + 1) * 16);
            void* at = f.p->ContainerPtrToValuePtr<void>(t.a);
            switch (f.kind)
            {
            case Kind::Bool: put(base, std::string(1, static_cast<FBoolProperty*>(f.p)->GetPropertyValue(at) ? 1 : 0)); break;
            case Kind::Plain: put(base, std::string(static_cast<const char*>(at), static_cast<size_t>(f.size))); break;
            case Kind::Text:
            {
                std::wstring w = to_text(f.p, at);
                if (w.size() < 8000 && w.find(L"Transient") == std::wstring::npos && w.find(L"PersistentLevel") == std::wstring::npos) put(base, to_utf8(w));
                break;
            }
            case Kind::Name: put(base, to_utf8(static_cast<FName*>(at)->ToString())); break;
            case Kind::Object:
            {
                UObject* o = *static_cast<UObject**>(at);
                if (!o || UObjectArray::IndexToObject(o->GetInternalIndex())->IsUnreachable()) break;
                if (part_of(o, t.a)) read_component(o, o == root, base, full, put);
                else if (auto s = reference(o); s.size() > 1) put(base, std::move(s));
                break;
            }
            }
        }
        return out;
    }

    bool apply_state(Actor& t, std::string_view d, bool parts, bool only_lasting = false)
    {
        const Layout& all = layout_of(t.a);
        UObject* root = root_of(t.a);
        while (d.size() >= 4)
        {
            uint16_t n, len;
            std::memcpy(&n, d.data(), 2); std::memcpy(&len, d.data() + 2, 2);
            if (d.size() < 4u + len) return false;
            std::string v(d.substr(4, len));
            d.remove_prefix(4u + len);
            t.sent[n] = v;                                  // what a later owner starts from
            if (n == 0) { if (parts && len == 1) call_switch(t.a, L"SetActorHiddenInGame", {{L"bNewHidden", v[0] != 0}}); continue; }
            const size_t i = n / 16;
            if (i < 1 || i > all.size()) return false;
            const Field& f = all[i - 1];
            void* at = f.p->ContainerPtrToValuePtr<void>(t.a);
            const uint16_t part = n % 16;
            if (only_lasting && !f.lasting) continue;
            switch (f.kind)
            {
            case Kind::Bool: if (len == 1) static_cast<FBoolProperty*>(f.p)->SetPropertyValue(at, v[0] != 0); break;
            case Kind::Plain: if (len == f.size) std::memcpy(at, v.data(), len); break;
            case Kind::Text: from_text(f.p, at, to_wide(v)); break;
            case Kind::Name: *static_cast<FName*>(at) = FName(to_wide(v).c_str(), FNAME_Add); break;
            case Kind::Object:
            {
                UObject* o = *static_cast<UObject**>(at);
                if (part == Whole)
                {
                    // only an asset of the right kind may take the place of another
                    UObject* want = load(v);
                    auto* op = static_cast<FObjectProperty*>(f.p);
                    if (want && !part_of(o, t.a) && starts(to_wide(v), L"/") && want->IsA(op->GetPropertyClass())) *static_cast<UObject**>(at) = want;
                }
                else if (parts && part_of(o, t.a)) write_component(o, o == root, part, v);
                break;
            }
            }
        }
        return d.empty();
    }

    // ---- husks ------------------------------------------------------------------------------------------------
    bool quiet_function(UObject* fn)
    {
        auto it = g_quiet.find(fn);
        if (it != g_quiet.end()) return it->second;
        const auto n = fn->GetName();
        bool ok = false;
        // questions, saving and loading: they change nothing by themselves
        for (const wchar_t* w : {L"get", L"is", L"can", L"has", L"as", L"ignore", L"actionName", L"look", L"no", L"loadTriggerData", L"loadData", L"setKey", L"processKeys", L"UserConstructionScript"})
            if (starts(n, w)) ok = true;
        return g_quiet[fn] = ok;
    }
    bool forwarded_function(UObject* fn)
    {
        auto it = g_forward.find(fn);
        if (it != g_forward.end()) return it->second;
        const auto n = fn->GetName();
        bool ok = false;
        for (const wchar_t* w : {L"player", L"actionOptionIndex", L"addDamage", L"damageByPlayer", L"impactDamage", L"fireDamage", L"receivedPhyiscsDamage", L"kicked", L"thrown", L"ignite", L"extinguishFire",
                                 L"exploded", L"reachedBy", L"microwave", L"hooked", L"unhook", L"slice", L"crowbar", L"padlock", L"insertBattery", L"cleanSponge", L"addTemperature", L"digUp", L"triggerFly"})
            if (starts(n, w)) ok = true;
        return g_forward[fn] = ok;
    }
    bool idle_class(UObject* cls)
    {
        if (g_idle_names.empty()) return false;
        auto it = g_idle_class.find(cls);
        if (it != g_idle_class.end()) return it->second;
        bool idle = false;
        for (UStruct* s = static_cast<UStruct*>(cls); s && !idle; s = s->GetSuperStruct())
            idle = std::find(g_idle_names.begin(), g_idle_names.end(), s->GetName()) != g_idle_names.end();
        return g_idle_class[cls] = idle;
    }

    bool aware_class(UObject* cls)
    {
        auto it = g_aware_class.find(cls);
        if (it != g_aware_class.end()) return it->second;
        bool yes = false;
        for (UStruct* s = static_cast<UStruct*>(cls); s && !yes; s = s->GetSuperStruct()) yes = g_aware.count(s->GetName()) > 0;
        return g_aware_class[cls] = yes;
    }
    bool trigger_function(UObject* fn)
    {
        auto it = g_trigger.find(fn);
        if (it != g_trigger.end()) return it->second;
        return g_trigger[fn] = fn->GetName() == L"runTrigger";
    }

    // Parameters as "name=text" lines; objects become "@player", an asset path or nothing.
    std::string params_text(FFrame& stack)
    {
        std::string out;
        uint8_t* locals = stack.Locals();
        for (FProperty* p : TFieldRange<FProperty>(stack.Node(), EFieldIterationFlags::None))
        {
            if (!locals || !p->HasAnyPropertyFlags(CPF_Parm) || p->HasAnyPropertyFlags(CPF_ReturnParm)) continue;
            void* at = locals + p->GetOffset_Internal();
            std::string v;
            if (p->GetClass().GetName() == L"ObjectProperty")
            {
                UObject* o = *static_cast<UObject**>(at);
                if (o && class_of(o)->GetName() == L"mainPlayer_C") v = "@player"; else if (o) { v = asset(o); if (v.size() < 2) if (v = reference(o); !v.empty()) v = "@level " + v; }
            }
            else
            {
                v = to_utf8(to_text(p, at));
            }
            if (v.size() > 600 || v.find_first_of("\n\x1f") != std::string::npos) continue;
            if (!v.empty()) out += to_utf8(p->GetName()) + "=" + v + "\x1e";
        }
        return out;
    }
    bool own_use(UObject* object, UObject* fn, FFrame& stack)
    {
        if (g_own_uses.empty()) return false;
        const auto name = fn->GetName();
        for (const OwnUse& u : g_own_uses)
        {
            if (u.fn != name) continue;
            bool is = false;
            for (UStruct* s = static_cast<UStruct*>(class_of(object)); s && !is; s = s->GetSuperStruct()) is = s->GetName() == u.cls;
            if (!is) continue;
            if (u.action < 0) return true;
            for (FProperty* p : TFieldRange<FProperty>(stack.Node(), EFieldIterationFlags::None))
                if (p->GetFName() == FName(L"action", FNAME_Add) && p->GetSize() == 1 && stack.Locals()) return *(stack.Locals() + p->GetOffset_Internal()) == u.action;
        }
        return false;
    }
    void news(std::initializer_list<std::string> parts)
    {
        if (g_news.size() > 1 << 20) return;
        for (auto& p : parts) g_news += p + "\x1f";
        g_news += "\n";
    }

    bool by_player()
    {
        for (auto& r : g_running) if (class_of(r.object)->GetName() == L"mainPlayer_C") return true;
        return false;
    }
    UObject* acting()                               // the innermost actor whose script is running
    {
        for (size_t i = g_running.size(); i > 0; --i)
            for (UObject* o = g_running[i - 1].object; o; o = o->GetOuterPrivate())
                if (prop_of(o, L"RootComponent")) return o;
        return nullptr;
    }

    // ---- sounds and flashes -----------------------------------------------------------------------------------
    // Scripts make these through a handful of engine functions. Each gets a small stand-in that notes the call when
    // something on the stage makes it. (The mod loader's own hooks cannot be used for these: they mistake the
    // calling script for the called function and run it again without end.)
    struct Cue { const wchar_t* fn; const char* kind; const wchar_t* what; UFunction* f; UnrealScriptFunction original; };
    Cue g_cues[] = {
        {L"PlaySoundAtLocation", "1", L"Sound", nullptr, nullptr},          {L"SpawnSoundAtLocation", "1", L"Sound", nullptr, nullptr},
        {L"SpawnSoundAttached", "1", L"Sound", nullptr, nullptr},           {L"PlaySound2D", "2", L"Sound", nullptr, nullptr},
        {L"SpawnSound2D", "2", L"Sound", nullptr, nullptr},                 {L"SpawnEmitterAtLocation", "3", L"EmitterTemplate", nullptr, nullptr},
        {L"SpawnEmitterAttached", "3", L"EmitterTemplate", nullptr, nullptr}};
    void note_cue(const Cue& cue, Call& c)
    {
        UObject* what = c.get<UObject*>(cue.what);
        auto path = asset(what);
        if (path.size() < 2) return;
        Vec at = c.get<Vec>(L"Location"), rot = c.get<Vec>(L"Rotation");
        if (UObject* to = c.get<UObject*>(L"AttachToComponent"))
        {
            Call l(to, L"K2_GetComponentLocation");
            if (l) { l.run(); at = l.get<Vec>(L"ReturnValue"); }
        }
        auto num = [](float f) { return std::to_string(f); };
        const float volume = c.prop(L"VolumeMultiplier") ? c.get<float>(L"VolumeMultiplier") : 1, pitch = c.prop(L"PitchMultiplier") ? c.get<float>(L"PitchMultiplier") : 1;
        auto far = asset(c.get<UObject*>(L"AttenuationSettings"));
        news({"cue", cue.kind, path, num(at.x), num(at.y), num(at.z), num(rot.x), num(rot.y), num(rot.z), num(volume), num(pitch), far});
    }
    // Sounds of things in the world: switches, doors, buttons. What the player of this copy sets off is told to the others. Many
    // of these sound there anyway, because their game does the same when it takes the new state over: each is heard once,
    // whichever of the two comes first.
    using Clock = std::chrono::steady_clock;
    struct Heard { std::string stem; Vec at; Clock::time_point when; char from; };      // from: o this player, s a script here, r another copy
    std::vector<Heard> g_heard;
    struct Sounding { Clock::time_point since, until; Vec player; };
    std::unordered_map<UObject*, Sounding> g_sounding;       // things this player has just used: what they do a moment later counts too
    std::unordered_map<UObject*, std::unordered_map<std::string, Clock::time_point>> g_habits;    // what a thing sounds like when nobody touches it
    std::vector<FName> g_uses;                               // functions of a thing through which a player uses it
    bool g_world_sounds = false;
    constexpr auto ONE_SOUND = std::chrono::milliseconds(1500);
    std::string stem_of(const std::string& path)             // one of several takes of the same sound may be picked at random
    {
        std::string s = path.substr(path.rfind('.') == std::string::npos ? 0 : path.rfind('.') + 1);
        while (!s.empty() && ((s.back() >= '0' && s.back() <= '9') || s.back() == '_')) s.pop_back();
        return s;
    }
    void hear(const std::string& stem, const Vec& at, char from)
    {
        const auto now = Clock::now();
        std::erase_if(g_heard, [&](const Heard& h) { return now - h.when > ONE_SOUND; });
        if (g_heard.size() > 128) g_heard.erase(g_heard.begin());
        g_heard.push_back({stem, at, now, from});
    }
    // Takes the one that was heard with it: two real clicks in a row stay two.
    bool heard(const std::string& stem, const Vec& at, const char* from)
    {
        const auto now = Clock::now();
        for (auto it = g_heard.begin(); it != g_heard.end(); ++it)
        {
            const float x = it->at.x - at.x, y = it->at.y - at.y, z = it->at.z - at.z;
            if (std::strchr(from, it->from) && now - it->when <= ONE_SOUND && it->stem == stem && x * x + y * y + z * z < 200 * 200) { g_heard.erase(it); return true; }
        }
        return false;
    }
    bool is_looping(UObject* sound)
    {
        auto* d = sound ? sound->GetValuePtrByPropertyNameInChain<float>(L"Duration") : nullptr;
        return !d || *d > 30;
    }
    Vec place_of(UObject* actor)
    {
        Vec v{};
        if (Call c(actor, L"K2_GetActorLocation"); c) { c.run(); v = c.get<Vec>(L"ReturnValue"); }
        return v;
    }
    UObject* player_running()
    {
        for (auto& r : g_running) if (class_of(r.object)->GetName() == L"mainPlayer_C") return r.object;
        return nullptr;
    }
    void keeps_busy(UObject* thing, UObject* player, std::chrono::milliseconds ms)
    {
        const auto now = Clock::now();
        if (g_sounding.size() > 128) std::erase_if(g_sounding, [&](const auto& e) { return now > e.second.until; });
        auto& e = g_sounding[thing];
        if (now > e.until) e.since = now;
        e.player = place_of(player);
        e.until = std::max(e.until, now + ms);
    }
    bool is_use(UFunction* fn) { for (auto& n : g_uses) if (fn->GetNamePrivate() == n) return true; return false; }
    // A thing in the world makes a sound. -> false: another copy's has just been played here instead
    bool world_sound(UObject* by, UObject* sound, Vec at, float volume, float pitch, UObject* falloff)
    {
        const auto path = asset(sound);
        if (path.size() < 2 || volume <= 0 || is_looping(sound)) return true;                  // what goes on and on belongs to the state of the thing
        const auto stem = stem_of(path);
        const auto now = Clock::now();
        UObject* player = player_running();
        auto it = g_sounding.find(by);
        bool late = !player && it != g_sounding.end() && now < it->second.until;
        if (late)                                            // a machine that beeps all the time does not do so because it was used
        {
            auto h = g_habits.find(by);
            if (h != g_habits.end()) if (auto k = h->second.find(stem); k != h->second.end() && it->second.since - k->second < std::chrono::seconds(6)) late = false;
        }
        if (!player && !late)
        {
            if (g_habits.size() > 256) g_habits.clear();
            g_habits[by][stem] = now;
            if (heard(stem, at, "r")) return false;
            hear(stem, at, 's');
            return true;
        }
        if (late && heard(stem, at, "r")) return false;
        if (player) { keeps_busy(by, player, std::chrono::seconds(3)); it = g_sounding.find(by); }
        if (std::count_if(g_heard.begin(), g_heard.end(), [&](const Heard& h) { return h.from == 'o' && h.stem == stem && now - h.when < ONE_SOUND; }) > 9) return true;
        hear(stem, at, 'o');
        // a switch sits in its wall, which would muffle it for everybody: a hand's breadth towards the player who used it
        const Vec to{it->second.player.x - at.x, it->second.player.y - at.y, it->second.player.z - at.z};
        const float far = std::sqrt(to.x * to.x + to.y * to.y + to.z * to.z);
        if (far > 1000 && !late) return true;                         // a sound of the player's own screen, made by something that is nowhere
        if (far > 25) { at.x += to.x / far * 20; at.y += to.y / far * 20; at.z += to.z / far * 20; }
        if (!falloff) if (auto** own = sound->GetValuePtrByPropertyNameInChain<UObject*>(L"AttenuationSettings")) falloff = *own;
        auto num = [](float f) { return std::to_string(f); };
        news({"sound", late ? "1" : "0", path, num(at.x), num(at.y), num(at.z), num(volume), num(pitch), asset(falloff)});
        return true;
    }
    bool in_the_world(UObject* by)
    {
        return g_world_sounds && by && !g_by_actor.count(by) && !g_echoes.count(by) && class_of(by)->GetName() != L"mainPlayer_C";
    }
    template <size_t I> void stand_in(UObject* context, FFrame& stack, void* const result)
    {
        Cue& cue = g_cues[I];
        UObject* by = g_on && stack.Code() && GetCurrentThreadId() == g_thread ? acting() : nullptr;
        const bool world = I < 5 && in_the_world(by);
        if (!world && (!by || !g_by_actor.count(by) || g_husks.count(by))) return cue.original(context, stack, result);
        // read the parameters off the script, then make the call in the ordinary way
        Call c(context, cue.fn);
        FProperty* ret = nullptr;
        for (size_t i = 0; FProperty* p = c.param(i); ++i)
        {
            if (p->HasAnyPropertyFlags(CPF_ReturnParm)) { ret = p; continue; }
            alignas(16) uint8_t value[128] = {};
            stack.Step(stack.Object(), value);
            void* at = p->ContainerPtrToValuePtr<void>(c.data());
            if (auto* b = CastField<FBoolProperty>(p)) b->SetPropertyValue(at, value[0] != 0);
            else if (p->GetSize() <= 128) std::memcpy(at, value, static_cast<size_t>(p->GetSize()));
        }
        ++stack.Code();                                 // the end-of-parameters mark
        if (world)
        {
            auto number = [&](const wchar_t* name) { return c.prop(name) ? c.get<float>(name) : 1.0f; };
            Vec at = c.prop(L"Location") ? c.get<Vec>(L"Location") : Vec{};
            UObject* to = c.prop(L"AttachToComponent") ? c.get<UObject*>(L"AttachToComponent") : nullptr;
            if (to) { if (Call l(to, L"K2_GetComponentLocation"); l) { l.run(); at = l.get<Vec>(L"ReturnValue"); } }
            else if (cue.kind[0] == '2') at = place_of(by);
            UObject* falloff = c.prop(L"AttenuationSettings") ? c.get<UObject*>(L"AttenuationSettings") : nullptr;
            if (!world_sound(by, c.get<UObject*>(cue.what), at, number(L"VolumeMultiplier"), number(L"PitchMultiplier"), falloff) && c.prop(L"VolumeMultiplier"))
                *c.prop(L"VolumeMultiplier")->ContainerPtrToValuePtr<float>(c.data()) = 0;
        }
        else note_cue(cue, c);
        c.run();                                        // arrives here once more, without script, and goes straight on
        if (ret && result) std::memcpy(result, ret->ContainerPtrToValuePtr<void>(c.data()), static_cast<size_t>(ret->GetSize()));
    }
    // Sounds that are parts of something, switched on and off by its script or by something on the stage.
    struct Switch { const wchar_t* owner; const wchar_t* fn; const wchar_t* number; const wchar_t* flag; UFunction* f; UnrealScriptFunction original; };
    Switch g_switches[] = {
        {L"/Script/Engine.Default__ActorComponent", L"Activate", nullptr, L"bReset", nullptr, nullptr}, {L"/Script/Engine.Default__ActorComponent", L"Deactivate", nullptr, nullptr, nullptr, nullptr},
        {L"/Script/Engine.Default__ActorComponent", L"SetActive", nullptr, L"bNewActive", nullptr, nullptr}, {L"/Script/Engine.Default__AudioComponent", L"Play", L"StartTime", nullptr, nullptr, nullptr},
        {L"/Script/Engine.Default__AudioComponent", L"Stop", nullptr, nullptr, nullptr, nullptr}, {L"/Script/Engine.Default__AudioComponent", L"FadeIn", L"FadeInDuration", nullptr, nullptr, nullptr},
        {L"/Script/Engine.Default__AudioComponent", L"FadeOut", L"FadeOutDuration", nullptr, nullptr, nullptr}};
    struct Often { std::chrono::steady_clock::time_point since; int n; };
    std::unordered_map<UObject*, Often> g_often;
    bool g_switching = false;                                // this copy does what it was told: not news
    // -> the actor on the stage whose doing or whose part this is
    void note_part(size_t which, UObject* part, Call& c)
    {
        UObject *owner = part->GetOuterPrivate(), *by = acting();
        const auto at = g_by_actor.find(owner);
        const bool own = at != g_by_actor.end();
        if (own ? g_husks.count(owner) > 0 : !by || !g_by_actor.count(by) || g_husks.count(by)) return;
        if (by && g_echoes.count(by)) return;
        const auto path = own ? to_utf8(part->GetName()) : reference(part);
        if (path.empty()) return;
        const auto now = std::chrono::steady_clock::now();
        if (g_often.size() > 512) g_often.clear();
        Often& o = g_often[part];
        if (now - o.since > std::chrono::seconds(1)) o = {now, 0};
        if (++o.n > 8) return;                               // a script that starts it again every frame
        const Switch& s = g_switches[which];
        FProperty* flag = s.flag ? c.prop(s.flag) : nullptr;
        const float v = s.number && c.prop(s.number) ? c.get<float>(s.number)
            : flag && static_cast<FBoolProperty*>(flag)->GetPropertyValue(flag->ContainerPtrToValuePtr<void>(c.data())) ? 1.0f : 0.0f;
        news({"part", own ? std::to_string(at->second) : "0", std::to_string(which), path, std::to_string(v)});
    }
    template <size_t I> void stand_in_switch(UObject* context, FFrame& stack, void* const result)
    {
        Switch& s = g_switches[I];
        if (!g_on || g_switching || !stack.Code() || GetCurrentThreadId() != g_thread || !is_sound(context)) return s.original(context, stack, result);
        Call c(context, s.fn);
        for (size_t i = 0; FProperty* p = c.param(i); ++i)
        {
            if (p->HasAnyPropertyFlags(CPF_ReturnParm)) continue;
            alignas(16) uint8_t value[128] = {};
            void* at = p->ContainerPtrToValuePtr<void>(c.data());
            // what the script leaves out it still names; the engine's own value for it is there already
            stack.Step(stack.Object(), value);
            if (auto* b = CastField<FBoolProperty>(p)) b->SetPropertyValue(at, value[0] != 0);
            else if (p->GetSize() <= 128) std::memcpy(at, value, static_cast<size_t>(p->GetSize()));
        }
        ++stack.Code();                                      // the end-of-parameters mark
        UObject* owner = context->GetOuterPrivate();
        if (in_the_world(owner) && !(acting() && g_by_actor.count(acting())))
        {
            FProperty* flag = s.flag && I == 2 ? c.prop(s.flag) : nullptr;
            const bool begins = I == 0 || I == 3 || I == 5 || (flag && static_cast<FBoolProperty*>(flag)->GetPropertyValue(flag->ContainerPtrToValuePtr<void>(c.data())));
            auto** sound = begins ? context->GetValuePtrByPropertyNameInChain<UObject*>(L"Sound") : nullptr;
            if (sound && *sound)
            {
                Vec at{};
                if (Call l(context, L"K2_GetComponentLocation"); l) { l.run(); at = l.get<Vec>(L"ReturnValue"); }
                auto* volume = context->GetValuePtrByPropertyNameInChain<float>(L"VolumeMultiplier");
                auto* pitch = context->GetValuePtrByPropertyNameInChain<float>(L"PitchMultiplier");
                auto** falloff = context->GetValuePtrByPropertyNameInChain<UObject*>(L"AttenuationSettings");
                if (!world_sound(owner, *sound, at, volume ? *volume : 1, pitch ? *pitch : 1, falloff ? *falloff : nullptr)) return;
            }
        }
        else note_part(I, context, c);
        c.run();                                             // arrives here once more, without script, and goes straight on
    }
    template <size_t... I> void install_switches(std::index_sequence<I...>)
    {
        UnrealScriptFunction stand_ins[] = {&stand_in_switch<I>...};
        for (size_t i = 0; i < sizeof...(I); ++i)
        {
            Switch& s = g_switches[i];
            UObject* owner = s.f ? nullptr : default_object(s.owner);
            if (!owner || !(s.f = owner->GetFunctionByNameInChain(s.fn))) continue;
            s.original = s.f->GetFuncPtr();
            s.f->SetFuncPtr(stand_ins[i]);
        }
    }

    // Some things in the world end the game for whoever they catch by closing it or going to the menu. In a shared
    // world that is this player's death, not the end for everybody: it is reported instead of done.
    UFunction* g_quit = nullptr;
    UnrealScriptFunction g_quit_original = nullptr;
    void stand_in_quit(UObject* context, FFrame& stack, void* const result)
    {
        if (!g_on || !g_keep_playing || !stack.Code() || GetCurrentThreadId() != g_thread || !acting()) return g_quit_original(context, stack, result);
        for (FProperty* p : TFieldRange<FProperty>(g_quit, EFieldIterationFlags::None))
            if (p->HasAnyPropertyFlags(CPF_Parm)) { alignas(16) uint8_t value[128] = {}; stack.Step(stack.Object(), value); }
        ++stack.Code();
        news({"out", to_utf8(class_of(acting())->GetName())});
    }
    void install_quit()
    {
        UObject* ks = default_object(L"/Script/Engine.Default__KismetSystemLibrary");
        if (g_quit || !ks || !(g_quit = ks->GetFunctionByNameInChain(L"QuitGame"))) return;
        g_quit_original = g_quit->GetFuncPtr();
        g_quit->SetFuncPtr(&stand_in_quit);
    }
    // What makes things turn up by chance runs on the host's copy only and asks the engine for "the player": where the camera is,
    // where the player stands. There it is shown one of all the living instead: whoever is nearest, for those that watch over one
    // place, and somebody picked by lot, for a while, for those that look for a place around a player.
    struct Somebody { UObject* actor; bool me; };
    std::vector<Somebody> g_crowd;                          // the living in this level; told anew every frame
    std::unordered_map<std::wstring, bool> g_looker_names;   // class -> true: the nearest one, false: by lot
    std::unordered_map<UObject*, int> g_looker_class;        // 0 = none of them, 1 = nearest, 2 = by lot
    struct Lot { UObject* who; std::chrono::steady_clock::time_point until; };
    std::unordered_map<UObject*, Lot> g_lots;
    std::map<std::pair<std::string, bool>, uint32_t> g_shown;      // for tests: how often each kind was shown this copy's player, and others
    int looker(UObject* o)
    {
        if (!o) return 0;
        UObject* cls = class_of(o); auto it = g_looker_class.find(cls);
        if (it != g_looker_class.end()) return it->second;
        auto n = g_looker_names.find(cls->GetName());
        return g_looker_class[cls] = n == g_looker_names.end() ? 0 : n->second ? 1 : 2;
    }
    bool where_is(UObject* actor, Vec& at) { Call c(actor, L"K2_GetActorLocation"); if (!c) return false; c.run(); at = c.get<Vec>(L"ReturnValue"); return true; }
    // -> the actor to show it, or null: this copy's own player, as always
    UObject* shown_to(UObject* o)
    {
        const int how = looker(o);
        if (!how || g_crowd.empty() || (g_crowd.size() == 1 && g_crowd[0].me)) return nullptr;
        const Somebody* who = nullptr;
        if (how == 1)
        {
            Vec from, at; float best = 0; if (!where_is(o, from)) return nullptr;
            for (const Somebody& s : g_crowd)
            {
                if (!where_is(s.actor, at)) continue;
                const float d = (at.x - from.x) * (at.x - from.x) + (at.y - from.y) * (at.y - from.y) + (at.z - from.z) * (at.z - from.z);
                if (!who || d < best) { who = &s; best = d; }
            }
        }
        else
        {
            const auto now = std::chrono::steady_clock::now(); Lot& lot = g_lots[o];
            if (now < lot.until) for (const Somebody& s : g_crowd) if (s.actor == lot.who) who = &s;
            if (!who) { static std::mt19937 dice{std::random_device{}()}; who = &g_crowd[dice() % g_crowd.size()]; lot = {who->actor, now + std::chrono::seconds(10)}; }
        }
        if (who) ++g_shown[{to_utf8(class_of(o)->GetName()), who->me}];
        return who && !who->me ? who->actor : nullptr;
    }
    template <int N> void stand_in_player(UObject* context, FFrame& stack, void* const result);
    struct Look { const wchar_t* owner; const wchar_t* name; UnrealScriptFunction hook; UnrealScriptFunction original = nullptr; };
    Look g_looks[] = {{L"/Script/Engine.Default__GameplayStatics", L"GetPlayerCameraManager", &stand_in_player<0>}, {L"/Script/Engine.Default__GameplayStatics", L"GetPlayerPawn", &stand_in_player<1>},
                      {L"/Script/Engine.Default__Actor", L"K2_GetActorLocation", &stand_in_player<2>}};
    template <int N> void stand_in_player(UObject* context, FFrame& stack, void* const result)
    {
        UObject* const o = stack.Code() ? stack.Object() : nullptr;
        g_looks[N].original(context, stack, result);
        if (!o || !g_on || g_crowd.empty() || !result || GetCurrentThreadId() != g_thread || !looker(o)) return;
        if (N == 2 && class_of(context)->GetName() != L"mainPlayer_C") return;         // some know the player without asking
        UObject* who = shown_to(o); if (!who) return;
        if (N == 2) { Vec at; if (where_is(who, at)) *static_cast<Vec*>(result) = at; }
        else *static_cast<UObject**>(result) = who;                                    // they only ask it where it is
    }
    void install_looks()
    {
        for (Look& k : g_looks)
        {
            UObject* owner = k.original ? nullptr : default_object(k.owner);
            if (UFunction* f = owner ? owner->GetFunctionByNameInChain(k.name) : nullptr) { k.original = f->GetFuncPtr(); f->SetFuncPtr(k.hook); }
        }
    }
    // Things that look for a place to appear throw darts at the map until one lands on good ground. Where there is none near
    // the player they aim for, the whole game would stand still for ever. Who keeps at it for two seconds is stopped.
    template <int N> void stand_in_trace(UObject* context, FFrame& stack, void* const result);
    struct Trace { const wchar_t* name; UnrealScriptFunction hook; UnrealScriptFunction original = nullptr; };
    Trace g_traces[] = {{L"LineTraceSingle", &stand_in_trace<0>}, {L"LineTraceSingleForObjects", &stand_in_trace<1>}, {L"SphereTraceSingleForObjects", &stand_in_trace<2>}};
    uint32_t g_darts = 0;                                  // since the mod last looked
    UObject* g_dartsman = nullptr;                         // stopped already in this frame
    std::unordered_map<UObject*, int> g_missed;            // how often somebody on the stage had to be stopped
    std::chrono::steady_clock::time_point g_first_dart;
    template <int N> void stand_in_trace(UObject* context, FFrame& stack, void* const result)
    {
        g_traces[N].original(context, stack, result);
        if (!g_on || !stack.Code() || GetCurrentThreadId() != g_thread) return;
        if (g_dartsman == stack.Object()) { stack.Code() = g_nothing; return; }
        if (++g_darts == 1) g_first_dart = std::chrono::steady_clock::now();
        if (g_darts < 5000 || g_darts % 500 || std::chrono::steady_clock::now() - g_first_dart < std::chrono::seconds(2)) return;
        news({"loop", to_utf8(class_of(stack.Object())->GetName()), to_utf8(reinterpret_cast<UObject*>(stack.Node())->GetName())});
        UObject* o = g_dartsman = stack.Object();
        if (g_by_actor.count(o) && ++g_missed[o] == 3) g_discard.push_back(o);          // it will never find one: better without it
        g_darts = 0; stack.Code() = g_nothing;
    }
    void install_traces()
    {
        UObject* ks = default_object(L"/Script/Engine.Default__KismetSystemLibrary");
        if (ks) for (Trace& t : g_traces)
            if (UFunction* f = t.original ? nullptr : ks->GetFunctionByNameInChain(t.name)) { t.original = f->GetFuncPtr(); f->SetFuncPtr(t.hook); }
    }
    bool leaves_world(UObject* fn, FFrame& stack)       // the game's own "load a level" on its way to an ending
    {
        if (!g_load_level) g_load_level = default_object(L"/Game/main/lib.lib_C:loadLevel");
        if (!g_lib_end) g_lib_end = default_object(L"/Game/main/lib.lib_C:End");
        if (fn == g_lib_end) return acting() != nullptr;
        if (fn != g_load_level || !acting()) return false;
        auto p = params_text(stack);
        for (auto& c : p) c = static_cast<char>(tolower(c));
        return p.find("=menu\x1e") != std::string::npos || p.find("=gameover\x1e") != std::string::npos || p.find("=\"menu\"") != std::string::npos;
    }

    template <size_t... I> void install_cues(std::index_sequence<I...>)
    {
        UObject* gs = default_object(L"/Script/Engine.Default__GameplayStatics");
        UnrealScriptFunction stand_ins[] = {&stand_in<I>...};
        for (size_t i = 0; gs && i < sizeof...(I); ++i)
        {
            Cue& cue = g_cues[i];
            if (cue.f || !(cue.f = gs->GetFunctionByNameInChain(cue.fn))) continue;
            cue.original = cue.f->GetFuncPtr();
            cue.f->SetFuncPtr(stand_ins[i]);
        }
    }

    // Development aid: when the game thread has been stuck for ten seconds, write down which scripts it is in.
    std::atomic<uint64_t> g_beats{0};
    bool g_profiling = false;
    std::unordered_map<std::string, uint32_t> g_profile;       // class:function -> calls
    void watch_for_hang(std::string file)
    {
        std::thread([file] {
            uint64_t last = 0; int same = 0;
            for (;;)
            {
                std::this_thread::sleep_for(std::chrono::seconds(1));
                same = g_on && g_beats == last ? same + 1 : 0;
                last = g_beats;
                if (same != 10) continue;
                std::ofstream out(file, std::ios::app);
                for (int k = 0; k < 5; ++k)
                {
                    out << "stuck in:";
                    auto now = g_running;
                    for (auto& x : now) out << " " << to_utf8(x.object->GetName()) << ":" << to_utf8(x.fn->GetName());
                    out << std::endl;
                    std::this_thread::sleep_for(std::chrono::milliseconds(300));
                }
            }
        }).detach();
    }

    bool is_player(UObject* o) { return class_of(o)->GetName() == L"mainPlayer_C"; }

    uint32_t add(UObject* actor, bool husk)
    {
        auto it = g_by_actor.find(actor);
        if (it != g_by_actor.end()) return it->second;
        uint32_t h = g_next++;
        g_actors[h] = Actor{actor, UObjectArray::IndexToObject(actor->GetInternalIndex()), husk, {}};
        g_by_actor[actor] = h;
        if (husk) g_husks.insert(actor);
        return h;
    }

    void still(UObject* actor, bool on)             // stop (or restart) everything that would move it by itself
    {
        call_switch(actor, L"SetActorTickEnabled", {{L"bEnabled", !on}});
        for (const Field& f : layout_of(actor))
        {
            if (f.kind != Kind::Object) continue;
            UObject* o = *static_cast<UObject**>(f.p->ContainerPtrToValuePtr<void>(actor));
            if (part_of(o, actor) && (o->GetPropertyByNameInChain(L"UpdatedComponent") || o->GetPropertyByNameInChain(L"TheCurve")))
                call_switch(o, L"SetComponentTickEnabled", {{L"bEnabled", !on}});
        }
        if (auto** m = field<UObject*>(actor, L"CharacterMovement"); m && *m) call_switch(*m, L"SetComponentTickEnabled", {{L"bEnabled", !on}});
        if (on)
        {
            if (auto** m = field<UObject*>(actor, L"CharacterMovement"); m && *m) call_with(*m, L"SetMovementMode", L"NewMovementMode", static_cast<uint8_t>(0));
            if (UObject* root = root_of(actor)) call_switch(root, L"SetSimulatePhysics", {{L"bSimulate", false}});
        }
    }
}

namespace votvmp
{
    unsigned long stage_game_thread() { return g_thread; }

    bool stage_owns_class(UObject* cls)
    {
        for (UStruct* s = static_cast<UStruct*>(cls); s; s = s->GetSuperStruct())
            if (std::find(g_living.begin(), g_living.end(), s->GetName()) != g_living.end()) return true;
        return false;
    }
    bool stage_echo_makes() { UObject* by = g_echoes.empty() ? nullptr : acting(); return by && g_echoes.count(by); }
    void stage_discard(UObject* actor) { g_discard.push_back(actor); }
    void stage_note_thread() { g_thread = GetCurrentThreadId(); }

    void stage_shutdown()
    {
        g_on = false;
        g_actors.clear(); g_by_actor.clear(); g_husks.clear(); g_running.clear(); g_news.clear(); g_layouts.clear();
        g_echoes.clear(); g_discard.clear(); g_often.clear(); g_heard.clear(); g_sounding.clear(); g_habits.clear(); g_world_sounds = false; g_own = {}; g_visitor = false;
        g_quiet.clear(); g_forward.clear(); g_idle_class.clear(); g_idle_names.clear(); g_taken.clear();
        g_aware.clear(); g_aware_class.clear(); g_crowd.clear(); g_lots.clear(); g_looker_names.clear(); g_looker_class.clear(); g_trigger.clear(); g_deflect = g_bypass = false;
    }

    void stage_begin_play(UObject* actor)
    {
        if (!g_on || g_making_husk || g_by_actor.count(actor)) return;
        UObject* cls = class_of(actor);
        if (!starts(path_of(cls), L"/Game/") || is_saveable(actor)) return;
        UObject* by = acting();
        if (by && g_echoes.count(by)) return;                  // the original makes its own, and that one is shown
        uint32_t h = add(actor, false);
        news({"new", std::to_string(h), to_utf8(path_of(cls)), by ? to_utf8(class_of(by)->GetName()) : "", by_player() ? "1" : "0",
              actor->GetPropertyByNameInChain(L"AutoPossessAI") ? "1" : "0", aware_class(cls) ? "1" : "0", by && g_by_actor.count(by) ? std::to_string(g_by_actor[by]) : "0",
              std::to_string(reinterpret_cast<uintptr_t>(by)), std::to_string(reinterpret_cast<uintptr_t>(actor))});
    }
    void stage_end_play(UObject* actor)
    {
        g_echoes.erase(actor); g_missed.erase(actor); g_sounding.erase(actor); g_habits.erase(actor);
        std::erase(g_discard, actor);
        // A level that is being left takes the figures with it. What looks for a player in the next one would be sent to where
        // one of them had been in memory, and a trace from nowhere never ends.
        std::erase_if(g_crowd, [&](const Somebody& s) { return s.actor == actor; });
        auto it = g_by_actor.find(actor);
        if (it == g_by_actor.end()) return;
        news({"gone", std::to_string(it->second)});
        g_actors.erase(it->second);
        g_husks.erase(actor);
        g_by_actor.erase(it);
    }

    void stage_script_begins(UObject* object, FFrame& stack)
    {
        if (!g_on) return;
        UObject* fn = reinterpret_cast<UObject*>(stack.Node());
        if (!g_bypass)
            for (UObject* t : g_taken)
                if (t == fn)
                {
                    news({"take", to_utf8(fn->GetName()), params_text(stack)});
                    stack.Code() = g_nothing;
                    return;
                }
        if (g_profiling) ++g_profile[to_utf8(class_of(object)->GetName()) + ":" + to_utf8(fn->GetName())];
        if (g_keep_playing && (fn->GetNamePrivate() == g_name_end || fn->GetNamePrivate() == g_name_load) && leaves_world(fn, stack))
        {
            news({"out", to_utf8(class_of(acting())->GetName())});
            stack.Code() = g_nothing;
            return;
        }
        if (object == g_dying) { stack.Code() = g_nothing; return; }
        // A slot that takes a drive in makes this copy's player let go of it. When another player put it in, whatever this one
        // holds is something else and stays in the hands.
        if (fn->GetNamePrivate() == g_name_drop && is_player(object))
            if (UObject* by = acting(); by && by != object)
            {
                auto** in = by->GetValuePtrByPropertyNameInChain<UObject*>(L"drive");
                auto** held = object->GetValuePtrByPropertyNameInChain<UObject*>(L"grabbing_actor");
                if (in && *in && held && *held != *in) { stack.Code() = g_nothing; return; }
            }
        // An echo reaches nothing but this copy's own player.
        if (!g_echoes.empty() && !g_echoes.count(object) && !is_player(object) && prop_of(object, L"RootComponent"))
            if (UObject* by = acting(); by && g_echoes.count(by)) { stack.Code() = g_nothing; return; }
        // A creature whose script goes round in circles would freeze the whole game: cut it short.
        if (++g_calls > 1000000 && g_by_actor.count(object)) { if (!g_looped) { g_looped = true; news({"loop", to_utf8(class_of(object)->GetName()), to_utf8(fn->GetName())}); } stack.Code() = g_nothing; return; }
        // What another player does here concerns that player's screen, not this one.
        if (g_visitor && (fn->GetName() == L"addHint" || (is_player(object) && fn->GetName() == L"setActiveInterface") || fn->GetName() == L"openPropInv")) { stack.Code() = g_nothing; return; }
        if (!g_husks.empty() && g_husks.count(object))
        {
            if (g_own.object == object) { g_running.push_back({object, fn}); return; }
            if (!g_own.object && by_player() && own_use(object, fn, stack)) { g_own = {object, fn}; g_running.push_back({object, fn}); return; }
            if (quiet_function(fn)) return;
            if (by_player() && forwarded_function(fn))
            {
                auto it = g_by_actor.find(object);
                if (it != g_by_actor.end()) news({"call", std::to_string(it->second), to_utf8(fn->GetName()), params_text(stack)});
            }
            stack.Code() = g_nothing;
            return;
        }
        if (!g_idle_names.empty() && idle_class(class_of(object)) && !quiet_function(fn)) { stack.Code() = g_nothing; return; }
        if (g_world_sounds && !g_running.empty() && is_player(g_running.back().object) && is_use(static_cast<UFunction*>(fn)) && in_the_world(object))
            keeps_busy(object, g_running.back().object, std::chrono::seconds(3));
        // An actor of the level is started by something on the stage: from now on it performs too.
        if (!g_running.empty() && g_running.back().object != object && trigger_function(fn))
        {
            UObject* by = acting();
            if (by && by != object && g_by_actor.count(by) && prop_of(object, L"RootComponent"))
            {
                const bool fresh = !g_by_actor.count(object), aware = aware_class(class_of(object));
                const bool deflect = g_deflect && fresh && class_of(by)->GetName() == L"trigger_eventer_C";
                uint32_t h = add(object, false);
                if (fresh) news({"start", std::to_string(h), to_utf8(path_of(class_of(object))), to_utf8(object->GetName()), aware ? "1" : "0", deflect ? params_text(stack) : "-"});
                if (deflect) { stack.Code() = g_nothing; return; }
            }
        }
        g_running.push_back({object, fn});
    }
    void stage_script_ends(UObject* object, FFrame& stack)
    {
        if (g_own.object && g_own.object == object && g_own.fn == reinterpret_cast<UObject*>(stack.Node())) g_own = {};
        if (g_running.empty() || GetCurrentThreadId() != g_thread) return;
        UObject* fn = reinterpret_cast<UObject*>(stack.Node());
        for (size_t i = g_running.size(); i > 0; --i)
            if (g_running[i - 1].fn == fn) { g_running.resize(i - 1); return; }
    }

    void register_stage_api(const Lua& lua)
    {
        g_thread = 0;
        // VotVMPStage_On(on, idle, aware, deflect)     idle, aware = "class,class": the idle ones (and those made from
        // them) stand still on this copy; aware ones look for a player, with deflect they are reported, not started
        lua.register_function("VotVMPStage_On", [](const Lua& l) -> int {
            bool on = l.get_bool();
            std::wstring names = to_wide(l.get_string()), aware = to_wide(l.get_string());
            bool deflect = l.get_bool();
            stage_shutdown();
            auto split = [](const std::wstring& all, const std::function<void(std::wstring&&)>& each) {
                for (size_t a = 0; a < all.size();)
                {
                    size_t b = all.find(L',', a); if (b == std::wstring::npos) b = all.size();
                    each(all.substr(a, b - a));
                    a = b + 1;
                }
            };
            split(names, [](std::wstring&& n) { g_idle_names.push_back(std::move(n)); });
            split(aware, [](std::wstring&& n) { g_aware.insert(std::move(n)); });
            g_deflect = deflect;
            if (on) { install_cues(std::make_index_sequence<std::size(g_cues)>()); install_switches(std::make_index_sequence<std::size(g_switches)>()); }
            g_thread = GetCurrentThreadId();
            g_on = on;
            if (on) g_name_drop = FName(L"dropGrabObject", FNAME_Add);
            return 0;
        });
        // VotVMPStage_Role(keeper, "class,class")     this copy's part changes while everything on the stage goes on; functions
        // taken before run again until they are taken anew
        lua.register_function("VotVMPStage_Role", [](const Lua& l) -> int {
            g_deflect = l.get_bool();
            const std::wstring all = to_wide(l.get_string());
            g_idle_names.clear(); g_idle_class.clear(); g_taken.clear();
            for (size_t a = 0; a < all.size();) { size_t b = all.find(L',', a); if (b == std::wstring::npos) b = all.size(); g_idle_names.push_back(all.substr(a, b - a)); a = b + 1; }
            return 0;
        });
        // VotVMPStage_WorldSounds(on, "function,function" through which a player uses a thing)     report the sounds of things this copy's player uses ("sound late asset x y z volume pitch falloff")
        lua.register_function("VotVMPStage_WorldSounds", [](const Lua& l) -> int { g_world_sounds = l.get_bool(); 
            const std::wstring all = to_wide(l.get_string());
            g_uses.clear(); g_heard.clear(); g_sounding.clear(); g_habits.clear();
            for (size_t a = 0; a < all.size();) { size_t b = all.find(L',', a); if (b == std::wstring::npos) b = all.size(); g_uses.emplace_back(all.substr(a, b - a).c_str(), FNAME_Add); a = b + 1; }
            return 0; });
        // VotVMPStage_Sounding(actor address, player address, ms)     this player keeps that thing busy for so long
        lua.register_function("VotVMPStage_Sounding", [](const Lua& l) -> int {
            auto* a = reinterpret_cast<UObject*>(l.get_integer());
            auto* p = reinterpret_cast<UObject*>(l.get_integer());
            const std::chrono::milliseconds ms(l.get_integer());
            if (a && p) keeps_busy(a, p, ms);
            return 0;
        });
        // VotVMPStage_Heard(asset, x, y, z, late) -> was it?     a sound another copy tells of; late: it came a moment after that player's doing
        lua.register_function("VotVMPStage_Heard", [](const Lua& l) -> int {
            const auto stem = stem_of(std::string(l.get_string()));
            Vec at; at.x = static_cast<float>(l.get_number()); at.y = static_cast<float>(l.get_number()); at.z = static_cast<float>(l.get_number());
            const bool was = heard(stem, at, l.get_bool() ? "so" : "s");
            if (!was) hear(stem, at, 'r');
            l.set_bool(was);
            return 1;
        });
        // VotVMPStage_Lookers(nearest, by lot)     two lists of classes, "class,class": see shown_to()
        lua.register_function("VotVMPStage_Lookers", [](const Lua& l) -> int {
            g_looker_names.clear(); g_looker_class.clear(); g_lots.clear();
            for (bool nearest : {true, false})
            {
                const std::wstring all = to_wide(l.get_string());
                for (size_t a = 0; a < all.size();) { size_t b = all.find(L',', a); if (b == std::wstring::npos) b = all.size(); g_looker_names[all.substr(a, b - a)] = nearest; a = b + 1; }
            }
            install_looks(); return 0;
        });
        // VotVMPStage_Shown() -> "class own others" lines     for tests: whom the lookers were shown since the last time
        lua.register_function("VotVMPStage_Shown", [](const Lua& l) -> int {
            std::string out;
            for (auto& [k, n] : g_shown) out += k.first + (k.second ? " own " : " others ") + std::to_string(n) + "\n";
            g_shown.clear(); l.set_string(out); return 1;
        });
        // VotVMPStage_Crowd(me, address, address, ...)     the figures of the living; me = this copy's own player, or 0 while dead
        lua.register_function("VotVMPStage_Crowd", [](const Lua& l) -> int {
            g_crowd.clear();
            for (bool me = true; l.get_stack_size() > 0; me = false) if (auto* a = reinterpret_cast<UObject*>(l.get_integer())) g_crowd.push_back({a, me});
            return 0;
        });
        // VotVMPStage_Take(function path) -> ok       from now on this function is reported instead of run
        lua.register_function("VotVMPStage_Take", [](const Lua& l) -> int {
            UObject* fn = default_object(to_wide(l.get_string()).c_str());
            if (fn) g_taken.push_back(fn);
            l.set_bool(fn != nullptr);
            return 1;
        });
        // VotVMPStage_Watchdog(file)    for development: notes in this file which scripts hold up the game
        lua.register_function("VotVMPStage_Watchdog", [](const Lua& l) -> int { watch_for_hang(std::string(l.get_string())); return 0; });
        // VotVMPStage_Profile(on) -> "calls class:function" lines since it was switched on
        lua.register_function("VotVMPStage_Profile", [](const Lua& l) -> int {
            g_profiling = l.get_bool();
            std::string out;
            for (auto& [name, n] : g_profile) out += std::to_string(n) + " " + name + "\n";
            g_profile.clear();
            l.set_string(out);
            return 1;
        });
        // VotVMPStage_KeepPlaying(on)   while on, scripted endings are reported ("out" maker) instead of done
        lua.register_function("VotVMPStage_KeepPlaying", [](const Lua& l) -> int {
            g_keep_playing = l.get_bool();
            if (g_keep_playing) { install_quit(); install_traces(); g_name_end = FName(L"End", FNAME_Add); g_name_load = FName(L"loadLevel", FNAME_Add); g_load_level = g_lib_end = nullptr; }
            return 0;
        });
        // VotVMPStage_Bypass(on)        while on, taken functions run
        lua.register_function("VotVMPStage_Bypass", [](const Lua& l) -> int { g_bypass = l.get_bool(); return 0; });
        // VotVMPStage_News() -> lines of fields: new h class maker by_player pawn aware maker-h maker-address address |
        // start h class name aware params-or-dash | cue kind asset x y z pitch yaw roll volume pitch attenuation | part h which name-or-path value | gone h | call h fn params | take fn params
        lua.register_function("VotVMPStage_News", [](const Lua& l) -> int {
            // made by an echo: the owner's copy makes the one that counts
            for (auto list = std::move(g_discard); UObject* a : list) { Call c(a, L"K2_DestroyActor"); if (c) c.run(); }
            g_discard.clear();
            ++g_beats; g_own = {}; g_calls = 0; g_darts = 0; g_dartsman = nullptr; g_looped = false; l.set_string(g_news); g_news.clear(); return 1; });
        lua.register_function("VotVMPStage_Deep", [](const Lua& l) -> int {
            std::wstring all = to_wide(l.get_string());
            g_deep.clear();
            for (size_t a = 0; a < all.size();) { size_t b = all.find(L',', a); if (b == std::wstring::npos) b = all.size(); g_deep.push_back(all.substr(a, b - a)); a = b + 1; }
            return 0;
        });
        // VotVMPStage_Living("class,class")     saved things that act by themselves; call before anything is tracked
        lua.register_function("VotVMPStage_Living", [](const Lua& l) -> int {
            std::wstring all = to_wide(l.get_string());
            g_living.clear();
            for (size_t a = 0; a < all.size();) { size_t b = all.find(L',', a); if (b == std::wstring::npos) b = all.size(); g_living.push_back(all.substr(a, b - a)); a = b + 1; }
            return 0;
        });
        // VotVMPStage_Record(h) -> text of the game's own save record      VotVMPStage_Restore(h, text)
        lua.register_function("VotVMPStage_Record", [](const Lua& l) -> int {
            Actor* t = arg(l);
            std::wstring text;
            if (!t || !read_data(t->a, text)) return 0;
            l.set_string(to_utf8(text));
            return 1;
        });
        lua.register_function("VotVMPStage_Restore", [](const Lua& l) -> int {
            Actor* t = arg(l);
            std::wstring text = to_wide(l.get_string());
            l.set_bool(t && write_data(t->a, text));
            return 1;
        });
        // VotVMPStage_Scale(h) -> x y z
        lua.register_function("VotVMPStage_Scale", [](const Lua& l) -> int {
            Actor* t = arg(l);
            UObject* root = t ? root_of(t->a) : nullptr;
            auto* s = root ? field<Vec>(root, L"RelativeScale3D") : nullptr;
            if (!s) return 0;
            l.set_number(s->x); l.set_number(s->y); l.set_number(s->z);
            return 3;
        });
        // VotVMPStage_Standing() -> "h class path" lines: creatures that were already there, put on the stage
        lua.register_function("VotVMPStage_Standing", [](const Lua& l) -> int {
            std::vector<UObject*> all;
            UObjectGlobals::FindAllOf(L"Pawn", all);
            std::string out;
            UObject* gm = game_mode();
            for (UObject* a : all)
            {
                UObject* cls = class_of(a);
                if (!gm || a->GetOuterPrivate() != gm->GetOuterPrivate() || !starts(path_of(cls), L"/Game/") || cls->GetName() == L"mainPlayer_C" || is_saveable(a)) continue;
                out += std::to_string(add(a, false)) + "\x1f" + to_utf8(path_of(cls)) + "\x1f" + to_utf8(a->GetName()) + "\n";
            }
            l.set_string(out);
            return 1;
        });
        // VotVMPStage_Add(actor address) -> h        puts a given actor on the stage
        lua.register_function("VotVMPStage_Add", [](const Lua& l) -> int {
            auto* a = reinterpret_cast<UObject*>(l.get_integer());
            l.set_integer(a ? add(a, false) : 0);
            return 1;
        });
        // VotVMPStage_Husk(h, on)
        lua.register_function("VotVMPStage_Husk", [](const Lua& l) -> int {
            Actor* t = arg(l);
            bool on = l.get_bool();
            if (!t || t->husk == on) return 0;
            t->husk = on;
            if (on) g_husks.insert(t->a); else g_husks.erase(t->a);
            still(t->a, on);
            return 0;
        });
        // VotVMPStage_Spawn(class path, mode, x y z pitch yaw roll, bytes, #bytes, sx sy sz) -> h or 0
        // mode 0 = real, 1 = husk, 2 = echo: a short-lived thing such as a blast that runs on every copy, each time
        // only for that copy's own player
        lua.register_function("VotVMPStage_Spawn", [](const Lua& l) -> int {
            UObject* cls = default_object(to_wide(l.get_string()).c_str());
            const auto mode = l.get_integer();
            const bool husk = mode == 1;
            Pose pose = pose_args(l);
            const char* at = l.get_string().data();
            std::string state(at, static_cast<size_t>(l.get_integer()));
            float scale[3]; for (float& f : scale) f = static_cast<float>(l.get_number());
            UObject *world = game_mode(), *gs = default_object(L"/Script/Engine.Default__GameplayStatics");
            uint32_t h = 0;
            if (cls && world && gs)
            {
                FTransform427 tr{};
                quat_from(pose.rot, tr.q);
                tr.t[0] = pose.loc.x; tr.t[1] = pose.loc.y; tr.t[2] = pose.loc.z;
                for (int i = 0; i < 3; ++i) tr.s[i] = scale[i];
                g_making_husk = true;
                UObject* a = nullptr;
                {
                    Call c(gs, L"BeginDeferredActorSpawnFromClass");
                    c.set(L"WorldContextObject", world); c.set(L"ActorClass", cls); c.set(L"SpawnTransform", tr);
                    c.set(L"CollisionHandlingOverride", static_cast<uint8_t>(1));
                    c.run();
                    a = c.get<UObject*>(L"ReturnValue");
                }
                if (a)
                {
                    h = add(a, husk);
                    if (mode == 2) g_echoes.insert(a);
                    apply_state(*find(h), state, false, !husk);                                       // its script starts from these values
                    if (husk) if (auto* ai = field<uint8_t>(a, L"AutoPossessAI")) *ai = 0;     // nobody steers a husk
                    Call c(gs, L"FinishSpawningActor");
                    c.set(L"Actor", a); c.set(L"SpawnTransform", tr);
                    c.run();
                    if (!find(h)) h = 0;                                                       // gone again at once
                    else if (husk) still(a, true);
                    else apply_state(*find(h), state, false, true);                            // it may have reset its health on starting
                }
                g_making_husk = false;
                if (mode == 2 && h) { if (find(h)) { g_by_actor.erase(a); g_actors.erase(h); } h = 0; }   // on its own from here
            }
            l.set_integer(h);
            return 1;
        });
        // VotVMPStage_Destroy(h)        silently: its script is not told, some take that as a reason to act up
        lua.register_function("VotVMPStage_Destroy", [](const Lua& l) -> int {
            if (Actor* t = arg(l)) { UObject* a = t->a; g_dying = a; Call c(a, L"K2_DestroyActor"); if (c) c.run(); g_dying = nullptr; }
            return 0;
        });
        // VotVMPStage_Pose(h) -> x y z pitch yaw roll vx vy vz          nothing when it is gone
        lua.register_function("VotVMPStage_Pose", [](const Lua& l) -> int {
            Actor* t = arg(l);
            Pose p{}; bool attached = false; Vec v{};
            if (!t || !read_pose(t->a, p, attached)) return 0;
            { Call c(t->a, L"GetVelocity"); if (c) { c.run(); v = c.get<Vec>(L"ReturnValue"); } }
            for (float f : {p.loc.x, p.loc.y, p.loc.z, p.rot.x, p.rot.y, p.rot.z, v.x, v.y, v.z}) l.set_number(f);
            return 9;
        });
        // VotVMPStage_SetPose(h, x y z pitch yaw roll vx vy vz)
        lua.register_function("VotVMPStage_SetPose", [](const Lua& l) -> int {
            Actor* t = arg(l);
            Pose p = pose_args(l);
            float v[3]; for (float& f : v) f = static_cast<float>(l.get_number());
            if (!t) return 0;
            set_pose(t->a, p);
            if (auto** m = field<UObject*>(t->a, L"CharacterMovement"); m && *m)
                if (auto* vel = field<Vec>(*m, L"Velocity")) *vel = {v[0], v[1], v[2]};
            return 0;
        });
        // VotVMPStage_Export(h, full) -> bytes         what changed since the last time, or everything
        lua.register_function("VotVMPStage_Export", [](const Lua& l) -> int {
            Actor* t = arg(l);
            bool full = l.get_bool();
            if (!t) return 0;
            l.set_string(export_state(*t, full));
            return 1;
        });
        // VotVMPStage_Apply(h, bytes, #bytes, parts) -> ok     parts = false: only the script's own values
        lua.register_function("VotVMPStage_Apply", [](const Lua& l) -> int {
            Actor* t = arg(l);
            const char* at = l.get_string().data();
            std::string d(at, static_cast<size_t>(l.get_integer()));       // the length comes along: the bytes may hold zeros
            bool parts = l.get_bool();
            l.set_bool(t && apply_state(*t, d, parts));
            return 1;
        });
        // VotVMPStage_OwnUse("class:function,class:function=action")     see OwnUse
        lua.register_function("VotVMPStage_OwnUse", [](const Lua& l) -> int {
            const std::wstring all = to_wide(l.get_string());
            g_own_uses.clear();
            for (size_t a = 0; a < all.size();)
            {
                size_t b = all.find(L',', a); if (b == std::wstring::npos) b = all.size();
                const auto one = all.substr(a, b - a);
                const size_t c = one.find(L':'), e = one.find(L'=');
                if (c != std::wstring::npos) g_own_uses.push_back({one.substr(0, c), one.substr(c + 1, e == std::wstring::npos ? e : e - c - 1), e == std::wstring::npos ? -1 : std::stoi(one.substr(e + 1))});
                a = b + 1;
            }
            return 0;
        });
        // VotVMPStage_Part(h or 0, which, name or path, value) -> ok     does to a sound what the owner's script did, see "part"
        lua.register_function("VotVMPStage_Part", [](const Lua& l) -> int {
            Actor* t = arg(l);
            const auto which = static_cast<size_t>(l.get_integer());
            const std::wstring path = to_wide(l.get_string());
            const float v = static_cast<float>(l.get_number());
            UObject* part = nullptr;
            if (t) { for (const Field& f : layout_of(t->a)) if (f.kind == Kind::Object) if (UObject* o = *static_cast<UObject**>(f.p->ContainerPtrToValuePtr<void>(t->a)); part_of(o, t->a) && o->GetName() == path) part = o; }
            else if (path.find(L":PersistentLevel.") != std::wstring::npos) part = default_object(path.c_str());
            const bool ok = which < std::size(g_switches) && is_sound(part);
            if (ok)
            {
                const Switch& s = g_switches[which];
                Call c(part, s.fn);
                if (c)
                {
                    if (s.number) c.set(s.number, v);
                    if (s.flag) c.set_bool(s.flag, v != 0);
                    if (c.prop(L"FadeVolumeLevel")) c.set(L"FadeVolumeLevel", 1.0f);
                    g_switching = true; c.run(); g_switching = false;
                }
            }
            l.set_bool(ok);
            return 1;
        });
        // VotVMPStage_Flag(h, name) -> value here, value the owner last told      VotVMPStage_SetFlag(h, name, on)
        lua.register_function("VotVMPStage_Flag", [](const Lua& l) -> int {
            Actor* t = arg(l);
            const std::wstring name = to_wide(l.get_string());
            if (!t) return 0;
            const Layout& all = layout_of(t->a);
            for (size_t i = 0; i < all.size(); ++i)
                if (all[i].kind == Kind::Bool && all[i].p->GetName() == name)
                {
                    const bool now = static_cast<FBoolProperty*>(all[i].p)->GetPropertyValue(all[i].p->ContainerPtrToValuePtr<void>(t->a));
                    auto it = t->sent.find(static_cast<uint16_t>((i + 1) * 16));
                    l.set_bool(now); l.set_bool(it == t->sent.end() || it->second.empty() ? now : it->second[0] != 0);
                    return 2;
                }
            return 0;
        });
        lua.register_function("VotVMPStage_SetFlag", [](const Lua& l) -> int {
            Actor* t = arg(l);
            const std::wstring name = to_wide(l.get_string());
            const bool on = l.get_bool();
            if (t) if (auto* p = CastField<FBoolProperty>(property(t->a, name))) p->SetPropertyValue(p->ContainerPtrToValuePtr<void>(t->a), on);
            return 0;
        });
        // VotVMPStage_Call(h, function, params, visitor) -> ok  params as reported by "call"; @player is this copy's player.
        // visitor: another player did it, so no screen opens and no hint shows here
        lua.register_function("VotVMPStage_Call", [](const Lua& l) -> int {
            Actor* t = arg(l);
            std::wstring name = to_wide(l.get_string());
            std::wstring params = to_wide(l.get_string());
            const bool visitor = l.get_stack_size() > 0 && l.get_bool();
            Call c(t ? t->a : nullptr, name.c_str());
            if (!c) { l.set_bool(false); return 1; }
            for (size_t a = 0; a < params.size();)
            {
                size_t b = params.find(L'\x1e', a); if (b == std::wstring::npos) b = params.size();
                size_t e = params.find(L'=', a);
                if (e < b)
                    if (FProperty* p = c.prop(params.substr(a, e - a).c_str()))
                    {
                        auto v = params.substr(e + 1, b - e - 1);
                        if (v == L"@player") { if (auto* op = CastField<FObjectProperty>(p)) if (UObject* me = UObjectGlobals::FindFirstOf(L"mainPlayer_C")) if (me->IsA(op->GetPropertyClass())) c.set(p->GetName().c_str(), me); }
                        else if (starts(v, L"@level ")) { if (auto* op = CastField<FObjectProperty>(p)) if (UObject* o = default_object(v.c_str() + 7); o && o->IsA(op->GetPropertyClass())) c.set(p->GetName().c_str(), o); }
                        else if (!CastField<FObjectProperty>(p)) from_text(p, p->ContainerPtrToValuePtr<void>(c.data()), std::wstring(v));
                    }
                a = b + 1;
            }
            g_visitor = visitor;
            c.run();
            g_visitor = false;
            l.set_bool(true);
            return 1;
        });
    }
}
