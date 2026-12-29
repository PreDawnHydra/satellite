// Reading and writing single values of the game's objects as text: numbers, records and lists of the shared save.
#pragma once
#include <LuaMadeSimple/LuaMadeSimple.hpp>
namespace RC::Unreal { class UObject; }
namespace votvmp
{
    void register_value_api(const RC::LuaMadeSimple::Lua& lua);
    void body_script_ends(RC::Unreal::UObject* o);      // keeps the heads of other players' bodies turned where they look
}
