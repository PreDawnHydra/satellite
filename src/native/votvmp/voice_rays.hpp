// How a voice gets from one player to another: through the air, through walls, or round through an open door, and what
// the rooms at both ends do to it. Feels its way with a few rays per frame. Knows nothing of the game: it is given a function
// that says what a ray hits (features and tests bring their own). Lengths in metres.
#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <functional>
#include <map>
#include <vector>

#include "voice_materials.hpp"

namespace votvmp::voice
{
    struct V3
    {
        float x{}, y{}, z{};
        V3 operator+(V3 o) const { return {x + o.x, y + o.y, z + o.z}; }
        V3 operator-(V3 o) const { return {x - o.x, y - o.y, z - o.z}; }
        V3 operator*(float k) const { return {x * k, y * k, z * k}; }
        float dot(V3 o) const { return x * o.x + y * o.y + z * o.z; }
        float len() const { return std::sqrt(dot(*this)); }
        V3 unit() const { float l = len(); return l > 1e-6f ? *this * (1 / l) : V3{1, 0, 0}; }
    };

    // Does the way from a to b hit something? Then where, which way the surface faces and what it is made of (Made).
    using Trace = std::function<bool(V3 a, V3 b, V3& at, V3& normal, uint8_t& made)>;

    // One way a voice arrives. dir: from the listener towards where it seems to come from (world axes).
    struct Arrival { V3 dir{1, 0, 0}; float gain{0}, cutoff{20000}, length{0}; };
    struct Echo { V3 dir{1, 0, 0}; float delay{0}, gain{0}, cutoff{9000}; };   // seconds after the direct sound
    struct Hearing
    {
        Arrival straight, around;
        std::vector<Echo> echoes;
        Ring here;                                                            // the room around the listener
        float room_gain{0};                                                   // and how much of this voice gets into it
        Ring there; float there_gain{0};                                      // the talker's own room, if it is another one: it comes the same way as the voice
        float range_gain{1};                                                  // 1 near, 0 where voices end
    };

    struct Settings { float range{150}; float speed_of_sound{343}; int rays_per_frame{16}; bool snow{false}; };

    inline float clamp01(float v) { return std::clamp(v, 0.0f, 1.0f); }
    inline float smooth(float t) { t = clamp01(t); return t * t * (3 - 2 * t); }

    // Loudness over distance: full within 1.5 m, then with the distance, and gone at the end of the range.
    inline float distance_gain(float d, float range)
    {
        const float near = 1.5f;
        return near / std::max(near, d) * (1 - smooth((d / range - 0.6f) / 0.4f));
    }
    inline float air_cutoff(float d, float range) { return 20000 * std::pow(0.2f, clamp01(d / range)); }           // 4 kHz at the end

    // What the surroundings of one place are like, learned from rays that start there and bounce.
    struct Space
    {
        V3 at;
        bool known{false};
        float free_path{4}, open{1};                                          // mean way between two walls; share of rays that get away
        Bands swallow{};                                                      // what the walls take on average, those hit more often count more
        struct Spot { V3 p; V3 seen_from; bool far{false}; V3 by; };          // places in sight of here, or (far) of a place in sight: by
        std::vector<Spot> spots;
        // A look round at the height of the ears. Where one direction reaches much farther than the one beside it there is an
        // edge: a door, the corner of a house. Just behind it is where a voice comes round.
        static constexpr int LOOKS = 72;
        float reach[LOOKS]{};                                                 // 0 = not looked yet
        int look{0};
        std::vector<Spot> edges; size_t next_edge{0};
        void looked(int i, float way)
        {
            reach[i] = way;
            for (int j : {(i + 1) % LOOKS, (i + LOOKS - 1) % LOOKS})
            {
                if (reach[j] <= 0 || std::fabs(reach[j] - way) < 1) continue;
                int farther = reach[j] > way ? j : i; float edge = std::min(reach[j], way), turn = farther * 6.2831853f / LOOKS;
                V3 p = at + V3{std::cos(turn), std::sin(turn), 0} * (edge + 0.4f);
                bool known_one = false;
                for (Spot& e : edges) if ((e.p - p).len() < 0.4f + 0.02f * edge) { e = {p, at, false, {}}; known_one = true; break; }
                if (!known_one) put(edges, next_edge, Spot{p, at, false, {}}, 32);
            }
        }
        struct Wall { V3 p; V3 normal; uint8_t made{0}; };                                     // the first thing the rays hit
        std::vector<Wall> walls;
        size_t next_spot{0}, next_wall{0};
        uint32_t used{0};
        void moved(V3 to)
        {
            if ((to - at).len() > 1.0f)
            {
                // somewhere else: what is far from here no longer counts
                if ((to - at).len() > 8) { *this = Space{}; }
                auto old = [&](const Spot& s) { return (s.seen_from - to).len() > 3; };
                std::erase_if(spots, old); std::erase_if(edges, old); next_edge = 0; std::fill(std::begin(reach), std::end(reach), 0.0f);
                std::erase_if(walls, [&](const Wall& w) { return (w.p - to).len() > 60; });
                next_spot = next_wall = 0;
                used = std::min(used, 50u); struck = std::min(struck, 50u);     // look again, but not from nothing
                at = to;
            }
            else if (!known) at = to;
        }
        void keep_spot(Spot s) { put(spots, next_spot, s, 96); }
        void keep_wall(V3 p, V3 n, uint8_t made) { put(walls, next_wall, Wall{p, n, made}, 32); }
        template <typename T> static void put(std::vector<T>& v, size_t& next, T one, size_t most)
        {
            if (v.size() < most) { v.push_back(one); return; }
            v[next++ % most] = one;
        }
        void learn(float way, bool got_away, uint8_t made)
        {
            const float k = std::max(0.006f, 1.0f / (1 + static_cast<float>(used)));  // the last 160 rays or so
            open += ((got_away ? 1.0f : 0.0f) - open) * k;
            if (!got_away)
            {
                const float w = std::max(0.006f, 1.0f / (1 + static_cast<float>(struck++)));
                free_path += (way - free_path) * w;
                for (int b = 0; b < BANDS; ++b) swallow[b] += (stuff(made).swallow[b] - swallow[b]) * w;
            }
            if (++used > 24) known = true;
        }
        // Of all sound that meets the edge of this place, how much does not come back
        float lost(int b) const { const float a = std::min(0.95f, swallow[b] + THINGS[b]); return std::min(0.98f, a + (1 - a) * open); }
        // How long it rings: Eyring's rule for each octave, with what the air takes
        Ring ring() const
        {
            Ring r; r.across = free_path;
            const float whole = loud();
            for (int b = 0; b < BANDS; ++b)
            {
                r.seconds[b] = std::clamp(13.8155f / (343 * (-std::log(1 - lost(b)) / free_path + AIR[b])), 0.12f, 5.0f);
                r.loud[b] = std::max(0.01f, MOUTH[b] * filled(b) / std::max(1e-4f, whole));
            }
            return r;
        }
        // The sound that fills a room against the voice itself a metre and a half away (at 500 Hz): small and bare rooms are loud.
        // Real rooms are a good deal louder still, but there one listens with two ears and a moving head.
        float loud() const { return filled(2); }

      private:
        float filled(int b) const
        {
            const float a = lost(b), surface = 13.5f * free_path * free_path;
            const float shut = smooth((0.6f - open) / 0.45f);                 // under the open sky nothing comes back
            return shut * std::min(0.32f, 0.22f * std::sqrt(50.3f * (1 - a) / std::max(1.0f, surface * a)));
        }
        uint32_t struck{0};
    };

    class Acoustics
    {
      public:
        Settings set;
        explicit Acoustics(uint32_t seed = 1) : m_rand(seed * 2654435761u + 1) {}

        void talker(int id, V3 at) { Talker& t = m_talkers[id]; if ((at - t.at).len() > 8) t = Talker{}; t.at = at; t.wanted = true; }
        void quiet(int id) { m_talkers.erase(id); }
        // The listener talks too and wants to hear what the room makes of it.
        void myself(bool on) { m_me_talks = on; if (!on) m_me.echoes.clear(); }
        void clear() { m_talkers.clear(); m_here = Space{}; }
        size_t talkers() const { return m_talkers.size(); }

        // Once per frame. Costs at most set.rays_per_frame rays, none while nobody talks.
        void step(V3 listener, const Trace& trace)
        {
            m_listener = listener;
            if (m_talkers.empty() && !m_me_talks) return;
            m_left = m_talkers.empty() ? set.rays_per_frame / 2 : set.rays_per_frame; m_trace = &trace;
            m_here.moved(listener);
            // Straight lines first: they matter most and are cheap. Then the search for ways round, then the rooms.
            // Every frame begins somewhere else: if one round took just the rays of one frame, the same job would always be left over.
            m_turn += static_cast<size_t>(roll() * 64);
            for (int round = 0; m_left > 0 && round < 64; ++round)
            {
                m_turn = (m_turn + 1) % (m_talkers.size() * 4 + (m_me_talks ? 2 : 0));
                if (m_turn >= m_talkers.size() * 4) { m_me.at = listener; if (m_turn % 2) echo(m_me); else explore(m_here); continue; }
                auto it = m_talkers.begin(); std::advance(it, m_turn / 4);
                Talker& t = it->second;
                if ((t.at - listener).len() > set.range) { t.reached = false; continue; }
                t.space.moved(t.at);
                switch (m_turn % 4)
                {
                case 0: straight(t); break;
                case 1: around(t); break;
                case 2: explore(m_here); if (t.clear < 0.99f) { look_round(m_here); spread(m_here); } break;
                case 3: if (t.clear < 0.99f) { explore(t.space); look_round(t.space); spread(t.space); } else echo(t); break;
                }
            }
            m_trace = nullptr;
        }

        Hearing hear(int id) const
        {
            Hearing h;
            auto it = m_talkers.find(id);
            if (it == m_talkers.end()) return h;
            const Talker& t = it->second;
            V3 way = t.at - m_listener;
            float d = way.len();
            h.range_gain = 1 - smooth((d / set.range - 0.6f) / 0.4f);
            float clear = t.clear, through = t.through;
            h.straight.dir = way.unit(); h.straight.length = d;
            h.straight.gain = distance_gain(d, set.range) * (clear + (1 - clear) * through);
            float dull = std::exp(std::log(t.dull) * (1 - clear) + std::log(20000.0f) * clear);
            h.straight.cutoff = std::min(air_cutoff(d, set.range), dull);
            if (t.path.found && clear < 0.95f)
            {
                const Path& p = t.path;
                float length = p.length(m_listener, t.at), bend = p.bend(m_listener, t.at);
                h.around.dir = (p.first() - m_listener).unit(); h.around.length = length;
                h.around.gain = distance_gain(length, set.range) * (1 - clear) / (1 + 0.8f * bend * bend) * p.sure;
                h.around.cutoff = std::min(air_cutoff(length, set.range), 14000 / (1 + 4 * bend * bend));
            }
            // Both rooms ring. The listener's counts in full, the other one as far as it is open to here.
            float reach = std::max(clear, t.path.found ? 0.5f * t.path.sure : 0.0f);
            float direct = std::max(h.straight.gain, h.around.gain);
            if (m_here.known) { h.here = m_here.ring(); h.room_gain = m_here.loud() * std::sqrt(direct) * h.range_gain * (0.35f + 0.65f * reach); }
            if (t.clear < 0.99f && t.space.known) { h.there = t.space.ring(); h.there_gain = t.space.loud() * (1 - clear); }
            for (const Reflection& r : t.echoes)
            {
                float length = (r.p - m_listener).len() + (t.at - r.p).len();
                float later = (length - d) / set.speed_of_sound;
                if (later < 0.004f || later > 0.45f) continue;
                h.echoes.push_back({(r.p - m_listener).unit(), later, distance_gain(length, set.range * 4) * r.gain() * h.range_gain * r.sure * clear, r.cutoff()});
            }
            std::sort(h.echoes.begin(), h.echoes.end(), [](const Echo& x, const Echo& y) { return x.gain > y.gain; });
            if (h.echoes.size() > 4) h.echoes.resize(4);
            return h;
        }

        // What comes back of the listener's own voice: never the voice itself, that one hears anyway. late: seconds until a sound that was
        // made is played. Walls so near that their echo would come too late are left to the ringing of the room.
        Hearing hear_myself(float late) const
        {
            Hearing h; h.straight.gain = h.around.gain = 0;
            if (!m_me_talks || !m_here.known) return h;
            h.here = m_here.ring(); h.room_gain = 1.35f * m_here.loud();
            for (const Reflection& r : m_me.echoes)
            {
                float length = 2 * (r.p - m_listener).len(), later = length / set.speed_of_sound - late;
                if (later < 0 || later > 0.45f) continue;
                h.echoes.push_back({(r.p - m_listener).unit(), std::max(later, 0.004f), distance_gain(length, set.range * 4) * r.gain() * r.sure, r.cutoff()});
            }
            std::sort(h.echoes.begin(), h.echoes.end(), [](const Echo& x, const Echo& y) { return x.gain > y.gain; });
            if (h.echoes.size() > 4) h.echoes.resize(4);
            return h;
        }

        // for tests
        const Space& here() const { return m_here; }
        float clearness(int id) const { auto i = m_talkers.find(id); return i == m_talkers.end() ? 0 : i->second.clear; }
        long traced() const { return m_traced; }

      private:
        struct Path                                                           // round up to four corners
        {
            bool found{false};
            V3 at[4]; int n{0};
            float sure{0};                                                    // fades in and out instead of jumping
            V3 first() const { return at[0]; }
            void add(V3 p) { if (n < 4) at[n++] = p; }
            float length(V3 a, V3 b) const { float sum = 0; for (int i = 0; i < n; ++i) { sum += (at[i] - a).len(); a = at[i]; } return sum + (b - a).len(); }
            float bend(V3 a, V3 b) const                                      // all turns together, radians
            {
                float sum = 0; V3 last{}; bool any = false;
                for (int i = 0; i <= n; ++i)
                {
                    V3 to = i < n ? at[i] : b, w = to - a; a = to;
                    if (w.len() < 0.05f) continue;
                    if (any) sum += std::acos(std::clamp(last.unit().dot(w.unit()), -1.0f, 1.0f));
                    last = w; any = true;
                }
                return sum;
            }
        };
        struct Reflection
        {
            V3 p; uint8_t made{0}; float sure{0};
            // what a wall throws back like a mirror; the rest is scattered and part of the ringing. And how much of the highs is left of it.
            float gain() const { const Stuff& s = stuff(made); return 0.75f * std::sqrt((1 - s.swallow[2]) * (1 - s.scatter)); }
            float cutoff() const { const Stuff& s = stuff(made); return std::clamp(9000 * (1 - s.swallow[5]) / (1 - s.swallow[2]) * (1 - 0.5f * s.scatter), 1000.0f, 9000.0f); }
        };
        struct Talker
        {
            V3 at; bool wanted{false}, reached{true}, measured{false};
            float clear{1}, through{0.1f}, dull{600};
            int look{0};
            Space space; Path path; std::vector<Reflection> echoes;
        };

        float roll() { m_rand ^= m_rand << 13; m_rand ^= m_rand >> 17; m_rand ^= m_rand << 5; return (m_rand & 0xFFFFFF) / float(0x1000000); }
        bool hits(V3 a, V3 b, V3& at, V3& n) { --m_left; ++m_traced; m_made = 0; return (*m_trace)(a, b, at, n, m_made); }     // m_made: of what
        // Some walls and floors of the game can be seen through from one side: only what is free both ways is open.
        bool free(V3 a, V3 b) { V3 x, n; return !hits(a, b, x, n) && !hits(b, a, x, n); }

        // Rays to the talker's head and a little beside it: half hidden is half as loud, so passing a corner is no click.
        void straight(Talker& t)
        {
            static const float beside[5][2] = {{0, 0}, {0.35f, 0}, {-0.35f, 0}, {0, 0.3f}, {0, -0.3f}};
            V3 way = (t.at - m_listener).unit(), side = V3{-way.y, way.x, 0}.unit();
            const float* b = beside[t.look++ % 5];
            V3 to = t.at + side * b[0] + V3{0, 0, b[1]}, at, n;
            bool blocked = hits(m_listener, to, at, n); const uint8_t near_side = m_made;
            const bool measure = !t.measured || t.look % 5 == 1;
            V3 back, m; bool behind = (!blocked || measure) && hits(to, m_listener, back, m), one_side = !blocked && behind;
            const uint8_t far_side = behind ? m_made : near_side;
            blocked |= behind;
            float now = blocked ? 0.0f : 1.0f;
            t.clear = t.measured ? t.clear + (now - t.clear) * 0.12f : now;
            if (blocked && (measure || one_side))                  // how thick is it: the same way from the other side
            {
                // From the first surface beside the talker to the first one beside the listener. Some are seen from one side only, such as
                // ceilings that rays leave a room through: so those behind the first one count too, looked for from both ends.
                const V3 along = (to - m_listener).unit(); const float whole = (to - m_listener).len();
                float nearest = whole, farthest = 0; int sides = 0;           // on the way from the listener, metres
                auto pass = [&](V3 from, V3 goal, V3 hit)
                {
                    const V3 on = (goal - from).unit();
                    for (float step = 0.1f; ; step *= 2)                          // a start inside of something hits it again at once: farther each time
                    {
                        const float d = (hit - m_listener).dot(along); nearest = std::min(nearest, d); farthest = std::max(farthest, d);
                        const V3 next = hit + on * step; if (step > 2 || (goal - next).dot(on) < 0.1f) break;
                        V3 x, y; if (!hits(next, goal, x, y)) break; hit = x;
                    }
                    ++sides;
                };
                if (!one_side) pass(m_listener, to, at);
                if (behind) pass(to, m_listener, back);
                // seen from one side only: nobody knows, but it is no sheet of paper
                const float thick = std::max(sides == 2 ? 0.02f : 0.5f, farthest - nearest);
                // Up to a metre one wall, of the heavier of its two sides. More is several walls with rooms between them, or the ground.
                const uint8_t one = one_side ? far_side : near_side, two = far_side;
                float loss = std::max(wall_loss(one, thick), wall_loss(two, thick)), dull = std::min(wall_cutoff(one, thick), wall_cutoff(two, thick));
                if (thick > 1) { loss += 0.5f * std::min(wall_loss(one, 1), wall_loss(two, 1)) * smooth((thick - 1) / 2) + (std::min(stuff(one).solid, stuff(two).solid) >= 1 ? 8 : 1.5f) * (thick - 1); dull = std::max(150.0f, dull / (1 + 0.5f * (thick - 1))); }
                float through = std::pow(10.0f, -loss / 20);
                float k = t.measured ? 0.3f : 1.0f;
                t.through += (through - t.through) * k; t.dull += (dull - t.dull) * k;
            }
            t.measured = true;
            if (t.clear < 0.3f) t.echoes.clear();                             // no longer in the same place: neither are they
        }

        bool open(const Path& p, V3 a, V3 b)
        {
            V3 x, n, from = a;                                                // most ways end at a wall at once: the look back only for the good ones
            for (int i = 0; i <= p.n; ++i) { V3 to = i < p.n ? p.at[i] : b; if (hits(from, to, x, n)) return false; from = to; }
            from = a;
            for (int i = 0; i <= p.n; ++i) { V3 to = i < p.n ? p.at[i] : b; if (hits(to, from, x, n)) return false; from = to; }
            return true;
        }

        // Is the known way round still open, and is there a better one?
        void around(Talker& t)
        {
            Path& p = t.path;
            if (t.clear > 0.95f) { p.sure = std::max(0.0f, p.sure - 0.05f); if (p.sure == 0) p.found = false; return; }
            if (p.found)
            {
                if (open(p, m_listener, t.at)) p.sure = std::min(1.0f, p.sure + 0.12f);
                else { p.sure -= 0.25f; if (p.sure <= 0) p = Path{}; }
            }
            for (int i = 0, seen = m_left; i < 24 && m_left > 0 && seen - m_left < 6; ++i)
            {
                Path q; q.found = true;
                float dice = roll();
                if (p.found && i % 3)                                         // pull the string tighter
                {
                    q = p;
                    int k = std::min(p.n - 1, static_cast<int>(roll() * p.n));
                    if (i % 3 == 2) { if (auto* e = pick(roll() < 0.5f ? m_here : t.space)) q.at[k] = e->p; }
                    else if (p.n > 1 && dice < 0.3f) { for (int j = k; j + 1 < q.n; ++j) q.at[j] = q.at[j + 1]; --q.n; }
                    else
                    {
                        V3 a = k ? p.at[k - 1] : m_listener, b = k + 1 < p.n ? p.at[k + 1] : t.at;
                        V3 way = (b - a).unit(), on = a + way * (p.at[k] - a).dot(way);
                        float r = (roll() < 0.3f ? 3.0f : 0.4f) * roll();
                        q.at[k] = p.at[k] + (on - p.at[k]) * roll() + V3{(roll() - 0.5f) * r, (roll() - 0.5f) * r, (roll() - 0.5f) * r};
                    }
                }
                else
                {
                    const Space::Spot* mine = dice < 0.75f ? pick(m_here) : nullptr;
                    const Space::Spot* theirs = dice > 0.25f ? pick(t.space) : nullptr;
                    if (!mine && !theirs) return;
                    if (mine) { if (mine->far) q.add(mine->by); q.add(mine->p); }
                    if (theirs) { q.add(theirs->p); if (theirs->far) q.add(theirs->by); }
                }
                if (p.found && cost(q, t) >= cost(p, t) * 0.98f) continue;    // not better: no ray wasted
                if (q.length(m_listener, t.at) > set.range * 1.5f || !open(q, m_listener, t.at)) continue;
                q.sure = p.found ? p.sure : 0.15f;
                p = q;
            }
        }
        float cost(const Path& p, const Talker& t) const { return p.length(m_listener, t.at) + 2.5f * p.bend(m_listener, t.at); }
        const Space::Spot* pick(const Space& s)
        {
            if (!s.edges.empty() && roll() < 0.6f) return &s.edges[static_cast<size_t>(roll() * s.edges.size())];
            return s.spots.empty() ? nullptr : &s.spots[static_cast<size_t>(roll() * s.spots.size())];
        }
        void look_round(Space& s)
        {
            for (int i = 0; i < 2 && m_left > 0; ++i)
            {
                int k = s.look = (s.look + 1) % Space::LOOKS;                 // one after the other: neighbours are compared
                float turn = k * 6.2831853f / Space::LOOKS; V3 at, n, dir{std::cos(turn), std::sin(turn), 0};
                s.looked(k, hits(s.at, s.at + dir * 80, at, n) ? std::max(0.01f, (at - s.at).len()) : 80);
            }
        }

        V3 anywhere() { float turn = roll() * 6.2831853f, up = (roll() < 0.6f ? 0.35f : 1.0f) * (2 * roll() - 1), flat = std::sqrt(std::max(0.0f, 1 - up * up)); return {std::cos(turn) * flat, std::sin(turn) * flat, up}; }

        // A ray from a place already known, to get round corners. Of three places the farthest: behind doors is more to find.
        void spread(Space& s)
        {
            const Space::Spot* from = nullptr;
            for (int i = 0; i < 3; ++i) { auto* x = pick(s); if (x && !x->far && (!from || (x->p - s.at).len() > (from->p - s.at).len())) from = x; }
            if (!from) return;
            V3 start = from->p, dir = anywhere(), at, n;
            float reach = std::min((hits(start, start + dir * 80, at, n) ? (at - start).len() : 80) - 0.3f, set.range * 0.6f);
            if (reach > 0.6f) s.keep_spot({start + dir * (reach * (0.25f + 0.75f * roll())), s.at, true, start});
        }

        // One ray into the room, followed over two walls.
        void explore(Space& s)
        {
            V3 from = s.at, dir = anywhere();
            const float FAR = 80;
            for (int bounce = 0; bounce < 3 && m_left > 0; ++bounce)
            {
                V3 at, n;
                bool hit = hits(from, from + dir * FAR, at, n);
                float way = hit ? (at - from).len() : FAR;
                const uint8_t made = set.snow && s.open > 0.12f && n.z > 0.5f && m_made >= static_cast<uint8_t>(Made::Soil) ? static_cast<uint8_t>(Made::Snow) : m_made;
                s.learn(way, !hit, made);
                if (bounce == 0)
                {
                    float reach = std::min(way - 0.3f, set.range * 0.6f);
                    if (reach > 0.4f) s.keep_spot({from + dir * (reach * (0.25f + 0.75f * roll())), s.at, false, {}});
                    if (hit) s.keep_wall(at, n, made);
                }
                if (!hit) return;
                V3 mirror = dir - n * (2 * dir.dot(n));
                // rough walls: somewhere between a mirror and anywhere
                V3 any{roll() * 2 - 1, roll() * 2 - 1, roll() * 2 - 1};
                dir = (mirror + any.unit() * (0.25f + stuff(made).scatter)).unit();
                if (dir.dot(n) < 0.05f) dir = (dir + n * (0.1f - dir.dot(n))).unit();
                from = at + n * 0.05f;
            }
        }

        // Echoes off single walls: where a mirror in the wall would show the talker.
        void echo(Talker& t)
        {
            const Space& s = m_here;
            if (!t.echoes.empty())
            {
                size_t i = static_cast<size_t>(roll() * t.echoes.size());
                Reflection& r = t.echoes[i];
                V3 off = (m_listener - r.p).unit() * 0.08f;
                if (free(m_listener, r.p + off) && free(r.p + off, t.at)) r.sure = std::min(1.0f, r.sure + 0.2f);
                else if ((r.sure -= 0.34f) <= 0) { t.echoes.erase(t.echoes.begin() + static_cast<long>(i)); return; }
            }
            if (s.walls.empty()) return;
            const Space::Wall& w = s.walls[static_cast<size_t>(roll() * s.walls.size())];
            float l = (m_listener - w.p).dot(w.normal), k = (t.at - w.p).dot(w.normal);
            if (l < 0.2f || k < 0.2f) return;
            V3 image = t.at - w.normal * (2 * k), way = image - m_listener;
            V3 p = m_listener + way * (l / (l + k));
            float later = (way.len() - (t.at - m_listener).len()) / set.speed_of_sound;
            if (later < 0.004f || later > 0.45f) return;
            for (Reflection& r : t.echoes) if ((r.p - p).len() < 0.7f + 0.1f * way.len()) { r.p = r.p + (p - r.p) * 0.3f; r.made = w.made; return; }   // the same wall; it goes along with the players
            V3 at, n;
            if (!hits(m_listener, p + way.unit() * 0.5f, at, n) || (at - p).len() > 0.6f) return;                             // no wall there
            if (!free(p + w.normal * 0.08f, t.at)) return;
            if (t.echoes.size() < 6) t.echoes.push_back({p, w.made, 0.2f});
            else { auto weakest = std::min_element(t.echoes.begin(), t.echoes.end(), [](auto& a, auto& b) { return a.sure < b.sure; }); if (weakest->sure < 0.3f) *weakest = {p, w.made, 0.2f}; }
        }

        std::map<int, Talker> m_talkers;
        Talker m_me; bool m_me_talks{false};
        Space m_here;
        V3 m_listener;
        const Trace* m_trace{};
        uint32_t m_rand;
        size_t m_turn{0};
        int m_left{0}; uint8_t m_made{0};
        long m_traced{0};
    };
}
