// What surfaces do to sound: how much of it they swallow, scatter and let through. By octaves, 125 Hz to 8 kHz.
// Swallowed: measured values as collected by Vorländer (Auralization, 2008), taken from the tables of pyroomacoustics; ground, grass, gravel
// and snow after Egan (Architectural Acoustics). Sheet metal, the ceiling boards and the scattering are estimates.
// The game says what each surface is made of (the names of its physical materials); kind_of() sorts these names.
#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <string>
#include <string_view>

namespace votvmp::voice
{
    inline constexpr int BANDS = 7;
    using Bands = std::array<float, BANDS>;
    enum class Made : uint8_t { Unknown, Concrete, Rock, Tile, Plaster, Board, Wood, Crate, Metal, Glass, Water, Carpet, Soft, Rubber, Soil, Gravel, Grass, Snow, Open, Count };
    struct Stuff { Bands swallow; float scatter, density, solid; };           // solid: metres of it there are in a wall at most, however thick (doors and machines are hollow)
    inline constexpr Stuff STUFF[static_cast<int>(Made::Count)] = {
        /* Unknown  */ {{0.04f, 0.04f, 0.05f, 0.05f, 0.05f, 0.06f, 0.06f}, 0.3f, 800, 1},
        /* Concrete */ {{0.02f, 0.03f, 0.03f, 0.03f, 0.04f, 0.07f, 0.07f}, 0.2f, 2300, 1},
        /* Rock     */ {{0.02f, 0.02f, 0.03f, 0.04f, 0.05f, 0.05f, 0.05f}, 0.5f, 2600, 1},
        /* Tile     */ {{0.01f, 0.01f, 0.01f, 0.02f, 0.02f, 0.02f, 0.02f}, 0.1f, 2300, 1},
        /* Plaster  */ {{0.15f, 0.10f, 0.06f, 0.04f, 0.04f, 0.05f, 0.05f}, 0.1f, 700, 0.026f},
        /* Board    */ {{0.25f, 0.30f, 0.35f, 0.45f, 0.50f, 0.50f, 0.50f}, 0.3f, 300, 0.03f},          // ceilings hung in offices, cardboard
        /* Wood     */ {{0.18f, 0.12f, 0.10f, 0.09f, 0.08f, 0.07f, 0.07f}, 0.2f, 600, 0.04f},
        /* Crate    */ {{0.27f, 0.23f, 0.22f, 0.15f, 0.10f, 0.07f, 0.06f}, 0.5f, 600, 0.03f},
        /* Metal    */ {{0.10f, 0.08f, 0.06f, 0.05f, 0.04f, 0.04f, 0.04f}, 0.2f, 7800, 0.003f},
        /* Glass    */ {{0.10f, 0.05f, 0.04f, 0.03f, 0.03f, 0.03f, 0.03f}, 0.05f, 2500, 0.006f},
        /* Water    */ {{0.01f, 0.01f, 0.01f, 0.02f, 0.02f, 0.02f, 0.02f}, 0.1f, 1000, 1},
        /* Carpet   */ {{0.03f, 0.09f, 0.25f, 0.31f, 0.33f, 0.44f, 0.44f}, 0.3f, 2300, 1},             // lies on concrete
        /* Soft     */ {{0.30f, 0.45f, 0.65f, 0.56f, 0.59f, 0.71f, 0.71f}, 0.5f, 100, 0.10f},
        /* Rubber   */ {{0.02f, 0.03f, 0.03f, 0.03f, 0.03f, 0.02f, 0.02f}, 0.2f, 1000, 0.005f},
        /* Soil     */ {{0.15f, 0.25f, 0.40f, 0.55f, 0.60f, 0.60f, 0.60f}, 0.6f, 1700, 1},
        /* Gravel   */ {{0.25f, 0.60f, 0.65f, 0.70f, 0.75f, 0.80f, 0.80f}, 0.7f, 1700, 1},
        /* Grass    */ {{0.11f, 0.26f, 0.60f, 0.69f, 0.92f, 0.99f, 0.99f}, 0.7f, 1700, 1},
        /* Snow     */ {{0.45f, 0.75f, 0.90f, 0.95f, 0.95f, 0.95f, 0.95f}, 0.6f, 1700, 1},             // on the ground
        /* Open     */ {{1, 1, 1, 1, 1, 1, 1}, 0, 0, 0},                                               // fences and grates: sound goes through
    };
    inline const Stuff& stuff(uint8_t made) { return STUFF[made < static_cast<int>(Made::Count) ? made : 0]; }
    // What stands about in rooms and is too small for the rays (furniture, shelves, people) swallows some too. An estimate.
    inline constexpr Bands THINGS = {0.05f, 0.05f, 0.05f, 0.06f, 0.06f, 0.06f, 0.06f};
    // Air, share of the energy per metre at 20 degrees and half full of damp (ISO 9613-1, rounded)
    inline constexpr Bands AIR = {0.0001f, 0.0003f, 0.0006f, 0.0011f, 0.0022f, 0.0068f, 0.024f};
    // Mouths send highs forward and lows all around: that much less of them gets into the room as a whole
    inline constexpr Bands MOUTH = {1, 1, 0.95f, 0.85f, 0.7f, 0.56f, 0.45f};

    inline uint8_t kind_of(std::string_view name)
    {
        std::string n(name); for (char& c : n) if (c >= 'A' && c <= 'Z') c = static_cast<char>(c + 32);
        auto has = [&](const char* w) { return n.find(w) != std::string::npos; };
        auto is = [](Made m) { return static_cast<uint8_t>(m); };
        if (has("chainlink") || has("grate")) return is(Made::Open);
        if (has("concrete") || has("brick")) return is(Made::Concrete);
        if (has("rock") || has("stone") || has("coal")) return is(Made::Rock);
        if (has("tile") || has("marble") || has("ceramic")) return is(Made::Tile);
        if (has("drywall") || has("plaster")) return is(Made::Plaster);
        if (has("cardboard") || has("paper")) return is(Made::Board);
        if (has("crate")) return is(Made::Crate);
        if (has("wood")) return is(Made::Wood);
        if (has("metal") || has("vehicle") || has("device") || has("paintcan") || has("gold") || n == "can" || n == "battery") return is(Made::Metal);
        if (has("glass") || has("bottle")) return is(Made::Glass);
        if (has("ice") || has("water")) return is(Made::Water);
        if (has("carpet")) return is(Made::Carpet);
        if (has("soft") || n == "bag" || has("flesh") || has("food") || has("fruit")) return is(Made::Soft);
        if (has("rubber") || has("plastic") || has("tire") || has("wheel")) return is(Made::Rubber);
        if (has("dirt") || has("sand") || has("goop") || has("soil")) return is(Made::Soil);
        if (has("gravel")) return is(Made::Gravel);
        if (has("grass")) return is(Made::Grass);
        if (has("snow")) return is(Made::Snow);
        return is(Made::Unknown);
    }

    // How a room rings: seconds until each octave is 60 dB down, how loud each is against the one at 500 Hz, and how far it is
    // from wall to wall on average (it takes that long until the room answers).
    struct Ring
    {
        Bands seconds{0.3f, 0.3f, 0.3f, 0.3f, 0.3f, 0.3f, 0.3f}, loud{1, 1, 1, 1, 1, 1, 1};
        float across{4};
        float middle() const { return 0.5f * (seconds[2] + seconds[3]); }
        static Ring even(float s) { Ring r; r.seconds.fill(s); return r; }
    };

    // What a wall takes at 500 Hz, dB. Heavy walls take more: the mass law, 6 dB for each doubling. Real ones leak at their edges, and a game in which
    // concrete is the end of all talk is no fun: so three fifths of what is measured in laboratories.
    inline float wall_loss(uint8_t made, float thick)
    {
        const Stuff& s = stuff(made); const float mass = s.density * std::clamp(thick, 0.002f, s.solid);
        return 3 + 0.6f * std::max(0.0f, 20 * std::log10(std::max(mass, 1.0f) * 500) - 47);
    }
    // and from which frequency on hardly anything is left: thin sheets sound clearer than walls
    inline float wall_cutoff(uint8_t made, float thick)
    {
        const Stuff& s = stuff(made); const float mass = s.density * std::clamp(thick, 0.002f, s.solid);
        return std::clamp(2600 / std::sqrt(std::max(mass, 4.0f) / 4), 150.0f, 2000.0f);
    }
}
