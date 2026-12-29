// Where the feet go. Walking, the game's own movement leads: what a foot does, how it is turned and when it comes down belong together
// and stay together. It only knows straight ahead, so the whole path of the feet is turned round to the way the body really goes
// (run the other way for going backwards) and made a little longer, because the game's steps are far too short for its speed. That
// is as far as it goes: legs that are to reach further look stretched, a little sliding does not show.
// Standing, feet stay where they are on the ground and step after a body that turns, one at a time.
// Between the two, and whenever a foot is to be somewhere else all at once, it goes there from where it is seen: whatever keys are
// pressed at whatever moment, no foot leaps.
// Every landing is counted, for the sound of it.
// Plain C++ without the engine, places in centimetres: "ground" is the world seen from above, "own" is seen from the body (+y ahead,
// right hand at -x). The same turn goes the same way round in both.
#pragma once
#include <algorithm>
#include <cmath>

namespace fit
{
    struct Gait
    {
        // told in every frame
        bool on = false; float x = 0, y = 0, turn = 0, scale = 0.9f;             // the body on the ground: place, turn (radians) of its own x axis, size
        float vx = 0, vy = 0;                                                   // how fast it goes there
        float crouch = 0;                                                       // 0 to 1: crouched and still, one foot stands ahead of the other
        float twist = 0;                                                        // how far it looks to the side, radians
        float leg = 13, hips = 19, stride = 1, inner = 4;                                              // how far apart the middles of two legs have to be at the knees; between the hip joints; how long its steps are against the game's; from the ankle to the inner edge of the foot
        // kept
        struct Foot
        {
            float x = 0, y = 0, turn = 0, from_x = 0, from_y = 0, from_turn = 0, t = 1, time = 0.3f, high = 0;      // standing: its place; its step: from where, how far through (1 = stands), how long, how high
            float seen[4] = {}, late[4] = {};                                   // own place (x, y, height) and turn as last seen; how far that still is from where it should be
            float was = 0; bool up = false, falls = false;                      // walking: height of the sole a moment ago; off the ground; coming down
        } foot[2];
        float at_ease[2][2] = {};                                               // how the game's movement stands, seen from the body
        bool fresh = true, walked = false; float faced = 0, go = 0, way = 0, ahead = 1; int landings = 0, side = 0; float weight = 0; bool back = false;      // way: from the hips to where it goes, less half a turn if backwards; ahead: 1, or -1 = backwards
        // worked out
        float turned[2] = {}, roll = 1, tiptoe[2] = {}, sway = 0, dip = 0; bool tight = false;      // roll: how much of the game's turning of the foot over heel and toes is kept, less than 0 = the other way round; tiptoe: heel up, radians
    };
    constexpr float AHEAD[2] = {-22, 15};                                       // crouched: how far each foot is ahead of the hips' middle
    inline float wrap(float a) { return std::remainder(a, 6.2831853f); }

    // home = where the feet belong under the hips; feet = where the game's movement has them now, changed in place; sole = how high the
    // lowest point of each is then. own places, seconds since the last time. air = 0 to 1, off the ground.
    template <class V> void walk(Gait& g, float seconds, const V (&home)[2], V (&feet)[2], const float (&sole)[2], float air)
    {
        constexpr float WALKS = 40, HALF = 3.1415927f;
        const float dt = std::clamp(seconds, 0.f, 0.25f), c = std::cos(g.turn), s = std::sin(g.turn), v = std::hypot(g.vx, g.vy);
        auto ground = [&](float ox, float oy, float& gx, float& gy) { gx = g.x + (ox * c - oy * s) * g.scale; gy = g.y + (ox * s + oy * c) * g.scale; };
        auto own = [&](float gx, float gy, float& ox, float& oy) { float dx = (gx - g.x) / g.scale, dy = (gy - g.y) / g.scale; ox = dx * c + dy * s; oy = -dx * s + dy * c; };
        auto smooth = [](float t) { t = std::clamp(t, 0.f, 1.f); return t * t * (3 - 2 * t); };
        const bool goes = v > WALKS; const float way = goes ? wrap(std::atan2(-g.vx * s + g.vy * c, g.vx * c + g.vy * s) - HALF / 2) : 0;      // 0 = ahead
        if (goes && std::fabs(way) > HALF * 0.56f) g.back = true; else if (goes && std::fabs(way) < HALF * 0.44f) g.back = false;
        const float bent = goes ? std::clamp(g.back ? wrap(way - HALF) : way, -0.75f, 0.75f) : g.way;          // no further round than legs go without crossing: the hips come after
        const bool anew = g.fresh || seconds > 0.5f;
        if (anew)
        {
            g.go = goes ? 1.f : 0.f; g.way = bent; g.ahead = g.back ? -1.f : 1.f;
            for (int i = 0; i < 2; ++i) { auto& f = g.foot[i]; f = {}; ground(feet[i].x, feet[i].y, f.x, f.y); f.turn = g.turn; f.was = sole[i]; g.at_ease[i][0] = goes ? home[i].x : feet[i].x; g.at_ease[i][1] = goes ? home[i].y : feet[i].y; }
            g.fresh = false;
        }
        g.go = std::clamp(g.go + (goes || air > 0.3f ? dt : -dt) / 0.25f, 0.f, 1.f);
        // the way changes softly; between ahead and backwards the steps get short, on the spot, and long again
        { const float k = 1 - std::exp(-dt / 0.09f); g.way += std::clamp(bent - g.way, -HALF, HALF) * k; g.ahead += ((g.back ? -1.f : 1.f) - g.ahead) * k; }
        const float share = smooth(g.go * 1.2f), cw = std::cos(g.way), sw = std::sin(g.way), aside = goes ? std::fabs(std::sin(way)) : 0, longer = g.stride * (1.08f + std::clamp((400 - v) / 250, 0.f, 1.f) * 0.42f) * (1 - 0.12f * aside);      // creeping, its steps are the shortest of all; to the side nobody strides out
        g.roll = 1 - share * (1 - (g.ahead > 0 ? g.ahead : g.ahead * 0.15f)); g.tiptoe[0] = g.tiptoe[1] = 0; g.sway = g.dip = 0;

        // standing: everybody has a way of their own; and what has turned away from under the body is brought after it
        V ease[2] = {feet[0], feet[1]};
        for (int i = 0; i < 2; ++i)
        {
            if (v < 1 && g.go <= 0) for (int k = 0; k < 2; ++k) g.at_ease[i][k] += ((k ? feet[i].y : feet[i].x) - g.at_ease[i][k]) * std::min(1.f, dt * 4);
            const float out = std::max(std::fabs(g.at_ease[i][0]), g.leg * 0.4f); ease[i].x = i ? out : -out; ease[i].y = g.at_ease[i][1] + (home[i].y + AHEAD[i] - g.at_ease[i][1]) * g.crouch;
        }
        V steps[2] = {feet[0], feet[1]};
        for (int i = 0; i < 2; ++i)
        {
            const float along = (feet[i].y - home[i].y) * (g.ahead > 0 ? longer : longer * 0.77f) * g.ahead;
            if (g.ahead < 0) g.tiptoe[i] = -g.ahead * share * 0.6f * smooth((-along - 5) / 35);      // reaching back, the toes come down first
            // thick legs and wide feet need a wider track to get past each other
            const float side = std::fabs(home[i].x), wider = std::clamp(std::max(g.leg * 0.5f + 0.5f, g.inner + 2) - side, 0.f, 3.f) * share, x = feet[i].x + std::copysign(wider, home[i].x);
            steps[i].x = x * cw - along * sw; steps[i].y = home[i].y + x * sw + along * cw;
            // backwards nobody kicks up their heels
            const float lift = std::max(0.f, feet[i].z - home[i].z); steps[i].z = feet[i].z - lift * (1 - (0.88f - 0.38f * (1 - g.ahead) / 2) * g.stride * (1 - 0.35f * g.crouch));      // and nobody who creeps lifts them high
        }
        float at[2][2], ups[2] = {}; const bool walking = goes || g.go > 0.5f || air > 0.3f;
        if (walking)
        {
            for (int i = 0; i < 2; ++i)
            {
                auto& f = g.foot[i]; f.t = 1; at[i][0] = steps[i].x; at[i][1] = steps[i].y;
                // It lands when the lowest point of the sole comes down on the ground; told a moment before, a sound takes its time.
                const float soon = dt > 0 ? sole[i] + (sole[i] - f.was) / dt * 0.035f : sole[i];
                f.falls = sole[i] - f.was < -60 * dt || (f.falls && sole[i] - f.was < -20 * dt);      // or when it stops coming down: on a step, on a slope
                if (f.up && (soon < 1.6f || (sole[i] <= 3.5f && f.falls && sole[i] - f.was > -20 * dt))) { f.up = f.falls = false; if (air < 0.3f) { ++g.landings; g.side = i; g.weight = 1; } }
                else if (sole[i] > 3.5f && sole[i] >= f.was) f.up = true;
            }
            g.tight = false;
        }
        else
        {
            float far[2], round[2];
            for (int i = 0; i < 2; ++i)
            {
                // Spinning round faster than anybody steps, the soles turn along on the ground, before the legs wind round each other.
                auto& f = g.foot[i]; f.up = false; constexpr float WINDS = 1.4f; auto along = [&](float& px, float& py, float& turn) { const float lag = wrap(g.turn - turn), by = lag - std::clamp(lag, -WINDS, WINDS); if (by == 0) return; const float cb = std::cos(by), sb = std::sin(by), rx = px - g.x, ry = py - g.y; px = g.x + rx * cb - ry * sb; py = g.y + rx * sb + ry * cb; turn += by; };
                along(f.x, f.y, f.turn); if (f.t < 1) along(f.from_x, f.from_y, f.from_turn);
                float ix, iy; ground(ease[i].x, ease[i].y, ix, iy); far[i] = std::hypot(ix - f.x, iy - f.y) / g.scale; round[i] = wrap(g.turn - f.turn);
                if (far[i] > 90) { f.x = ix; f.y = iy; f.turn = g.turn; f.t = 1; far[i] = round[i] = 0; }
            }
            if (g.foot[0].t >= 1 && g.foot[1].t >= 1 && g.go <= 0.2f)
            {
                float want[2]; for (int i = 0; i < 2; ++i) want[i] = far[i] / 9 + std::fabs(round[i]) / 0.36f;
                want[round[0] > 0 ? 0 : 1] *= 1.15f;                             // the foot on the side it turns to goes first (0 = right)
                if (int i = want[0] >= want[1] ? 0 : 1; want[i] > 1 || g.tight) { auto& f = g.foot[i]; f.from_x = f.x; f.from_y = f.y; f.from_turn = f.turn; f.t = 0; f.time = std::clamp(0.38f - 0.04f * want[i], 0.24f, 0.34f) * (1 - std::clamp(std::fabs(wrap(g.turn - g.faced)) / std::max(dt, 1e-3f) / 12 - 0.2f, 0.f, 0.4f)); f.high = std::clamp(2 + (far[i] + std::fabs(round[i]) * 20) * 0.25f, 3.f, 6.f); }
            }
            for (int i = 0; i < 2; ++i)
            {
                auto& f = g.foot[i];
                if (f.t < 1)
                {
                    f.t = std::min(1.f, f.t + dt / f.time); const float e = smooth(f.t); float ix, iy; ground(ease[i].x, ease[i].y, ix, iy);
                    f.x = f.from_x + (ix - f.from_x) * e; f.y = f.from_y + (iy - f.from_y) * e; f.turn = f.from_turn + wrap(g.turn - f.from_turn) * e;
                    const float arc = std::sin(f.t * HALF); ups[i] = arc * f.high; g.sway = (i ? -1.f : 1.f) * 1.4f * arc; g.dip = 0.7f * arc;      // onto the other leg: right = -x
                    // it stands where it is seen to come down, also when it had to give way to the other leg
                    if (f.t >= 1) { ++g.landings; g.side = i; g.weight = 0.45f; if (!anew) { ground(f.seen[0], f.seen[1], f.x, f.y); f.late[0] = f.late[1] = 0; } }
                }
                own(f.x, f.y, at[i][0], at[i][1]);
            }
            // Legs are thick. From hip to foot, each point of one is a certain way off the same point of the other; that way must not come
            // near nothing. The foot that is in the air gives way, round the front or round the back, wherever it is already.
            const bool free[2] = {g.foot[0].t < 1, g.foot[1].t < 1}; g.tight = false;
            for (int n = 0; n < 6; ++n)
            {
                const float hx = -g.hips, fx = at[0][0] - at[1][0], fy = at[0][1] - at[1][1], dx = fx - hx, dy = fy;
                const float l = std::clamp(-(hx * dx) / std::max(dx * dx + dy * dy, 1e-3f), 0.45f, 1.f), thin = 1 - std::max(0.f, l - 0.55f) * 0.9f;      // ankles are thinner than knees, but feet are long
                float px = hx + dx * l, py = dy * l * thin, d = std::hypot(px, py); const float need = g.leg * thin;
                if (d >= need - 0.05f) break;
                if (d < 0.5f) { px = 0; py = 1; d = 1; }
                if (!free[0] && !free[1]) { g.tight = true; break; }
                py /= thin * thin; const float by = (need - d) / l / d, r = free[0] ? 1.f : 0.f;
                at[0][0] += px * by * r; at[0][1] += py * by * r; at[1][0] -= px * by * (1 - r); at[1][1] -= py * by * (1 - r);
            }
        }
        for (int i = 0; i < 2; ++i)
        {
            auto& f = g.foot[i]; const float here = walking ? 1 : share;
            const float stands = std::min(feet[i].z, home[i].z) + ups[i];
            feet[i].x = at[i][0] + (steps[i].x - at[i][0]) * here; feet[i].y = at[i][1] + (steps[i].y - at[i][1]) * here; feet[i].z = stands + (steps[i].z - stands) * here;
            g.turned[i] = walking ? g.way * 0.6f * share : wrap(f.turn - g.turn) * (1 - here) + g.way * 0.6f * here;      // toes go a good part of the way round
            f.was = sole[i];
            // From where it was seen to where it should be: at once when that is near, else in about a tenth of a second.
            float to[4] = {feet[i].x, feet[i].y, feet[i].z, g.turned[i]}; const float fade = std::exp(-dt / 0.07f);
            if (anew) for (float& l : f.late) l = 0;
            else
            {
                const bool other = walking != g.walked; for (int k = 0; k < 4; ++k) f.late[k] = other ? f.seen[k] - to[k] : f.late[k] * fade;
                const float dx = to[0] + f.late[0] - f.seen[0], dy = to[1] + f.late[1] - f.seen[1], d = std::hypot(dx, dy), most = (300 + 1.5f * v / g.scale + 45 * std::fabs(wrap(g.turn - g.faced)) / std::max(dt, 1e-3f)) * dt;
                if (d > 120) f.late[0] = f.late[1] = 0;                              // somewhere else altogether
                else if (d > most) { f.late[0] -= dx * (1 - most / d); f.late[1] -= dy * (1 - most / d); }
            }
            for (int k = 0; k < 4; ++k) f.seen[k] = to[k] + f.late[k];
        }
        // On that way legs go round each other as well, not through.
        if (const float rush = walking ? std::clamp(std::max(std::hypot(g.foot[0].late[0], g.foot[0].late[1]), std::hypot(g.foot[1].late[0], g.foot[1].late[1])) / 5, 0.f, 1.f) : 0; rush > 0)
            for (int n = 0; n < 4; ++n)
            {
                float *a = g.foot[0].seen, *b = g.foot[1].seen; const float hx = -g.hips, dx = a[0] - b[0] - hx, dy = a[1] - b[1], l = std::clamp(-(hx * dx) / std::max(dx * dx + dy * dy, 1e-3f), 0.45f, 1.f);
                float px = hx + dx * l, py = dy * l; const float d = std::hypot(px, py), miss = (g.leg - d) * rush; if (miss < 0.05f) break;
                px -= g.leg * 0.6f; const float q = std::max(std::hypot(px, py), 0.5f), by = std::min(miss / l / 2, 6.f); a[0] += px / q * by; a[1] += py / q * by; b[0] -= px / q * by; b[1] -= py / q * by;      // the right one to the right
            }
        for (int i = 0; i < 2; ++i)
        {
            auto& f = g.foot[i]; feet[i].x = f.seen[0]; feet[i].y = f.seen[1]; feet[i].z = f.seen[2]; g.turned[i] = f.seen[3];
            if (walking) { ground(f.seen[0], f.seen[1], f.x, f.y); f.turn = g.turn; }      // from here on it stands, should it stop now
        }
        g.walked = walking; g.faced = g.turn;
    }
}
