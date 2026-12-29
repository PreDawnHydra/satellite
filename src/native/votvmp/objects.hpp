// World object access for the sync layer: which saveable actors exist, where they are, their saved state as text,
// and the few operations needed to create, move and remove them. Policy (who owns what, what is sent) is in Lua.
#pragma once
#include <LuaMadeSimple/LuaMadeSimple.hpp>

namespace votvmp
{
    void register_object_api(const RC::LuaMadeSimple::Lua& lua);
    void objects_unreal_ready();   // call once from on_unreal_init: installs the actor begin/end play hooks
    void objects_shutdown();
}
