// Voices without the game: made-up buildings for the rays, made-up speech for the ears, a bad connection for the packets.
#include "../../src/native/votvmp/voice_dsp.hpp"
#include <chrono>
#include <cstdio>
#include <deque>
#include <random>
using namespace votvmp::voice;

static int bad = 0, checks = 0;
static bool chatty = false;
#define CHECK(what, cond, ...) do { ++checks; bool ok_ = (cond); if (!ok_) ++bad; if (!ok_ || chatty) { printf("%s %s: ", ok_ ? "ok    " : "FAILED", what); printf(__VA_ARGS__); printf("\n"); } } while (0)

// ---- a world of blocks ---------------------------------------------------------------------------------------
struct Block { V3 lo, hi; V3 through{}; Made made{Made::Unknown}; };     // through: rays going this way do not see it
struct World
{
    std::vector<Block> blocks;
    bool hit(V3 a, V3 b, V3& at, V3& n, uint8_t& made) const
    {
        float best = 2; V3 d = b - a;
        for (auto& k : blocks)
        {
            if (d.dot(k.through) > 0) continue;
            float t0 = 0, t1 = 1; V3 m{}; bool miss = false;
            const float* o = &a.x; const float* v = &d.x; const float* lo = &k.lo.x; const float* hi = &k.hi.x;
            for (int i = 0; i < 3; ++i)
            {
                if (std::fabs(v[i]) < 1e-9f) { if (o[i] < lo[i] || o[i] > hi[i]) { miss = true; break; } continue; }
                float x = (lo[i] - o[i]) / v[i], y = (hi[i] - o[i]) / v[i]; float s = -1; if (x > y) { std::swap(x, y); s = 1; }
                if (x > t0) { t0 = x; m = {}; (&m.x)[i] = s; }
                t1 = std::min(t1, y); if (t0 > t1) { miss = true; break; }
            }
            if (!miss && t0 < best) { best = t0; at = a + d * t0; n = m; made = static_cast<uint8_t>(k.made); }
        }
        return best <= 1;
    }
    Trace trace() const { return [this](V3 a, V3 b, V3& at, V3& n, uint8_t& made) { return hit(a, b, at, n, made); }; }
};
// walls 0.2 m thick round a space; the wall towards +x can have a doorway (1 m wide, 2.1 m high, in the middle)
static void room(World& w, V3 lo, V3 hi, bool door, bool shut = false)
{   // floor, ceiling, walls: their materials can be changed afterwards
    float t = 0.2f;
    w.blocks.push_back({{lo.x - t, lo.y - t, lo.z - t}, {hi.x + t, hi.y + t, lo.z}});
    w.blocks.push_back({{lo.x - t, lo.y - t, hi.z}, {hi.x + t, hi.y + t, hi.z + t}});
    w.blocks.push_back({{lo.x - t, lo.y - t, lo.z}, {lo.x, hi.y + t, hi.z}});
    w.blocks.push_back({{lo.x, lo.y - t, lo.z}, {hi.x, lo.y, hi.z}});
    w.blocks.push_back({{lo.x, hi.y, lo.z}, {hi.x, hi.y + t, hi.z}});
    float m = (lo.y + hi.y) / 2;
    if (!door || shut) { w.blocks.push_back({{hi.x, lo.y - t, lo.z}, {hi.x + t, hi.y + t, hi.z}}); return; }
    w.blocks.push_back({{hi.x, lo.y - t, lo.z}, {hi.x + t, m - 0.5f, hi.z}});
    w.blocks.push_back({{hi.x, m + 0.5f, lo.z}, {hi.x + t, hi.y + t, hi.z}});
    w.blocks.push_back({{hi.x, m - 0.5f, lo.z + 2.1f}, {hi.x + t, m + 0.5f, hi.z}});
}
static Hearing listen(const World& w, V3 me, V3 other, float seconds, uint32_t seed = 1, Acoustics* keep = nullptr)
{
    Acoustics mine(seed); Acoustics& a = keep ? *keep : mine; Trace t = w.trace();
    for (int f = 0; f < seconds * 60; ++f) { a.talker(1, other); a.step(me, t); }
    return a.hear(1);
}
static float all(const Hearing& h) { return std::sqrt(h.straight.gain * h.straight.gain + h.around.gain * h.around.gain); }

static void acoustics()
{
    World field; field.blocks.push_back({{-500, -500, -1}, {500, 500, 0}});
    Hearing at2 = listen(field, {0, 0, 1.6f}, {2, 0, 1.6f}, 1), at20 = listen(field, {0, 0, 1.6f}, {20, 0, 1.6f}, 1), at140 = listen(field, {0, 0, 1.6f}, {149, 0, 1.6f}, 1);
    CHECK("open field, twice as far is half as loud", std::fabs(db(at2.straight.gain) - db(at20.straight.gain) - 20) < 1, "%.1f dB from 2 to 20 m", db(at2.straight.gain) - db(at20.straight.gain));
    CHECK("open field, gone at the end", at140.straight.gain < 1e-4f, "%g", at140.straight.gain);
    CHECK("open field, hardly any echo", at2.room_gain < 0.04f, "%.3f", at2.room_gain);
    CHECK("far voices are duller", at20.straight.cutoff < at2.straight.cutoff, "%.0f %.0f", at2.straight.cutoff, at20.straight.cutoff);

    World closed; room(closed, {-4, -3, 0}, {0, 3, 2.7f}, false);
    Hearing through = listen(closed, {-2, 0, 1.6f}, {2, 0, 1.6f}, 2);
    World thick; thick.blocks.push_back({{-1, -300, -10}, {1, 300, 60}});
    Hearing earth = listen(thick, {-2, 0, 1.6f}, {2, 0, 1.6f}, 2);
    float free4 = distance_gain(4, 150);
    CHECK("through a wall: quieter", db(all(through)) < db(free4) - 14 && db(all(through)) > db(free4) - 38, "%.1f dB below", db(free4) - db(all(through)));
    CHECK("through a wall: dull", through.straight.cutoff < 1200, "%.0f Hz", through.straight.cutoff);
    CHECK("two metres of ground: hardly anything", db(all(earth)) < db(all(through)) - 12, "%.1f against %.1f", db(all(earth)), db(all(through)));

    // through a door, for different places and seeds: found, from the right side, and shut again when the door is
    int found = 0, right = 0, tries = 0, louder = 0, gone = 0; float slowest = 0, sum = 0;
    for (uint32_t seed = 1; seed <= 20; ++seed) for (V3 other : {V3{3, 5, 1.6f}, V3{6, -4, 1.6f}, V3{1.2f, 3, 1.6f}})
    {
        ++tries;
        World w; room(w, {-6, -3, 0}, {0, 3, 2.7f}, true); w.blocks.push_back({{-500, -500, -1}, {500, 500, 0}});
        World s; room(s, {-6, -3, 0}, {0, 3, 2.7f}, true, true); s.blocks.push_back(w.blocks.back());
        V3 me{-4, 2, 1.6f};
        Acoustics a(seed); Trace t = w.trace(); Hearing h; float took = 99;
        for (int f = 0; f < 240; ++f) { a.talker(1, other); a.step(me, t); h = a.hear(1); if (took == 99 && h.around.gain > 0.02f) took = f / 60.0f; }
        found += took < 99; slowest = std::max(slowest, took); sum += took;
        V3 door = (V3{0.1f, 0, 1.6f} - me).unit();
        if (h.around.dir.dot(door) > 0.93f) ++right;
        if (h.around.gain > 2 * h.straight.gain) ++louder;
        Trace t2 = s.trace(); for (int f = 0; f < 60; ++f) { a.talker(1, other); a.step(me, t2); }
        if (a.hear(1).around.gain < 1e-4f) ++gone;
    }
    CHECK("an open door is found", found == tries && slowest < 5 && sum / tries < 1, "%d of %d, after %.2f s on average, slowest %.2f s", found, tries, sum / tries, slowest);
    CHECK("the voice comes from the door", right >= tries * 9 / 10, "%d of %d", right, tries);
    CHECK("round is louder than through", louder >= tries * 9 / 10, "%d of %d", louder, tries);
    CHECK("a shut door shuts it out", gone == tries, "%d of %d", gone, tries);

    // two corners: from one room through the corridor into another
    int two = 0;
    for (uint32_t seed = 1; seed <= 10; ++seed)
    {
        World w; room(w, {-6, -3, 0}, {0, 3, 2.7f}, true);
        World m; room(m, {-6, 7, 0}, {0, 13, 2.7f}, true); for (auto& b : m.blocks) w.blocks.push_back(b);
        w.blocks.push_back({{2, -20, 0}, {2.2f, 30, 2.7f}}); w.blocks.push_back({{-500, -500, -1}, {500, 500, 0}});
        Hearing h = listen(w, {-4, 0, 1.6f}, {-4, 10, 1.6f}, 6, seed);
        if (h.around.gain > 1.5f * h.straight.gain && h.around.dir.x > 0.7f) ++two;
    }
    CHECK("round two corners", two >= 8, "%d of 10", two);

    World small, hall; room(small, {-1.5f, -1.5f, 0}, {1.5f, 1.5f, 2.4f}, false); room(hall, {-20, -15, 0}, {20, 15, 12}, false);
    Hearing s = listen(small, {-1, 0, 1.6f}, {1, 0, 1.6f}, 2), h = listen(hall, {-1, 0, 1.6f}, {1, 0, 1.6f}, 2);
    CHECK("a hall rings longer than a closet", h.here.middle() > 1.2f && s.here.middle() < 0.8f, "%.2f s and %.2f s", h.here.middle(), s.here.middle());
    CHECK("rooms are heard", h.room_gain > 0.03f && s.room_gain > 0.05f, "%.3f %.3f", h.room_gain, s.room_gain);

    // a cliff 60 m away answers a third of a second later
    World cliff = field; cliff.blocks.push_back({{60, -300, 0}, {80, 300, 80}});
    int answered = 0; float when = 0;
    for (uint32_t seed = 1; seed <= 10; ++seed) { Hearing c = listen(cliff, {0, 0, 1.6f}, {0, 3, 1.6f}, 6, seed); for (auto& e : c.echoes) if (std::fabs(e.delay - (120.04f - 3) / 343) < 0.01f) { ++answered; when = e.delay; break; } }
    CHECK("a cliff answers", answered >= 8, "%d of 10, after %.3f s", answered, when);

    // echoes stay behind in the room where they were (heard in the real world: walked out, and they came along through the wall)
    Acoustics leaving; World big; room(big, {-20, -15, 0}, {20, 15, 6}, false); big.blocks.push_back({{-500, -500, -1}, {500, 500, 0}});
    size_t had = listen(big, {-1, 0, 1.6f}, {-1, 6, 1.6f}, 6, 1, &leaving).echoes.size(); float still = 0;
    for (auto& e : listen(big, {25, 0, 1.6f}, {-1, 6, 1.6f}, 1.5f, 1, &leaving).echoes) still = std::max(still, e.gain);
    CHECK("echoes do not go through walls", had > 0 && still < 0.001f, "%zu echoes inside, loudest outside %.4f", had, still);

    // one's own voice: the hall answers, the open field does not, the cliff does after its time
    auto alone = [](const World& w, V3 me, float late) { Acoustics a(3); Trace t = w.trace(); a.myself(true); for (int f = 0; f < 240; ++f) a.step(me, t); return a.hear_myself(late); };
    Hearing in_hall = alone(hall, {-1, 0, 1.6f}, 0.08f), in_field = alone(field, {0, 0, 1.6f}, 0.08f), at_cliff = alone(cliff, {0, 0, 1.6f}, 0.08f);
    CHECK("own voice in a hall", in_hall.room_gain > 0.04f && in_hall.here.middle() > 1.2f && in_hall.straight.gain == 0 && in_hall.around.gain == 0, "gain %.3f, %.2f s", in_hall.room_gain, in_hall.here.middle());
    CHECK("own voice in a field", in_field.room_gain < 0.005f && in_field.echoes.empty(), "gain %.3f, %zu echoes", in_field.room_gain, in_field.echoes.size());
    CHECK("own voice before a cliff", at_cliff.echoes.size() == 1 && std::fabs(at_cliff.echoes[0].delay - (120 / 343.0f - 0.08f)) < 0.01f, "%zu echoes, after %.3f s", at_cliff.echoes.size(), at_cliff.echoes.empty() ? 0 : at_cliff.echoes[0].delay);
    for (auto& e : in_hall.echoes) CHECK("no slap from walls near by", e.delay >= 0.004f && e.gain < 0.2f, "%.3f s, %.3f", e.delay, e.gain);

    // Underground, below a floor that can be seen through from one side, as some of the game's can: shut off for both, no way round
    for (V3 side : {V3{0, 0, 1}, V3{0, 0, -1}, V3{}})
    {
        World w; w.blocks.push_back({{-500, -500, -1}, {500, 500, 0}, side}); w.blocks.push_back({{-5, -5, -9}, {5, 5, -8}}); for (float x : {-5.0f, 4.0f}) { w.blocks.push_back({{x, -5, -8}, {x + 1, 5, -1}}); w.blocks.push_back({{-5, x, -8}, {5, x + 1, -1}}); }
        for (uint32_t seed = 1; seed <= 5; ++seed) { Hearing up = listen(w, {0, 0, -6.4f}, {3, 2, 1.6f}, 4, seed), down = listen(w, {3, 2, 1.6f}, {0, 0, -6.4f}, 4, seed); CHECK("nothing goes through the ground", all(up) < 0.008f && all(down) < 0.008f, "%.1f dB from above, %.1f dB from below", db(all(up)), db(all(down))); }
    }

    // Deep below a thin ground, under a ceiling that rays leave upwards, as in the game's cellars: from below only the ground itself is seen
    {
        World w; w.blocks.push_back({{-500, -500, -0.2f}, {500, 500, 0}}); w.blocks.push_back({{-500, -500, -8.2f}, {500, 500, -8}, {0, 0, 1}});
        for (uint32_t seed = 1; seed <= 5; ++seed) { Hearing up = listen(w, {0, 0, -9.4f}, {9, 2, 1.6f}, 4, seed), down = listen(w, {9, 2, 1.6f}, {0, 0, -9.4f}, 4, seed); CHECK("nothing goes down into a cellar", all(up) < 0.001f && all(down) < 0.001f, "%.1f dB from above, %.1f dB from below", db(all(up)), db(all(down))); }
    }

    // eight talk at once: never more rays than allowed
    Acoustics many; Trace t = field.trace(); long before = 0, most = 0;
    auto start = std::chrono::steady_clock::now();
    for (int f = 0; f < 600; ++f) { for (int i = 0; i < 8; ++i) many.talker(i, {5.0f + i * 10, float(i), 1.6f}); many.step({0, 0, 1.6f}, t); most = std::max(most, many.traced() - before); before = many.traced(); }
    double us = std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now() - start).count() / 600;
    CHECK("rays per frame", most <= many.set.rays_per_frame + 3, "%ld at most, %.1f us per frame without the engine's own time", most, us);
    long n = many.traced(); many.clear(); for (int f = 0; f < 100; ++f) many.step({0, 0, 0}, t);
    CHECK("no rays while nobody talks", many.traced() == n, "%ld", many.traced() - n);
    Acoustics odd; odd.talker(1, {0, 0, 0}); for (int f = 0; f < 200; ++f) odd.step({0, 0, 0}, t); Hearing o = odd.hear(1);
    CHECK("in the same spot", std::isfinite(o.straight.gain) && std::isfinite(o.straight.dir.x) && std::isfinite(o.room_gain), "%f", o.straight.gain);
}

// ---- speech -----------------------------------------------------------------------------------------------------
struct Speech                                                        // pulses through three formants, in syllables
{
    std::mt19937 rng{7}; Biquad f[3]; double phase = 0; float t = 0, pitch = 120; float vowel[3] = {600, 1200, 2500};
    float peak(Biquad& b, float hz, float x) { b.low(hz, 6); return b.run(x); }
    void make(float* out, int n, float loud)
    {
        for (int i = 0; i < n; ++i)
        {
            t += 1.0f / RATE; float syl = std::fmod(t, 0.22f) / 0.22f;
            if (syl < 1.0f / RATE / 0.22f) { std::uniform_real_distribution<float> u(0, 1); vowel[0] = 300 + 500 * u(rng); vowel[1] = 900 + 1300 * u(rng); vowel[2] = 2300 + 700 * u(rng); pitch = 100 + 40 * u(rng); }
            float env = syl < 0.8f ? std::sin(PI * syl / 0.8f) : 0;
            phase += pitch / RATE; float x = 0; if (phase >= 1) { phase -= 1; x = 12; }
            x += (float(rng() % 2001) / 1000 - 1) * 0.05f;
            float y = 0; for (int k = 0; k < 3; ++k) { if (i % 64 == 0) f[k].low(vowel[k], 6); y += f[k].run(x) * (k == 0 ? 1 : 0.5f); }
            out[i] = y * env * loud;
        }
    }
};
static float strength(const std::vector<float>& s) { return rms(s.data(), int(s.size())); }

// The answer of a room to one click, both ears
static std::vector<float> answer(Hall& hall, const Ring& ring, float begin, std::vector<float>& right, float seconds = 2.4f)
{
    std::vector<float> l; right.clear();
    for (int f = 0; f * 0.02f < seconds; ++f) { float in[FRAME]{}, a[FRAME]{}, b[FRAME]{}; if (!f) in[0] = 1; hall.run(in, ring, begin, a, b); l.insert(l.end(), a, a + FRAME); right.insert(right.end(), b, b + FRAME); }
    return l;
}
static std::vector<float> octave(std::vector<float> v, float middle) { for (int i = 0; i < 2; ++i) { Biquad h, l; h.high(middle / 1.414f, 0.7071f); l.low(middle * 1.414f, 0.7071f); for (float& x : v) x = l.run(h.run(x)); } return v; }
static double energy(const std::vector<float>& v, double from, double to) { double s = 0; for (size_t i = size_t(from * RATE); i < std::min(v.size(), size_t(to * RATE)); ++i) s += double(v[i]) * v[i]; return s; }
static void halls()
{
    // each octave rings as long as asked for, measured as in real rooms: from 5 to 25 dB down, times three (Schroeder)
    Ring r; r.seconds = {1.6f, 1.4f, 1.2f, 1.0f, 0.8f, 0.6f, 0.4f}; r.across = 4;
    { Hall h; std::vector<float> right, l = answer(h, r, 0, right);
      for (int b = 0; b < BANDS - 1; ++b)
      {
          std::vector<float> v = octave(l, 125 * std::pow(2.0f, float(b))); double all = energy(v, 0, 9), left = all; double t5 = 0, t25 = 0;
          for (size_t i = 0; i < v.size(); ++i) { left -= double(v[i]) * v[i]; double d = 10 * std::log10(left / all + 1e-12); if (!t5 && d < -5) t5 = i / double(RATE); if (!t25 && d < -25) { t25 = i / double(RATE); break; } }
          CHECK("each octave rings as long as asked for", std::fabs((t25 - t5) * 3 / r.seconds[b] - 1) < 0.22, "%.0f Hz: asked for %.2f s, got %.2f s", 125 * std::pow(2.0, b), r.seconds[b], (t25 - t5) * 3);
      }
      // no tin: dense from the start, like noise. 1 = as dense as noise (Abel and Huang 2006). The old one had 0.10 after 20 ms, 0.29 after 40.
      for (int ms : {20, 40, 80, 160}) { double s = std::sqrt(energy(l, ms / 1000.0, ms / 1000.0 + 0.02) / FRAME); int over = 0; for (int i = 0; i < FRAME; ++i) over += std::fabs(l[ms * 48 + i]) > s; float dense = over / (FRAME * 0.3173f); CHECK("dense like a real room", dense > 0.85f && dense < 1.15f, "%.2f after %d ms", dense, ms); }
      double together = 0; for (size_t i = 0; i < l.size(); ++i) together += double(l[i]) * right[i]; together /= std::sqrt(energy(l, 0, 9) * energy(right, 0, 9)); CHECK("both ears hear different things", std::fabs(together) < 0.2, "alike %.2f", together); }
    // one's own voice: joined in the middle, that is the same sound with the start left out
    { Hall a, b; std::vector<float> ra, rb, x = answer(a, r, 0, ra), y = answer(b, r, 0.09f, rb); double whole = 10 * std::log10(energy(x, 0.09, 9)), cut = 10 * std::log10(energy(y, 0, 9)); CHECK("joined in the middle", std::fabs(whole - cut) < 1.5, "%.1f and %.1f dB", whole, cut); }
    // however long it rings, its loudness is the one asked for
    for (float t : {0.3f, 1.0f, 2.5f}) { Hall h; Ring q = Ring::even(t); q.across = 1; std::vector<float> right, l = answer(h, q, 0, right); std::vector<float> click(4800); click[2400] = 1; double db_ = 10 * std::log10(energy(octave(l, 707), 0, 9) / energy(octave(click, 707), 0, 9)); CHECK("loud as asked for", std::fabs(db_) < 2, "rings %.1f s: %.1f dB", t, db_); }
    // from a hall to a closet while somebody talks: it gets there, and without a leap
    { Hall h; Speech sp; float worst = 0, last = 0; Ring big = Ring::even(2.4f), small = Ring::even(0.3f); big.across = 12; small.across = 1.5f; int took = 0;
      for (int f = 0; f < 300; ++f) { float in[FRAME], a[FRAME]{}, b[FRAME]{}; for (int i = 0; i < FRAME; ++i) in[i] = 0.2f * std::sin(2 * PI * 150 * (f * FRAME + i) / float(RATE)); h.run(in, f < 150 ? big : small, 0, a, b); for (int i = 0; i < FRAME; ++i) { if (f > 5) worst = std::max(worst, std::fabs(a[i] - last)); last = a[i]; } if (f >= 150 && !took && std::fabs(h.ring().middle() - 0.3f) < 0.04f) took = f - 149; }
      CHECK("from a hall to a closet", took > 0 && took < 100, "after %.1f s", took * 0.02f); CHECK("no leap on the way", worst < 0.03f, "%.4f", worst); }
}

static void ears()
{
    auto play = [](const Hearing& h, int frames, std::vector<float>& l, std::vector<float>& r, bool noise = false) {
        Voice v; Speech sp; std::mt19937 g(3); l.clear(); r.clear();
        for (int f = 0; f < frames; ++f)
        {
            float in[FRAME], a[FRAME]{}, b[FRAME]{};
            if (noise) for (float& x : in) x = (float(g() % 2001) / 1000 - 1) * 0.3f; else sp.make(in, FRAME, 0.3f);
            float wet[FRAME]{}; v.run(in, h, Ears{}, 1, a, b, wet); l.insert(l.end(), a, a + FRAME); r.insert(r.end(), b, b + FRAME);
        }
    };
    auto from = [](V3 dir, float d) { Hearing h; h.straight = {dir.unit(), distance_gain(d, 150), 20000, d}; return h; };
    std::vector<float> l, r;
    play(from({0, -1, 0}, 2), 50, l, r, true); float side = db(strength(l)) - db(strength(r));
    int best = 0; double top = -1e9; for (int k = -60; k <= 60; ++k) { double c = 0; for (size_t i = 5000; i < 30000; ++i) c += l[i] * r[i + k]; if (c > top) { top = c; best = k; } }
    CHECK("from the left: louder left", side > 5, "%.1f dB", side);
    CHECK("from the left: earlier left", best > 20 && best < 45, "%d samples", best);
    play(from({0, 1, 0}, 2), 50, l, r, true); CHECK("from the right: louder right", db(strength(r)) - db(strength(l)) > 5, "%.1f dB", db(strength(r)) - db(strength(l)));
    play(from({1, 0, 0}, 2), 50, l, r, true); float ahead = strength(l); CHECK("from ahead: the same", std::fabs(db(strength(l)) - db(strength(r))) < 0.1f, "%.2f dB", db(strength(l)) - db(strength(r)));
    play(from({-1, 0, 0}, 2), 50, l, r, true); CHECK("from behind: duller", strength(l) < ahead * 0.9f, "%.1f dB", db(strength(l)) - db(ahead));

    halls();

    // walking and turning past somebody who hums: no click anywhere. A click is a jump of the curve's bend far beyond the tone's own.
    {
        Voice v; Hall hall; double ph = 0; float worst = 0, usual = 0, y1 = 0, y2 = 0, most = 0;
        for (int f = 0; f < 500; ++f)
        {
            float in[FRAME], a[FRAME]{}, b[FRAME]{}; for (float& x : in) { ph += 200.0 / RATE; x = 0.3f * std::sin(2 * PI * std::fmod(ph, 1.0)); }
            float t = f * 0.02f; V3 p{5 - 2 * t, 0.4f, 0}; Hearing h; h.straight = {p.unit(), distance_gain(p.len(), 150), 20000, p.len()};
            if (f % 100 > 50) { h.straight.gain *= 0.1f; h.straight.cutoff = 700; h.around = {V3{0, 1, 0}, 0.3f, 6000, p.len() + 3}; }   // behind a corner and out again
            if (f % 70 > 35) h.echoes.push_back({{0, 1, 0}, 0.1f, 0.1f});
            h.here = Ring::even(f % 200 > 100 ? 0.4f : 1.6f); h.here.across = f % 90 > 45 ? 3 : 9; h.room_gain = 0.1f; h.there = Ring::even(0.5f); h.there_gain = f % 120 > 60 ? 0.2f : 0;
            Ears e; float turn = t * 3; e.forward = {std::cos(turn), std::sin(turn), 0}; e.right = {-std::sin(turn), std::cos(turn), 0};
            float wet[FRAME]{}; v.run(in, h, e, 1, a, b, wet); hall.run(wet, h.here, 0, a, b);
            for (int i = 0; i < FRAME; ++i) { float bend = std::fabs(a[i] - 2 * y1 + y2); y2 = y1; y1 = a[i]; if (f > 3) { worst = std::max(worst, bend); usual += bend; most = std::max(most, std::fabs(a[i])); } }
        }
        usual /= 497 * FRAME;
        CHECK("no clicks while moving", worst < 0.0025f, "worst bend %.5f, usual %.6f, loudest %.2f", worst, usual, most);
    }
    // silence ends
    { Voice v; Hearing h = from({1, 0, 0}, 2); h.room_gain = 0.3f; h.here = Ring::even(5); float in[FRAME]{}, a[FRAME], b[FRAME]; for (float& x : in) x = 0.2f; float wet[FRAME]{}; Hall hall; v.run(in, h, Ears{}, 1, a, b, wet); hall.run(wet, h.here, 0, a, b); std::fill_n(in, FRAME, 0.f); int n = 0; while (!(v.done() && hall.silent()) && n < 2000) { std::fill_n(a, FRAME, 0.f); std::fill_n(b, FRAME, 0.f); std::fill_n(wet, FRAME, 0.f); v.run(in, h, Ears{}, 1, a, b, wet); hall.run(wet, h.here, 0, a, b); ++n; } CHECK("silence ends", n > 40 && n < 700, "after %.1f s", n * 0.02f); }
    // broken numbers do not reach the ears for ever
    { Mic m; float in[FRAME]; for (int i = 0; i < FRAME; ++i) in[i] = i % 7 ? 0.1f : NAN; m.run(in); std::fill_n(in, FRAME, 0.f); m.run(in); bool fine = true; for (float x : in) fine &= std::isfinite(x); CHECK("broken numbers from a microphone", fine, "still there"); }
    // cost of eight at once
    {
        std::vector<Voice> v(8); Hall hall; Hearing h = from({0.5f, 0.5f, 0}, 5); h.around = h.straight; h.room_gain = 0.1f; h.here = Ring::even(1); for (int i = 0; i < 4; ++i) h.echoes.push_back({{0, 1, 0}, 0.05f * (i + 1), 0.1f});
        float in[FRAME], a[FRAME]{}, b[FRAME]{}; Speech sp; sp.make(in, FRAME, 0.3f); auto s = std::chrono::steady_clock::now();
        for (int f = 0; f < 100; ++f) { float wet[FRAME]{}; for (auto& x : v) x.run(in, h, Ears{}, 1, a, b, wet); hall.run(wet, h.here, 0, a, b); }
        double us = std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now() - s).count() / 100;
        CHECK("eight at once", us < 4000, "%.0f us of 20000 for each 20 ms, on a thread of its own", us);
    }
}

static void microphone()
{
    std::mt19937 g(5); std::normal_distribution<float> gauss;
    for (float hiss : {0.0003f, 0.002f, 0.008f})                     // a quiet room, a fan, a bad microphone
    {
        Mic m; Speech sp; int opened = 0, closed_gaps = 0; float in[FRAME];
        for (int f = 0; f < 500; ++f) { for (float& x : in) x = gauss(g) * hiss; if (m.run(in) && f > 50) ++opened; }
        CHECK("noise does not open the microphone", opened == 0, "noise %.0f dB: open in %d of 450", db(hiss), opened);
        int first = -1; for (int f = 0; f < 150; ++f) { sp.make(in, FRAME, 0.12f); for (float& x : in) x += gauss(g) * hiss; bool on = m.run(in); if (on && first < 0) first = f; if (!on && first >= 0) ++closed_gaps; }
        CHECK("talking opens it at once", first >= 0 && first <= 8, "noise %.0f dB: after %d ms", db(hiss), first * 20);
        CHECK("it stays open between syllables", closed_gaps == 0, "noise %.0f dB: shut %d times", db(hiss), closed_gaps);
        int until = 0; for (int f = 0; f < 200; ++f) { for (float& x : in) x = gauss(g) * hiss; if (m.run(in)) until = f + 1; }
        CHECK("it shuts afterwards", until > 5 && until < 50, "noise %.0f dB: after %d ms", db(hiss), until * 20);
    }
    { Mic m; float in[FRAME]; int on = 0; for (int f = 0; f < 200; ++f) { for (float& x : in) x = gauss(g) * 0.001f; if (f % 20 == 0) in[100] = 0.8f, in[101] = -0.6f; if (m.run(in)) ++on; } CHECK("clicks of keys and mouse do not open it", on == 0, "open in %d of 200", on); }
    // PC fans: broad noise that falls with the pitch, the tone of the blades, mains hum, all breathing a little
    struct Fan { std::mt19937 g; std::normal_distribution<float> n; Biquad low, low2; double t = 0; float breath = 0, hz; Fan(int seed, float hz_) : g(seed), hz(hz_) { low.low(400, 0.6f); low2.low(3500, 0.6f); }
        void add(float* s, float loud) { breath += (n(g) * 1.5f - breath) * 0.05f; for (int i = 0; i < FRAME; ++i) { t += 1.0 / RATE; float w = n(g), v = low.run(w) * 4 + low2.run(w) * 0.8f; for (int k = 1; k < 5; ++k) v += 0.5f * std::sin(2 * PI * hz * k * float(t)) / k; s[i] += (v + 0.2f * std::sin(2 * PI * 50 * float(t))) * loud * from_db(breath * 2); } } };
    for (float loud : {-60.f, -45.f, -33.f}) for (float hz : {110.f, 220.f})
    {
        Mic m; Fan fan(int(hz), hz); Speech sp; float in[FRAME]; int opened = 0, talked = 0; double was = 0, left = 0;
        for (int f = 0; f < 800; ++f) { std::fill_n(in, FRAME, 0.f); fan.add(in, from_db(loud)); if (f > 50) was += std::pow(rms(in, FRAME), 2); opened += m.run(in); if (f > 50) left += std::pow(rms(in, FRAME), 2); }
        CHECK("a fan never opens the microphone", opened == 0, "%.0f dB, %.0f Hz: open in %d of 800", loud, hz, opened);
        CHECK("and is taken out", 10 * std::log10(left / was) < -9, "%.0f dB, %.0f Hz: %.1f dB with the gain of the microphone", loud, hz, 10 * std::log10(left / was));
        for (int f = 0; f < 200; ++f) { sp.make(in, FRAME, 0.15f); fan.add(in, from_db(loud)); talked += m.run(in); }
        CHECK("talking beside a fan still opens it", talked > 170, "%.0f dB, %.0f Hz: open in %d of 200", loud, hz, talked);
    }
    {   // a fan that starts up beside a running microphone, slowly or at once
        for (int ramp : {150, 1}) { Mic m; Fan fan(5, 150); std::normal_distribution<float> hiss; float in[FRAME]; int last = 0; for (int f = 0; f < 1000; ++f) { for (float& x : in) x = hiss(g) * 0.0003f; fan.add(in, f < 200 ? 0 : from_db(-36) * std::min(1.0f, float(f - 199) / ramp)); if (m.run(in)) last = f; } CHECK("a fan that starts up is soon known", last < 199 + ramp + 220, "within %d ms: heard until %d ms after", ramp * 20, std::max(0, last - 199) * 20); }
    }
    {   // a held vowel is no fan
        Mic m; float in[FRAME]; double t = 0; std::normal_distribution<float> n; float least = 0, begin = 0; bool shut = false;
        for (int f = 0; f < 100; ++f) { for (float& x : in) x = n(g) * 0.001f; m.run(in); }
        for (int f = 0; f < 150; ++f) { float pitch = 140 * (1 + 0.02f * std::sin(f * 0.6f)) + 6 * n(g) * 0.1f; for (float& x : in) { t += pitch / RATE; x = n(g) * 0.001f; for (int k = 1; k < 25; ++k) x += 0.1f * std::sin(2 * PI * k * float(t - std::floor(t))) / k; } bool o = m.run(in); if (f == 20) begin = m.level(); if (f > 20) { least = std::min(least, m.level() - begin); shut |= !o; } }
        CHECK("a vowel held for three seconds stays", !shut && least > -8, "%.1f dB quieter at most", least);
    }
    // a quiet and a loud microphone end up alike; within one person whispering and shouting stay apart
    float usual[2], whisper = 0, shout = 0; int k = 0;
    for (float loud : {0.03f, 0.3f})
    {
        Mic m; Speech sp; float in[FRAME]; std::vector<float> s;
        for (int f = 0; f < 1500; ++f) { sp.make(in, FRAME, loud); for (float& x : in) x += gauss(g) * 0.0003f; m.run(in); if (f > 1200) s.insert(s.end(), in, in + FRAME); }
        usual[k] = db(strength(s));
        if (k == 1) { s.clear(); for (int f = 0; f < 50; ++f) { sp.make(in, FRAME, loud * 0.2f); m.run(in); s.insert(s.end(), in, in + FRAME); } whisper = db(strength(s)); s.clear(); for (int f = 0; f < 50; ++f) { sp.make(in, FRAME, loud * 2.2f); m.run(in); s.insert(s.end(), in, in + FRAME); } shout = db(strength(s)); }
        ++k;
    }
    CHECK("everybody is about as loud", std::fabs(usual[0] - usual[1]) < 4, "%.1f and %.1f dB from microphones 20 dB apart", usual[0], usual[1]);
    CHECK("a whisper stays quiet, a shout is loud", usual[1] - whisper > 10 && shout - usual[1] > 4, "%.1f, %.1f, %.1f dB", whisper, usual[1], shout);
}

// ---- packets ----------------------------------------------------------------------------------------------------
static void packets()
{
    struct Line { const char* name; double jitter, loss, spike; bool wrap; };
    for (Line line : {Line{"good", 5, 0, 0, false}, {"uneven", 60, 0, 0, true}, {"very uneven", 150, 0.02, 0, false}, {"lossy", 20, 0.1, 0, true}, {"stutters", 15, 0.01, 300, false}})
        for (int seed = 1; seed <= 10; ++seed)
        {
            std::mt19937 g(seed); std::uniform_real_distribution<double> u(0, 1);
            Jitter j; struct P { double at; uint16_t seq; bool first, last; int n; }; std::vector<P> sent; uint16_t seq = line.wrap ? 65400 : 5; int n = 0; double t = 0, last_at = 0;
            for (int spurt = 0; spurt < 12; ++spurt)
            {
                int len = 20 + int(u(g) * 150);
                for (int i = 0; i < len; ++i, ++seq, ++n, t += 20)
                {
                    if (u(g) < line.loss) continue;
                    double at = t + 40 + u(g) * line.jitter + (line.spike > 0 && u(g) < 0.004 ? line.spike : 0);
                    if (line.spike > 0) { at = std::max(at, last_at); last_at = at; }
                    sent.push_back({at, seq, i == 0, i == len - 1, n});
                }
                t += 300 + u(g) * 2000;
            }
            std::vector<double> made(n + 1); { double q = 0; (void)q; }
            std::sort(sent.begin(), sent.end(), [](auto& a, auto& b) { return a.at < b.at; });
            int got = 0, last = -1, back = 0, holes = 0; size_t next = 0; double wait = 0; int waits = 0;
            for (double now = 0; now < t + 1000; now += 20)
            {
                while (next < sent.size() && sent[next].at <= now) { auto& p = sent[next++]; j.push(p.seq, p.first, p.last, std::to_string(p.n) + " " + std::to_string(p.at), p.at); }
                auto piece = j.pop(now);
                if (piece.kind == Jitter::Kind::Two) { ++got; last = std::max(last, atoi(piece.data.c_str())); piece.data = piece.after; }
                if (piece.kind == Jitter::Kind::Packet || piece.kind == Jitter::Kind::Two) { int k; double at; sscanf(piece.data.c_str(), "%d %lf", &k, &at); if (k <= last) ++back; last = k; ++got; wait += now - at; ++waits; }
                if (piece.kind == Jitter::Kind::Lost) ++holes;
            }
            double part = got / double(sent.size());
            CHECK("packets in order", back == 0, "%s seed %d: %d went back", line.name, seed, back);
            CHECK("packets heard", part > (line.jitter > 100 ? 0.93 : line.spike > 0 ? 0.95 : 0.97), "%s seed %d: %.1f %% of what arrived (late %d, squeezed %d)", line.name, seed, part * 100, j.late, j.squeezed);
            CHECK("wait", wait / waits < 45 + line.jitter * 1.2 + line.spike * 0.6, "%s seed %d: held back %.0f ms on average, %d holes", line.name, seed, wait / waits, holes);
        }
    // hostile: any numbers, any flags, endlessly
    std::mt19937 g(9); Jitter j; for (int i = 0; i < 300000; ++i) { j.push(uint16_t(g()), g() % 5 == 0, g() % 5 == 0, std::string(g() % 50, 'x'), i * 3.0); if (i % 3 == 0) j.pop(i * 3.0); }
    CHECK("any packets at all", j.count() <= Jitter::SLOTS, "%d held", j.count());
    double now = 1e6; for (int i = 0; i < 100; ++i) j.pop(now += 20); j.push(100, true, false, "a", now); int heard = 0; for (int i = 0; i < 20; ++i) { j.push(uint16_t(101 + i), false, i == 19, "b", now); if (j.pop(now += 20).kind == Jitter::Kind::Packet) ++heard; }
    CHECK("and afterwards it still works", heard > 10, "%d", heard);
}

int main(int n, char**)
{
    chatty = n > 1;
    acoustics(); ears(); microphone(); packets();
    printf("%d checks, %d failed\n", checks, bad);
    return bad ? 1 : 0;
}
