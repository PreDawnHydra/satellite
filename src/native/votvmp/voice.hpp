// Voice chat, joined to the game: rays through its world, keys, and the functions Lua uses. Who may hear whom is
// decided in features/voice.lua.
#pragma once
#include <LuaMadeSimple/LuaMadeSimple.hpp>

namespace votvmp
{
    void register_voice_api(const RC::LuaMadeSimple::Lua& lua);
    void voice_shutdown();
}
