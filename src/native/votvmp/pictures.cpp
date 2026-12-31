#include "pictures.hpp"

#include "reflect.hpp"

// One element of the save's picture lists: a record whose only field is a list of bytes.
namespace
{
    using Bytes = TArray<uint8_t>;
    struct Picture { Bytes bytes; };
    TArray<Picture>* pictures(UObject* o, const std::wstring& name)
    {
        auto* p = o ? CastField<FArrayProperty>(o->GetPropertyByNameInChain(name.c_str())) : nullptr;
        if (!p || p->GetInner()->GetSize() != sizeof(Picture)) return nullptr;
        return reinterpret_cast<TArray<Picture>*>(p->ContainerPtrToValuePtr<void>(o));
    }
    int64_t sum_of(const Bytes& b)                      // 0 = no picture
    {
        const uint8_t* d = b.GetData();
        const size_t n = static_cast<size_t>(b.Num());
        if (!n) return 0;
        uint64_t h = 0xcbf29ce484222325ull ^ n;
        size_t i = 0;
        for (; i + 8 <= n; i += 8) { uint64_t v; std::memcpy(&v, d + i, 8); h = (h ^ v) * 0x9E3779B97F4A7C15ull; h ^= h >> 29; }
        for (; i < n; ++i) h = (h ^ d[i]) * 0x100000001b3ull;
        return h ? static_cast<int64_t>(h) : 1;
    }
    UObject* address_arg(const Lua& l) { return reinterpret_cast<UObject*>(l.get_integer()); }

    // ---- strokes on a window ----------------------------------------------------------------------------------
    // The game asks the sponge for its brush ("wash"), then opens the window's canvas ("canvas") and draws the brush there.
    // When the canvas is opened everything about the stroke is known.
    struct Stroke { UObject* window; std::string material; float col, opac, x, y, size; };
    std::vector<Stroke> g_strokes;
    UObject *g_wash = nullptr, *g_canvas = nullptr, *g_sponge = nullptr;
    bool g_own = false;                                 // we are drawing somebody else's stroke

    template <typename T> T value(UObject* o, const wchar_t* name, T otherwise)
    {
        auto* p = o ? o->GetValuePtrByPropertyNameInChain<T>(name) : nullptr;
        return p ? *p : otherwise;
    }
    struct Vec2 { float x, y; };
}

namespace votvmp
{
    void pictures_shutdown() { g_strokes.clear(); g_wash = g_canvas = g_sponge = nullptr; }

    void picture_script_begins(UObject* object, UObject* function)
    {
        if (!g_canvas || g_own) return;
        if (function == g_wash) { g_sponge = object; return; }
        if (function != g_canvas || !g_sponge) return;
        UObject* sponge = g_sponge;
        g_sponge = nullptr;
        UObject* brush = value<UObject*>(sponge, L"dynmat", nullptr);
        UObject* parent = value<UObject*>(brush, L"Parent", nullptr);
        if (!parent || g_strokes.size() >= 256) return;
        Call c(brush, L"K2_GetScalarParameterValue");
        if (!c) return;
        c.set(L"ParameterName", FName(L"opac", FNAME_Add));
        c.run();
        const Vec2 at = value<Vec2>(object, L"a", {0, 0});
        auto path = to_utf8(parent->GetFullName());
        path = path.substr(path.find(' ') + 1);
        g_strokes.push_back({object, path, value<float>(sponge, L"col", 0), c.get<float>(L"ReturnValue"), at.x, at.y, value<float>(sponge, L"size", 0)});
    }

    void register_picture_api(const Lua& lua)
    {
        // VotVMPPic_Count(object address, list) -> how many places the list has       nothing if there is no such list
        lua.register_function("VotVMPPic_Count", [](const Lua& l) -> int {
            UObject* o = address_arg(l); auto* a = pictures(o, to_wide(l.get_string()));
            if (!a) return 0;
            l.set_integer(a->Num()); return 1;
        });
        // VotVMPPic_Sum(object address, list, place from 0) -> number, 0 = empty
        lua.register_function("VotVMPPic_Sum", [](const Lua& l) -> int {
            UObject* o = address_arg(l); auto* a = pictures(o, to_wide(l.get_string())); auto i = l.get_integer();
            if (!a || i < 0 || i >= a->Num()) return 0;
            l.set_integer(sum_of(a->GetData()[i].bytes)); return 1;
        });
        // VotVMPPic_Get(object address, list, place) -> bytes
        lua.register_function("VotVMPPic_Get", [](const Lua& l) -> int {
            UObject* o = address_arg(l); auto* a = pictures(o, to_wide(l.get_string())); auto i = l.get_integer();
            if (!a || i < 0 || i >= a->Num()) return 0;
            const Bytes& b = a->GetData()[i].bytes;
            l.set_string(std::string_view(reinterpret_cast<const char*>(b.GetData()), static_cast<size_t>(b.Num())));
            return 1;
        });
        // VotVMPPic_Set(object address, list, place, bytes, #bytes) -> ok       the list grows as needed
        lua.register_function("VotVMPPic_Set", [](const Lua& l) -> int {
            UObject* o = address_arg(l); auto* a = pictures(o, to_wide(l.get_string())); auto i = l.get_integer();
            const char* data = l.get_string().data(); auto n = l.get_integer();
            const bool ok = a && i >= 0 && i < 65536 && n >= 0;
            if (ok)
            {
                if (i >= a->Num()) a->AddZeroed(static_cast<int32>(i) + 1 - a->Num());
                Bytes& b = a->GetData()[i].bytes;
                b.SetNumUninitialized(static_cast<int32>(n));
                if (n) std::memcpy(b.GetData(), data, static_cast<size_t>(n));
            }
            l.set_bool(ok); return 1;
        });
        // VotVMPPic_Texture(object address, list of bytes pictures, place, list of textures) -> ok     makes the picture that is shown
        lua.register_function("VotVMPPic_Texture", [](const Lua& l) -> int {
            UObject* o = address_arg(l); auto* a = pictures(o, to_wide(l.get_string())); auto i = l.get_integer();
            UObject* holder = address_arg(l);
            auto* p = holder ? CastField<FArrayProperty>(holder->GetPropertyByNameInChain(to_wide(l.get_string()).c_str())) : nullptr;
            auto* shown = p ? reinterpret_cast<TArray<UObject*>*>(p->ContainerPtrToValuePtr<void>(holder)) : nullptr;
            bool ok = a && shown && i >= 0 && i < a->Num();
            if (ok)
            {
                if (i >= shown->Num()) shown->AddZeroed(static_cast<int32>(i) + 1 - shown->Num());
                UObject* tex = nullptr;
                const Bytes& b = a->GetData()[i].bytes;
                if (b.Num())
                {
                    Call c(default_object(L"/Script/LowEntryExtendedStandardLibrary.Default__LowEntryExtendedStandardLibrary"), L"BytesToImage");
                    FProperty* q = c ? c.param(0) : nullptr;
                    if (q)
                    {
                        auto* in = reinterpret_cast<Bytes*>(q->ContainerPtrToValuePtr<void>(c.data()));
                        in->SetNumUninitialized(b.Num());
                        std::memcpy(in->GetData(), b.GetData(), static_cast<size_t>(b.Num()));
                        c.set(L"ImageFormat", static_cast<uint8_t>(2));
                        c.set(L"Length", static_cast<int32>(2147483647));
                        c.run();
                        tex = c.get<UObject*>(L"ReturnValue");
                    }
                    ok = tex != nullptr;
                }
                shown->GetData()[i] = tex;
            }
            l.set_bool(ok); return 1;
        });
        // VotVMPDraw_Watch(path of the function that hands out the brush, path of the one that opens the canvas) -> ok     "" = stop
        lua.register_function("VotVMPDraw_Watch", [](const Lua& l) -> int {
            std::wstring wash = to_wide(l.get_string()), canvas = to_wide(l.get_string());
            pictures_shutdown();
            if (!wash.empty()) { g_wash = default_object(wash.c_str()); g_canvas = default_object(canvas.c_str()); }
            if (!g_wash || !g_canvas) g_wash = g_canvas = nullptr;
            l.set_bool(g_canvas != nullptr); return 1;
        });
        // VotVMPDraw_Take() -> one stroke of this copy's player: window address, material, col, opac, x, y, size     nothing when there is none
        lua.register_function("VotVMPDraw_Take", [](const Lua& l) -> int {
            if (g_strokes.empty()) return 0;
            const Stroke s = g_strokes.front();
            g_strokes.erase(g_strokes.begin());
            l.set_integer(reinterpret_cast<int64_t>(s.window)); l.set_string(s.material);
            for (float f : {s.col, s.opac, s.x, s.y, s.size}) l.set_number(f);
            return 7;
        });
        // VotVMPDraw_Stroke(window address, material, col, opac, x, y, size, degrees) -> ok
        lua.register_function("VotVMPDraw_Stroke", [](const Lua& l) -> int {
            UObject* window = address_arg(l);
            std::wstring path = to_wide(l.get_string());
            float v[6]; for (float& f : v) f = static_cast<float>(l.get_number());
            bool ok = false;
            UObject* parent = window ? default_object(path.c_str()) : nullptr;
            auto* material = static_cast<UClass*>(default_object(L"/Script/Engine.MaterialInterface"));
            if (parent && (!material || !parent->IsA(material))) parent = nullptr;        // the name came from another computer
            UObject* brush = parent;
            if (parent && v[1] >= 0)                      // a brush with its own strength; below 0: the material as it is
            {
                Call c(default_object(L"/Script/Engine.Default__KismetMaterialLibrary"), L"CreateDynamicMaterialInstance");
                if (c)
                {
                    c.set(L"WorldContextObject", window); c.set(L"Parent", parent); c.run();
                    brush = c.get<UObject*>(L"ReturnValue");
                }
                for (int i = 0; brush && i < 2; ++i)
                {
                    Call s(brush, L"SetScalarParameterValue");
                    if (s) { s.set(L"ParameterName", FName(i ? L"opac" : L"col", FNAME_Add)); s.set(L"Value", v[i]); s.run(); }
                }
            }
            if (brush)
            {
                g_own = true;
                { Call c(window, L"Canvas"); if (c) c.run(); }
                g_own = false;
                Call d(value<UObject*>(window, L"canv", nullptr), L"K2_DrawMaterial");
                if (d)
                {
                    d.set(L"RenderMaterial", brush); d.set(L"ScreenPosition", Vec2{v[2], v[3]}); d.set(L"ScreenSize", Vec2{v[4], v[4]});
                    d.set(L"CoordinatePosition", Vec2{0, 0}); d.set(L"CoordinateSize", Vec2{1, 1}); d.set(L"Rotation", v[5]); d.set(L"PivotPoint", Vec2{0.5f, 0.5f});
                    d.run(); ok = true;
                }
            }
            l.set_bool(ok); return 1;
        });
    }
}
