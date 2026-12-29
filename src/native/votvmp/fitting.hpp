// Puts fit.hpp to work on bodies in the game: each body's pose is fitted to its model right after the animation made it.
#pragma once
#include <LuaMadeSimple/LuaMadeSimple.hpp>
namespace votvmp { void register_fit_api(const RC::LuaMadeSimple::Lua& lua); }
