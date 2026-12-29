// The stage: everything that acts in the world without being a saved object (creatures, visitors, effects, the
// actors of an event). Each has one owner, the copy whose game runs its scripts. On every other copy it is a husk:
// the same actor with its scripts switched off, moved and dressed by the owner's reports. Policy is in Lua.
#pragma once
#include <LuaMadeSimple/LuaMadeSimple.hpp>

namespace RC::Unreal { class UObject; struct FFrame; }

namespace votvmp
{
    void register_stage_api(const RC::LuaMadeSimple::Lua& lua);
    void stage_shutdown();
    unsigned long stage_game_thread();                  // script hooks only look at this one
    void stage_note_thread();                           // call on the game thread
    void stage_begin_play(RC::Unreal::UObject* actor);
    void stage_end_play(RC::Unreal::UObject* actor);
    void stage_script_begins(RC::Unreal::UObject* object, RC::Unreal::FFrame& stack);
    void stage_script_ends(RC::Unreal::UObject* object, RC::Unreal::FFrame& stack);
    bool stage_owns_class(RC::Unreal::UObject* cls);    // saved things that are alive: the stage looks after them
    bool stage_echo_makes();                            // the running script belongs to an echo (see stage.cpp)
    void stage_discard(RC::Unreal::UObject* actor);
    bool is_saveable(RC::Unreal::UObject* actor);      // objects.cpp
}
