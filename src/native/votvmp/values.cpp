#include "values.hpp"

#include "reflect.hpp"
#include <atomic>

// Everything goes through the engine's own text form, the one save records use too. Entries are separated by "\x1f".
namespace
{
    std::string text_of(FProperty* p, void* at)
    {
        FString s;
        p->ExportTextItem(s, at, nullptr, nullptr, 0, nullptr);
        return *s ? to_utf8(*s) : "";
    }
    bool from_text(FProperty* p, void* at, const std::string& text)
    {
        return p->ImportText(to_wide(text).c_str(), at, 0, nullptr, nullptr) != nullptr;
    }
    std::vector<std::string> split(const std::string& s)
    {
        std::vector<std::string> out;
        for (size_t a = 0; a < s.size();)
        {
            size_t b = s.find('\x1f', a);
            if (b == std::string::npos) b = s.size();
            out.push_back(s.substr(a, b - a));
            a = b + 1;
        }
        return out;
    }
    UObject* object_arg(const Lua& l) { return reinterpret_cast<UObject*>(l.get_integer()); }
}

// The game's animation for bodies turns the head to the player of this copy, and only while that player is in front.
// For the bodies of other players it is told a place to look at instead, and that somebody is there to be looked at. The
// second it decides anew in every frame, so it is set again right after each of its scripts.
namespace
{
    struct Head { std::atomic<UObject*> anim{nullptr}; UObject* cls = nullptr; bool* seen = nullptr; };
    Head g_heads[32];
    unsigned g_next_head = 0;

    void look_at(UObject* body, const Vec& at)
    {
        auto** mesh = body->GetValuePtrByPropertyNameInChain<UObject*>(L"Mesh");
        auto** anim = mesh && *mesh ? (*mesh)->GetValuePtrByPropertyNameInChain<UObject*>(L"AnimScriptInstance") : nullptr;
        if (!anim || !*anim) return;
        auto* target = (*anim)->GetValuePtrByPropertyNameInChain<Vec>(L"lookAt");
        auto* custom = (*anim)->GetValuePtrByPropertyNameInChain<bool>(L"customLookAt");
        auto* seen = (*anim)->GetValuePtrByPropertyNameInChain<bool>(L"lookingAtPlayer");
        if (!target || !custom || !seen) return;                             // sitting: another animation
        *target = at; *custom = true; *seen = true;
        for (auto& h : g_heads) if (h.anim.load(std::memory_order_relaxed) == *anim) return;
        Head& h = g_heads[g_next_head++ % 32];
        h.anim = nullptr;
        h.cls = reinterpret_cast<UObject*>((*anim)->GetClassPrivate()); h.seen = seen;
        h.anim = *anim;
    }
}
void votvmp::body_script_ends(UObject* o)
{
    for (auto& h : g_heads)
    {
        UObject* a = h.anim.load(std::memory_order_acquire);
        if (!a) return;
        if (a == o && reinterpret_cast<UObject*>(o->GetClassPrivate()) == h.cls) { *h.seen = true; return; }
    }
}

namespace votvmp
{
    void register_value_api(const Lua& lua)
    {
        // VotVMPValue_Get(object address, name) -> kind, entries
        //   "one": the value.  "record": field=value per entry.  "list": one element per entry.
        lua.register_function("VotVMPValue_Get", [](const Lua& l) -> int {
            UObject* o = object_arg(l);
            std::wstring name = to_wide(l.get_string());
            FProperty* p = o ? o->GetPropertyByNameInChain(name.c_str()) : nullptr;
            if (!p) return 0;
            void* at = p->ContainerPtrToValuePtr<void>(o);
            std::string out;
            if (auto* a = CastField<FArrayProperty>(p))
            {
                auto* arr = reinterpret_cast<TArray<uint8_t>*>(at);
                FProperty* inner = a->GetInner();
                for (int32 i = 0; i < arr->Num(); ++i) out += text_of(inner, reinterpret_cast<uint8_t*>(arr->GetData()) + static_cast<size_t>(i) * inner->GetSize()) + "\x1f";
                l.set_string("list");
            }
            else if (auto* s = CastField<FStructProperty>(p))
            {
                for (FProperty* f : TFieldRange<FProperty>(s->GetStruct().Get(), EFieldIterationFlags::IncludeSuper))
                    out += to_utf8(f->GetName()) + "=" + text_of(f, f->ContainerPtrToValuePtr<void>(at)) + "\x1f";
                l.set_string("record");
            }
            else { out = text_of(p, at); l.set_string("one"); }
            l.set_string(out);
            return 2;
        });
        // VotVMPValue_Set(object address, name, entries, #entries) -> ok      same form; a record may name only some fields
        lua.register_function("VotVMPValue_Set", [](const Lua& l) -> int {
            UObject* o = object_arg(l);
            std::wstring name = to_wide(l.get_string());
            const char* data = l.get_string().data();
            std::string text(data, static_cast<size_t>(l.get_integer()));
            FProperty* p = o ? o->GetPropertyByNameInChain(name.c_str()) : nullptr;
            bool ok = p != nullptr;
            void* at = p ? p->ContainerPtrToValuePtr<void>(o) : nullptr;
            if (!p) {}
            else if (CastField<FArrayProperty>(p))
            {
                // the engine reads a list as "(a,b)"; "()" leaves it as it was, so an empty one is emptied by hand
                std::string all;
                for (auto& e : split(text)) all += (all.empty() ? "" : ",") + e;
                if (all.empty())
                {
                    auto* arr = reinterpret_cast<TArray<uint8_t>*>(at);
                    FProperty* inner = static_cast<FArrayProperty*>(p)->GetInner();
                    for (int32 i = 0; i < arr->Num(); ++i) inner->DestroyValue(reinterpret_cast<uint8_t*>(arr->GetData()) + static_cast<size_t>(i) * inner->GetSize());
                    *(reinterpret_cast<int32*>(at) + 2) = 0;        // Num, right after the data pointer
                }
                else ok = from_text(p, at, "(" + all + ")");
            }
            else if (auto* s = CastField<FStructProperty>(p))
            {
                for (auto& e : split(text))
                {
                    size_t eq = e.find('=');
                    if (eq == std::string::npos) { ok = false; continue; }
                    const auto field = to_wide(e.substr(0, eq));
                    for (FProperty* f : TFieldRange<FProperty>(s->GetStruct().Get(), EFieldIterationFlags::IncludeSuper))
                        if (f->GetName() == field) ok = from_text(f, f->ContainerPtrToValuePtr<void>(at), e.substr(eq + 1)) && ok;
                }
            }
            else ok = from_text(p, at, text);
            l.set_bool(ok);
            return 1;
        });
        // VotVMPValue_Ask(object address, function) -> field=value entries of the record the function hands out
        // VotVMPValue_Tell(object address, function, entries, #entries) -> ok      calls it with such a record
        lua.register_function("VotVMPValue_Ask", [](const Lua& l) -> int {
            UObject* o = object_arg(l);
            Call c(o, to_wide(l.get_string()).c_str());
            auto* s = c ? CastField<FStructProperty>(c.param(0)) : nullptr;
            if (!s) return 0;
            c.run();
            void* at = s->ContainerPtrToValuePtr<void>(c.data());
            std::string out;
            for (FProperty* f : TFieldRange<FProperty>(s->GetStruct().Get(), EFieldIterationFlags::IncludeSuper))
                out += to_utf8(f->GetName()) + "=" + text_of(f, f->ContainerPtrToValuePtr<void>(at)) + "\x1f";
            l.set_string(out);
            return 1;
        });
        lua.register_function("VotVMPValue_Tell", [](const Lua& l) -> int {
            UObject* o = object_arg(l);
            std::wstring fn = to_wide(l.get_string());
            const char* data = l.get_string().data();
            std::string text(data, static_cast<size_t>(l.get_integer()));
            Call c(o, fn.c_str());
            auto* s = c ? CastField<FStructProperty>(c.param(0)) : nullptr;
            bool ok = s != nullptr;
            void* at = s ? s->ContainerPtrToValuePtr<void>(c.data()) : nullptr;
            if (s)
                for (auto& e : split(text))
                {
                    size_t eq = e.find('=');
                    const auto field = to_wide(e.substr(0, eq));
                    for (FProperty* f : TFieldRange<FProperty>(s->GetStruct().Get(), EFieldIterationFlags::IncludeSuper))
                        if (eq != std::string::npos && f->GetName() == field) ok = from_text(f, f->ContainerPtrToValuePtr<void>(at), e.substr(eq + 1)) && ok;
                }
            if (ok) c.run();
            l.set_bool(ok);
            return 1;
        });
        // VotVMPValue_All(object address) -> name=text entries of everything the game's own classes add to it (for audits)
        lua.register_function("VotVMPValue_All", [](const Lua& l) -> int {
            UObject* o = object_arg(l);
            std::string out;
            for (UStruct* s = o ? static_cast<UStruct*>(reinterpret_cast<UObject*>(o->GetClassPrivate())) : nullptr; s && s->GetFullName().find(L" /Game/") != std::wstring::npos; s = s->GetSuperStruct())
                for (FProperty* p : TFieldRange<FProperty>(s, EFieldIterationFlags::None))
                {
                    const auto kind = p->GetClass().GetName();
                    if (kind == L"ObjectProperty" || kind.find(L"Delegate") != std::wstring::npos || p->GetName() == L"UberGraphFrame") continue;
                    auto t = text_of(p, p->ContainerPtrToValuePtr<void>(o));
                    if (t.size() > 300) t = t.substr(0, 300);
                    for (auto& c : t) if (c == '\n' || c == '\r' || c == '\x1f') c = ' ';
                    out += to_utf8(p->GetName()) + "=" + t + "\x1f";
                }
            l.set_string(out);
            return 1;
        });
        // VotVMPBody_Place(body address, x y z pitch yaw vx vy vz, name plate address or 0, x y z yaw,
        //                  x y z looked at, jump)      jump = not a step: hair and cloth do not swing from it
        // One call instead of a dozen for every other player in every frame.
        lua.register_function("VotVMPBody_Place", [](const Lua& l) -> int {
            UObject* body = object_arg(l);
            float v[8]; for (float& f : v) f = static_cast<float>(l.get_number());
            UObject* plate = object_arg(l);
            float n[4]; for (float& f : n) f = static_cast<float>(l.get_number());
            float at[3]; for (float& f : at) f = static_cast<float>(l.get_number());
            if (body) look_at(body, {at[0], at[1], at[2]});
            bool jump = l.get_bool();
            if (body) set_pose(body, {{v[0], v[1], v[2]}, {v[3], v[4], 0}}, jump);
            if (!body) {}
            else if (auto** m = body->GetValuePtrByPropertyNameInChain<UObject*>(L"CharacterMovement"); m && *m)
                if (auto* vel = (*m)->GetValuePtrByPropertyNameInChain<Vec>(L"Velocity")) *vel = {v[5], v[6], v[7]};
            if (plate)
            {
                Call c(plate, L"K2_SetWorldLocationAndRotation");
                if (c) { c.set(L"NewLocation", Vec{n[0], n[1], n[2]}); c.set(L"NewRotation", Vec{0, n[3], 0}); c.set_bool(L"bTeleport", true); c.run(); }
            }
            return 0;
        });
        // VotVMPBody_Look(body address, x y z)
        lua.register_function("VotVMPBody_Look", [](const Lua& l) -> int {
            UObject* body = object_arg(l);
            float at[3]; for (float& f : at) f = static_cast<float>(l.get_number());
            if (body) look_at(body, {at[0], at[1], at[2]});
            return 0;
        });
        // VotVMPValue_Load(asset path) -> ok      also finds what came in added paks, which the game's own list of
        // assets (and so LoadAsset) knows nothing about
        lua.register_function("VotVMPValue_Load", [](const Lua& l) -> int {
            std::string path(l.get_string());
            Call c(default_object(L"/Script/Engine.Default__KismetSystemLibrary"), L"LoadAsset_Blocking");
            FProperty* p = c ? c.prop(L"Asset") : nullptr;
            bool ok = p && from_text(p, p->ContainerPtrToValuePtr<void>(c.data()), path);
            if (ok) { c.run(); ok = c.get<UObject*>(L"ReturnValue") != nullptr; }
            l.set_bool(ok);
            return 1;
        });
        // VotVMPValue_Call(object address, function, "name=text\x1f...") -> ok
        lua.register_function("VotVMPValue_Call", [](const Lua& l) -> int {
            UObject* o = object_arg(l);
            std::wstring fn = to_wide(l.get_string());
            std::string params(l.get_string());
            Call c(o, fn.c_str());
            bool ok = static_cast<bool>(c);
            for (auto& e : c ? split(params) : std::vector<std::string>{})
            {
                size_t eq = e.find('=');
                FProperty* p = eq == std::string::npos ? nullptr : c.prop(to_wide(e.substr(0, eq)).c_str());
                ok = ok && p && from_text(p, p->ContainerPtrToValuePtr<void>(c.data()), e.substr(eq + 1));
            }
            if (ok) c.run();
            l.set_bool(ok);
            return 1;
        });
    }
}
