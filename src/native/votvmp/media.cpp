// What a TV or radio plays: times are records the scripting side cannot look into.
#include "pictures.hpp"

#include "reflect.hpp"

namespace
{
    constexpr double TICKS = 10000000.0;                // of the engine's time spans, per second
    double seconds(UObject* player, const wchar_t* fn)
    {
        Call c(player, fn);
        if (!c) return 0;
        c.run();
        const double s = static_cast<double>(c.get<int64_t>(L"ReturnValue")) / TICKS;
        return s > 0 && s < 1e6 ? s : 0;                // a live stream has no end
    }
}

namespace votvmp
{
    void register_media_api(const Lua& lua)
    {
        // VotVMPMedia_Get(player address) -> what is open ("" = nothing), playing, getting ready, seconds, length (0 = none known)
        lua.register_function("VotVMPMedia_Get", [](const Lua& l) -> int {
            auto* o = reinterpret_cast<UObject*>(l.get_integer());
            Call c(o, L"GetUrl");
            if (!c) return 0;
            c.run();
            auto* text = reinterpret_cast<TArray<wchar_t>*>(c.param(0)->ContainerPtrToValuePtr<void>(c.data()));
            const std::string url = text->Num() > 1 ? to_utf8(std::wstring(text->GetData(), static_cast<size_t>(text->Num()) - 1)) : "";
            l.set_string(url);
            l.set_bool(call_bool(o, L"IsPlaying"));
            l.set_bool(call_bool(o, L"IsPreparing"));
            l.set_number(seconds(o, L"GetTime"));
            l.set_number(seconds(o, L"GetDuration"));
            return 5;
        });
        // VotVMPMedia_Seek(player address, seconds) -> ok
        lua.register_function("VotVMPMedia_Seek", [](const Lua& l) -> int {
            auto* o = reinterpret_cast<UObject*>(l.get_integer());
            const double s = l.get_number();
            Call c(o, L"Seek");
            const bool ok = c && s >= 0 && s < 1e6 && c.set(L"Time", static_cast<int64_t>(s * TICKS));
            if (ok) c.run();
            l.set_bool(ok);
            return 1;
        });
    }
}
