// Small tools for working with the game's objects through the engine's own type information.
// Everything is private to each source file that includes this.
#pragma once
#include <cmath>
#include <cstring>
#include <functional>
#include <string>
#include <unordered_map>
#include <vector>

#include <DynamicOutput/DynamicOutput.hpp>
#include <LuaMadeSimple/LuaMadeSimple.hpp>
#include <Unreal/AActor.hpp>
#include <Unreal/CoreUObject/UObject/Class.hpp>
#include <Unreal/CoreUObject/UObject/UnrealType.hpp>
#include <Unreal/Property/FArrayProperty.hpp>
#include <Unreal/Property/FEnumProperty.hpp>
#include <Unreal/Property/FNameProperty.hpp>
#include <Unreal/Property/FObjectProperty.hpp>
#include <Unreal/Property/FStructProperty.hpp>
#include <Unreal/FFrame.hpp>
#include <Unreal/FString.hpp>
#include <Unreal/UObjectArray.hpp>
#include <Unreal/NameTypes.hpp>
#include <Unreal/UObject.hpp>
#include <Unreal/UObjectGlobals.hpp>

extern "C" __declspec(dllimport) unsigned long __stdcall GetCurrentThreadId();
using namespace RC;
using namespace RC::Unreal;
using Lua = RC::LuaMadeSimple::Lua;

namespace
{
    struct Vec { float x, y, z; };           // FVector / FRotator as stored by this engine version (4.27: floats)
    struct Pose { Vec loc, rot; };           // rot = pitch, yaw, roll

    // ---- text conversion --------------------------------------------------------------------------------------
    std::string to_utf8(const std::wstring& w)
    {
        std::string out;
        out.reserve(w.size());
        for (size_t i = 0; i < w.size(); ++i)
        {
            uint32_t c = static_cast<uint16_t>(w[i]);
            if (c >= 0xD800 && c < 0xDC00 && i + 1 < w.size())
            {
                uint32_t d = static_cast<uint16_t>(w[i + 1]);
                if (d >= 0xDC00 && d < 0xE000) { c = 0x10000 + ((c - 0xD800) << 10) + (d - 0xDC00); ++i; }
            }
            if (c < 0x80) out += static_cast<char>(c);
            else if (c < 0x800) { out += static_cast<char>(0xC0 | (c >> 6)); out += static_cast<char>(0x80 | (c & 63)); }
            else if (c < 0x10000) { out += static_cast<char>(0xE0 | (c >> 12)); out += static_cast<char>(0x80 | ((c >> 6) & 63)); out += static_cast<char>(0x80 | (c & 63)); }
            else { out += static_cast<char>(0xF0 | (c >> 18)); out += static_cast<char>(0x80 | ((c >> 12) & 63)); out += static_cast<char>(0x80 | ((c >> 6) & 63)); out += static_cast<char>(0x80 | (c & 63)); }
        }
        return out;
    }
    std::wstring to_wide(std::string_view s)
    {
        std::wstring out;
        out.reserve(s.size());
        for (size_t i = 0; i < s.size();)
        {
            unsigned char c = s[i];
            int n = c < 0x80 ? 0 : (c >> 5) == 6 ? 1 : (c >> 4) == 14 ? 2 : (c >> 3) == 30 ? 3 : -1;
            if (n < 0 || i + n >= s.size() + (n == 0)) { out += L'?'; ++i; continue; }
            uint32_t v = n == 0 ? c : c & (0x3F >> n);
            for (int k = 1; k <= n; ++k) v = (v << 6) | (static_cast<unsigned char>(s[i + k]) & 63);
            i += n + 1;
            if (v < 0x10000) out += static_cast<wchar_t>(v);
            else { v -= 0x10000; out += static_cast<wchar_t>(0xD800 + (v >> 10)); out += static_cast<wchar_t>(0xDC00 + (v & 1023)); }
        }
        return out;
    }

    // Upper and lower case do not count: the engine shows a name the way it was first written anywhere.
    [[maybe_unused]] bool same_name(const std::wstring& a, const std::wstring& b)
    {
        if (a.size() != b.size()) return false;
        for (size_t i = 0; i < a.size(); ++i)
            if (a[i] != b[i] && ((a[i] | 32) != (b[i] | 32) || (a[i] | 32) < L'a' || (a[i] | 32) > L'z')) return false;
        return true;
    }
    // A variable of an object by its exact name. The mod loader's own search takes "things_0" for "things" (the number at the
    // end of a name is kept apart from it), and hands out whichever of them comes first.
    [[maybe_unused]] FProperty* property(UObject* o, const std::wstring& name)
    {
        FProperty* p = o ? o->GetPropertyByNameInChain(name.c_str()) : nullptr;
        if (!p || same_name(p->GetName(), name)) return p;
        for (FProperty* q : TFieldRange<FProperty>(static_cast<UStruct*>(o->GetClassPrivate()), EFieldIterationFlags::IncludeSuper))
            if (same_name(q->GetName(), name)) return q;
        return nullptr;
    }

    // ---- calling reflected functions --------------------------------------------------------------------------
    // Parameter block of a UFunction call: every parameter properly constructed, and destroyed afterwards.
    // One new value of a property, as the engine makes it. Not all zero: a field of the game's own records can have another default.
    struct Fresh
    {
        explicit Fresh(FProperty* p) : prop(p), block(static_cast<size_t>(p->GetSize()) + 16, 0) { p->InitializeValue(block.data()); }
        ~Fresh() { prop->DestroyValue(block.data()); }
        Fresh(const Fresh&) = delete;
        void* at() { return block.data(); }
        FProperty* prop;
        std::vector<uint8_t> block;
    };
    // A value as the engine's text and back. The engine leaves out what is zero, and fills in the default for what is missing:
    // a mail once read came back unread. So what is left out here is what a new value has anyway, and reading starts from a new one.
    inline std::wstring to_text(FProperty* p, void* at)
    {
        Fresh fresh(p);
        FString s;
        p->ExportTextItem(s, at, fresh.at(), nullptr, 0, nullptr);
        return *s ? *s : L"";
    }
    // leaves the old value when the text is no good
    inline bool from_text(FProperty* p, void* at, const std::wstring& text)
    {
        Fresh fresh(p);
        if (!text.empty() && text != L"()" && !p->ImportText(text.c_str(), fresh.at(), 0, nullptr, nullptr)) return false;
        p->CopyCompleteValue(at, fresh.at());
        return true;
    }

    class Call
    {
      public:
        Call(UObject* object, const wchar_t* function) : m_object(object)
        {
            m_fn = object ? object->GetFunctionByNameInChain(function) : nullptr;
            if (!m_fn) return;
            m_block.assign(static_cast<size_t>(m_fn->GetPropertiesSize()) + 64, 0);
            for (FProperty* p : TFieldRange<FProperty>(m_fn, EFieldIterationFlags::None))
                if (p->HasAnyPropertyFlags(CPF_Parm)) { p->InitializeValue(p->ContainerPtrToValuePtr<void>(data())); m_params.push_back(p); }
        }
        ~Call() { for (FProperty* p : m_params) p->DestroyValue(p->ContainerPtrToValuePtr<void>(data())); }
        Call(const Call&) = delete;

        explicit operator bool() const { return m_fn != nullptr; }
        uint8_t* data() { return m_block.data(); }
        FProperty* prop(const wchar_t* name)
        {
            for (FProperty* p : m_params) if (_wcsicmp(p->GetName().c_str(), name) == 0) return p;
            return nullptr;
        }
        FProperty* param(size_t i) { return i < m_params.size() ? m_params[i] : nullptr; }
        template <typename T> bool set(const wchar_t* name, const T& v)
        {
            FProperty* p = prop(name);
            if (!p || p->GetSize() < static_cast<int32>(sizeof(T))) return false;
            std::memcpy(p->ContainerPtrToValuePtr<void>(data()), &v, sizeof(T));
            return true;
        }
        void set_bool(const wchar_t* name, bool v)
        {
            if (auto* p = CastField<FBoolProperty>(prop(name))) p->SetPropertyValue(p->ContainerPtrToValuePtr<void>(data()), v);
        }
        bool get_bool(size_t i)
        {
            auto* p = CastField<FBoolProperty>(param(i));
            return p && p->GetPropertyValue(p->ContainerPtrToValuePtr<void>(data()));
        }
        template <typename T> T get(const wchar_t* name)
        {
            T v{};
            FProperty* p = prop(name);
            if (p && p->GetSize() >= static_cast<int32>(sizeof(T))) std::memcpy(&v, p->ContainerPtrToValuePtr<void>(data()), sizeof(T));
            return v;
        }
        void run() { m_object->ProcessEvent(m_fn, data()); }

      private:
        UObject* m_object;
        UFunction* m_fn{};
        std::vector<uint8_t> m_block;
        std::vector<FProperty*> m_params;
    };

    bool call_bool(UObject* o, const wchar_t* fn)      // functions whose only parameter is a bool result
    {
        Call c(o, fn);
        if (!c) return false;
        c.run();
        return c.get_bool(0);
    }

    // ---- actors -----------------------------------------------------------------------------------------------
    UObject* root_of(UObject* actor)
    {
        auto** r = actor->GetValuePtrByPropertyNameInChain<UObject*>(L"RootComponent");
        return r ? *r : nullptr;
    }

    // Component fields read every frame go through offsets looked up once (they belong to USceneComponent).
    int32 g_off_loc = -1, g_off_rot = -1, g_off_parent = -1, g_off_root = -1;
    bool resolve_offsets(UObject* actor)
    {
        if (g_off_loc >= 0) return true;
        FProperty* r = actor->GetPropertyByNameInChain(L"RootComponent");
        UObject* root = root_of(actor);
        if (!r || !root) return false;
        FProperty* l = root->GetPropertyByNameInChain(L"RelativeLocation");
        FProperty* o = root->GetPropertyByNameInChain(L"RelativeRotation");
        FProperty* p = root->GetPropertyByNameInChain(L"AttachParent");
        if (!l || !o || !p) return false;
        g_off_root = r->GetOffset_Internal();
        g_off_rot = o->GetOffset_Internal();
        g_off_parent = p->GetOffset_Internal();
        g_off_loc = l->GetOffset_Internal();
        return true;
    }
    // World transform of a scene component. It is not a reflected field, so its place is found once by looking for
    // it: on unattached roots it repeats the relative location. Until it is found the (slow) game functions are used.
    int32 g_off_world = -1;
    int g_world_votes = 0;
    void learn_world_offset(const uint8_t* root, const Vec& loc)
    {
        if (g_world_votes >= 8 || (loc.x == 0 && loc.y == 0) || loc.z == 0) return;
        for (int32 o = g_off_world >= 0 ? g_off_world : 0x100; o < 0x2C0; o += 16)
        {
            Vec at;
            std::memcpy(&at, root + o + 16, sizeof(Vec));
            float q[4];
            std::memcpy(q, root + o, sizeof q);
            float len = q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3];
            if (std::memcmp(&at, &loc, sizeof(Vec)) == 0 && len > 0.99f && len < 1.01f)
            {
                if (o == g_off_world) ++g_world_votes; else { g_off_world = o; g_world_votes = 1; }
                return;
            }
            if (g_off_world >= 0) { g_off_world = -1; g_world_votes = 0; return; }   // did not hold: start over
        }
    }
    Vec rotator_from(const float q[4])                 // same formula as FQuat::Rotator
    {
        const float k = 57.29577951f, x = q[0], y = q[1], z = q[2], w = q[3];
        const float t = z * x - w * y, yaw = std::atan2(2 * (w * z + x * y), 1 - 2 * (y * y + z * z)) * k;
        auto norm = [](float a) { a = std::fmod(a, 360.0f); if (a > 180) a -= 360; if (a < -180) a += 360; return a; };
        if (t < -0.4999995f) return {-90, yaw, norm(-yaw - 2 * std::atan2(x, w) * k)};
        if (t > 0.4999995f) return {90, yaw, norm(yaw - 2 * std::atan2(x, w) * k)};
        return {std::asin(2 * t) * k, yaw, std::atan2(-2 * (w * x + y * z), 1 - 2 * (x * x + y * y)) * k};
    }

    bool read_pose(UObject* actor, Pose& out, bool& attached)
    {
        if (!resolve_offsets(actor)) return false;
        auto* base = reinterpret_cast<uint8_t*>(actor);
        auto* root = *reinterpret_cast<uint8_t**>(base + g_off_root);
        if (!root) return false;
        std::memcpy(&out.loc, root + g_off_loc, sizeof(Vec));
        std::memcpy(&out.rot, root + g_off_rot, sizeof(Vec));
        attached = *reinterpret_cast<void**>(root + g_off_parent) != nullptr;
        if (!attached) learn_world_offset(root, out.loc);
        else if (g_world_votes >= 8)                    // stored relative to the parent: use the world transform
        {
            float q[4];
            std::memcpy(q, root + g_off_world, sizeof q);
            std::memcpy(&out.loc, root + g_off_world + 16, sizeof(Vec));
            out.rot = rotator_from(q);
        }
        else
        {
            { Call c(actor, L"K2_GetActorLocation"); if (c) { c.run(); out.loc = c.get<Vec>(L"ReturnValue"); } }
            { Call c(actor, L"K2_GetActorRotation"); if (c) { c.run(); out.rot = c.get<Vec>(L"ReturnValue"); } }
        }
        return true;
    }

    // The object with this full name. The engine library's search takes 9 ms (45 when there is none), so what was
    // found is remembered for as long as it exists.
    UObject* default_object(const wchar_t* path)
    {
        struct Found { UObject* o; FUObjectItem* slot; FName name; };
        static std::unordered_map<std::wstring, Found> known;
        auto it = known.find(path);
        if (it != known.end())
        {
            const Found& f = it->second;
            if (f.slot && *reinterpret_cast<UObject* const*>(f.slot) == f.o && !f.slot->IsUnreachable() && f.o->GetNamePrivate() == f.name) return f.o;
            known.erase(it);
        }
        UObject* o = UObjectGlobals::StaticFindObject<UObject*>(nullptr, nullptr, path);
        if (o) known.emplace(path, Found{o, UObjectArray::IndexToObject(o->GetInternalIndex()), o->GetNamePrivate()});
        return o;
    }

    // The game mode actor. Searching for it walks every object in the game, so it is remembered until it is gone.
    UObject* game_mode()
    {
        static UObject* found = nullptr;
        static FUObjectItem* slot = nullptr;
        if (found && slot && *reinterpret_cast<UObject* const*>(slot) == found && !slot->IsUnreachable()) return found;
        found = UObjectGlobals::FindFirstOf(L"mainGamemode_C");
        slot = found ? UObjectArray::IndexToObject(found->GetInternalIndex()) : nullptr;
        return found;
    }

    struct FTransform427 { float q[4]; float t[4]; float s[4]; };
    void quat_from(const Vec& r, float q[4])          // same formula as FRotator::Quaternion
    {
        const float k = 3.14159265358979f / 360.0f;
        float sp = std::sin(r.x * k), cp = std::cos(r.x * k), sy = std::sin(r.y * k), cy = std::cos(r.y * k), sr = std::sin(r.z * k), cr = std::cos(r.z * k);
        q[0] = cr * sp * sy - sr * cp * cy;
        q[1] = -cr * sp * cy - sr * cp * sy;
        q[2] = cr * cp * sy - sr * sp * cy;
        q[3] = cr * cp * cy + sr * sp * sy;
    }

    // The engine leaves a body marked as fixed (mobility static) where it is and says nothing. The game makes such things
    // at slightly different places on every copy, so one that has to go somewhere else is marked as movable first (only then: a movable thing costs more to draw).
    void make_movable(UObject* actor, const Pose& to)
    {
        constexpr uint8_t MOVABLE = 2;
        UObject* root = root_of(actor);
        static int32 off = -1;
        if (off < 0)
        {
            FProperty* m = root ? root->GetPropertyByNameInChain(L"Mobility") : nullptr;
            if (!m) return;
            off = m->GetOffset_Internal();
        }
        if (!root || *(reinterpret_cast<uint8_t*>(root) + off) == MOVABLE) return;
        Pose at; bool attached;
        if (read_pose(actor, at, attached) && std::fabs(at.loc.x - to.loc.x) < 0.02f && std::fabs(at.loc.y - to.loc.y) < 0.02f && std::fabs(at.loc.z - to.loc.z) < 0.02f
            && std::fabs(at.rot.x - to.rot.x) < 0.05f && std::fabs(at.rot.y - to.rot.y) < 0.05f && std::fabs(at.rot.z - to.rot.z) < 0.05f) return;
        Call c(root, L"SetMobility");
        if (!c) return;
        c.set(L"NewMobility", MOVABLE);
        c.run();
    }

    void set_pose(UObject* actor, const Pose& pose, bool jump = true)
    {
        make_movable(actor, pose);
        Call c(actor, L"K2_SetActorLocationAndRotation");
        if (!c) return;
        c.set(L"NewLocation", pose.loc);
        c.set(L"NewRotation", pose.rot);
        c.set_bool(L"bSweep", false);
        c.set_bool(L"bTeleport", jump);
        c.run();
    }
    Pose pose_args(const Lua& l)
    {
        float v[6];
        for (float& f : v) f = static_cast<float>(l.get_number());
        return {{v[0], v[1], v[2]}, {v[3], v[4], v[5]}};
    }

    // Dirt tells the ordinary save to ignore it and is saved through its own functions instead.
    bool is_dirt(UObject* actor) { return actor->GetFunctionByNameInChain(L"getPrimitiveData") != nullptr; }

    // Food notes in its record how long this game had been running when it was written, and ripens by the difference when it is
    // read. Another copy has been running for longer or shorter. So what lies about is written as "right now" (0), and what is
    // packed away in the time of the host (g_ahead = how much longer the host has been running).
    double g_ahead = 0;
    double seconds_running()
    {
        Call c(default_object(L"/Script/Engine.Default__GameplayStatics"), L"GetTimeSeconds"); UObject* world = game_mode();
        if (!c || !world) return 0;
        c.set(L"WorldContextObject", world); c.run(); return c.get<float>(L"ReturnValue");
    }
    bool is_food(const std::wstring& path)
    {
        static std::unordered_map<std::wstring, bool> known;
        if (auto it = known.find(path); it != known.end()) return it->second;
        bool yes = false; UObject* cls = default_object(path.c_str());
        for (UStruct* s = static_cast<UStruct*>(cls); s && !yes; s = s->GetSuperStruct()) yes = s->GetName() == L"prop_food_C";
        if (cls) known[path] = yes;
        return yes;
    }
    // stamp(what it says) -> what it should say, for every food in the text
    template <class F> void restamp(std::wstring& text, F&& stamp)
    {
        for (size_t at = text.find(L"class_3_"); at != std::wstring::npos;)
        {
            const size_t next = text.find(L"class_3_", at + 8), from = text.find(L'"', at), to = from == std::wstring::npos ? from : text.find(L'"', from + 1);
            const size_t end = std::min(next, text.size());
            long long grown = 0;
            if (to < end && is_food(text.substr(from + 1, to - from - 1)))
            {
                size_t f = text.find(L"floats_31_", to); if (f < end) f = text.find(L"floats_7_", f); if (f < end) f = text.find(L"=(", f);
                const size_t close = f < end ? text.find(L')', f) : f;
                if (close < end && std::count(text.begin() + f, text.begin() + close, L',') >= 3)
                {
                    const size_t last = text.rfind(L',', close) + 1; wchar_t w[48];
                    swprintf(w, 48, L"%.6f", stamp(std::wcstod(text.c_str() + last, nullptr)));
                    const size_t was = close - last; text.replace(last, was, w); grown = static_cast<long long>(wcslen(w)) - static_cast<long long>(was);
                }
            }
            at = next == std::wstring::npos ? next : next + static_cast<size_t>(grown);
        }
    }

    // The game's own save record of an object, as text.
    bool read_data(UObject* actor, std::wstring& out)
    {
        Call c(actor, is_dirt(actor) ? L"getPrimitiveData" : L"getData");
        if (!c || !c.param(0)) return false;
        c.run();
        FProperty* p = c.param(0);
        out = to_text(p, p->ContainerPtrToValuePtr<void>(c.data()));
        restamp(out, [](double) { return 0.0; });
        return true;
    }
    bool write_data(UObject* actor, std::wstring text)
    {
        restamp(text, [now = seconds_running()](double) { return now; });
        Call c(actor, is_dirt(actor) ? L"loadPrimitiveData" : L"loadData");
        if (!c || !c.param(0)) return false;
        FProperty* p = c.param(0);
        if (!from_text(p, p->ContainerPtrToValuePtr<void>(c.data()), text)) return false;
        c.run();
        return true;
    }
}
