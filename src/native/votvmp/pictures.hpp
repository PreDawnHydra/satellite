// Pictures the save keeps as raw bytes (photos, printed photos, drawings), and what is wiped off or painted onto a window.
#pragma once
#include <LuaMadeSimple/LuaMadeSimple.hpp>
namespace RC::Unreal { class UObject; struct FFrame; }
namespace votvmp
{
    void register_picture_api(const RC::LuaMadeSimple::Lua& lua);
    void register_media_api(const RC::LuaMadeSimple::Lua& lua);          // media.cpp
    void picture_script_begins(RC::Unreal::UObject* object, RC::Unreal::UObject* function);
    void pictures_shutdown();
}
