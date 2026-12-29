// Feet: walking they do what the game's movement does, only turned to the way; each landing is told once, when it happens; standing they
// stay where they are put: turning on the spot, stopping, being moved elsewhere. Run by tests/native/run.sh.
#include "../../src/native/votvmp/gait.hpp"
#include <cstdio>
using namespace fit;
struct V { float x, y, z; };
static int bad = 0;
#define CHECK(ok, ...) do { if (!(ok)) { printf("   FAIL " __VA_ARGS__); printf("\n"); ++bad; } } while (0)
static const V REST[2] = {{-9, 0, 7}, {9, 0, 7}};
// the game's walk: each foot down for 60 % of its cycle, sliding back at `speed` seen from the body
static void clip(float t, float speed, V (&f)[2]) { const float cycle = 0.9f; for (int i = 0; i < 2; ++i) { float p = std::fmod(t / cycle + (i ? 0.5f : 0), 1.f), l = speed * cycle * 0.6f / 0.9f; f[i] = REST[i];
    if (p < 0.6f) f[i].y = l * (0.5f - p / 0.6f); else { float q = (p - 0.6f) / 0.4f; f[i].y = l * (q - 0.5f); f[i].z += 14 * std::sin(q * 3.14159f); } } }
static void on_ground(const Gait& g, const V& o, float& x, float& y) { float c = std::cos(g.turn), s = std::sin(g.turn); x = g.x + (o.x * c - o.y * s) * g.scale; y = g.y + (o.x * s + o.y * c) * g.scale; }
static const float (&soles(const V (&f)[2]))[2] { static float z[2]; z[0] = f[0].z - 7; z[1] = f[1].z - 7; return z; }
int main()
{
    // walking eight ways: one landing for each time a foot of the clip comes down, at that moment; and a foot that is down goes back against
    // the way (as far round as legs can), no further than the clip's own times what is allowed
    for (int way = 0; way < 8; ++way) for (float v : {150.f, 400.f, 800.f}) for (float dt : {1 / 60.f, 1 / 25.f})
    {
        Gait g; g.on = true; g.turn = 0.7f; const float to = wrap(way * 0.7854f), a = g.turn + 1.5708f + to; g.vx = std::cos(a) * v; g.vy = std::sin(a) * v;
        int real = 0, told = 0, before = 0; bool up[2] = {}, down[2] = {}; float when[2] = {-9, -9}, off = 0, wide = 0, own = 0, bx = 0, by = 0, lx[2] = {}, ly[2] = {};
        for (float t = 0; t < 12; t += dt)
        {
            g.x += g.vx * dt; g.y += g.vy * dt; V f[2]; clip(t, 200, f); const float sole[2] = {f[0].z - 7, f[1].z - 7}; V c[2] = {f[0], f[1]}; walk(g, dt, REST, f, sole, 0); if (t < 3) before = g.landings;
            for (int i = 0; i < 2; ++i)
            {
                if (sole[i] > 3.5f) up[i] = true; else if (up[i] && sole[i] < 0.1f) { up[i] = false; when[i] = t; if (t >= 3) ++real; }
                const bool low = sole[i] < 0.1f; if (t > 3) { if (low && down[i]) { bx += f[i].x - lx[i]; by += f[i].y - ly[i]; } wide = std::max(wide, std::hypot(f[i].x - c[i].x * std::cos(g.way), f[i].y)); own = std::max(own, std::fabs(c[i].y)); } down[i] = low; lx[i] = f[i].x; ly[i] = f[i].y;
            }
            if (g.landings - before != told) { told = g.landings - before; if (t > 3.5f) { const float d = (f[g.side].z - 7) ; off = std::max(off, d); } }
        }
        CHECK(std::abs(real - told) <= 1, "way %d speed %.0f dt %.3f: %d landings told, %d happened", way, v, dt, told, real); CHECK(off < 8, "way %d speed %.0f dt %.3f: told with the foot still %.1f cm up", way, v, dt, off);
        const float back = wrap(std::atan2(by, bx) + 1.5708f), half = std::fabs(to) > 1.7f ? wrap(to - 3.14159f) : to, best = std::fabs(half) > 1.5f ? back : std::clamp(half, -0.75f, 0.75f) + (std::fabs(to) > 1.7f ? 3.14159f : 0);
        CHECK(std::fabs(wrap(back - best)) < 0.12f, "way %d speed %.0f: feet go %.0f degrees, the way is %.0f", way, v, back * 57.3f, best * 57.3f);
        CHECK(wide < own * (v < 300 ? 1.75f : 1.15f) + 5, "way %d speed %.0f: legs stretched out, %.1f instead of %.1f cm", way, v, wide, own);
    }
    // standing still for a long time: no step, no movement at all
    { Gait g; g.on = true; for (int k = 0; k < 6000; ++k) { V f[2] = {REST[0], REST[1]}; f[0].y += 0.5f * std::sin(k / 60.f); walk(g, 1 / 60.f, REST, f, soles(f), 0); } CHECK(g.landings == 0, "steps while standing: %d", g.landings); }
    // turning on the spot by a full circle and more, fast and slow: feet do not slide, never both in the air, end up under the body
    for (float rate : {0.8f, 2.5f, 3.9f})
    {
        Gait g; g.on = true; float lx[2], ly[2], worst = 0; bool still[2] = {}; for (float t = 0; t < 9.5f / rate + 2; t += 1 / 60.f)
        {
            if (t * rate < 9.5f) g.turn += rate / 60; V f[2] = {REST[0], REST[1]}; walk(g, 1 / 60.f, REST, f, soles(f), 0); CHECK(g.foot[0].t >= 1 || g.foot[1].t >= 1, "both feet in the air");
            for (int i = 0; i < 2; ++i) { float x, y; on_ground(g, f[i], x, y); if (still[i] && g.foot[i].t >= 1) worst = std::max(worst, std::hypot(x - lx[i], y - ly[i])); lx[i] = x; ly[i] = y; still[i] = g.foot[i].t >= 1; }
        }
        V f[2] = {REST[0], REST[1]}; walk(g, 1 / 60.f, REST, f, soles(f), 0); CHECK(worst < 0.05f, "a standing foot slid %.2f cm", worst); CHECK(g.landings >= 6, "only %d steps for a turn and a half", g.landings);
        for (int i = 0; i < 2; ++i) CHECK(std::hypot(f[i].x - REST[i].x, f[i].y - REST[i].y) < 9 && std::fabs(g.turned[i]) < 0.45f, "left standing twisted");
    }
    // stopping in the middle of a stride: nothing jumps, both feet come home. And being put elsewhere: at once there, without a sound
    for (float stop : {2.f, 2.2f, 2.4f, 2.6f})
    {
        Gait g; g.on = true; V last[2] = {REST[0], REST[1]}; float jump = 0; int n = 0; for (float t = 0; t < stop + 3; t += 1 / 60.f)
        { bool goes = t < stop; g.vx = goes ? 0 : 0; g.vy = goes ? 200 : 0; g.y += g.vy / 60; V f[2]; if (goes) clip(t, 200, f); else { float w = std::min(1.f, (t - stop) / 0.2f); V k[2]; clip(stop, 200, k); for (int i = 0; i < 2; ++i) f[i] = {REST[i].x, k[i].y * (1 - w), REST[i].z + (k[i].z - REST[i].z) * (1 - w)}; }
          walk(g, 1 / 60.f, REST, f, soles(f), 0); if (n++ > 5) for (int i = 0; i < 2; ++i) jump = std::max(jump, std::hypot(f[i].x - last[i].x, f[i].y - last[i].y, f[i].z - last[i].z)); last[0] = f[0]; last[1] = f[1]; }
        CHECK(jump < 14, "a foot jumped %.1f cm in one picture on stopping", jump); for (int i = 0; i < 2; ++i) CHECK(std::hypot(last[i].x - REST[i].x, last[i].y - REST[i].y) < 9 && last[i].z < 8, "foot left behind: %.1f %.1f %.1f", last[i].x, last[i].y, last[i].z);
        int was = g.landings; g.x += 5000; V f[2] = {REST[0], REST[1]}; walk(g, 1 / 60.f, REST, f, soles(f), 0); CHECK(std::hypot(f[0].x - REST[0].x, f[0].y - REST[0].y) < 1 && g.landings == was, "put elsewhere: feet stayed behind");
    }
    printf("   feet: %s\n", bad ? "FAILED" : "walk with the game, land when they land, stay where they are put"); return bad ? 1 : 0;
}
