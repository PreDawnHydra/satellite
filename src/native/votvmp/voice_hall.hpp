// The ringing of a room, the way rooms do it: thousands of echoes a second that have lost all likeness to the first sound. That is noise
// which dies away, each octave at its own speed (Moorer 1979; Vorländer 2008), laid over the voice by fast convolution. Rooms made of a few delays that feed each
// other, as here before, repeat the same few echoes at first: that sounds like a tin.
// The answer changes with the room bit by bit while it is used. No delay: a block of 20 ms goes in and comes out.
#pragma once
#include <memory>
#include <random>
#include <vector>

#include "voice_clean.hpp"
#include "voice_materials.hpp"

namespace votvmp::voice
{
    class Hall
    {
      public:
        static constexpr int STEP = 960, N = 2048, BINS = N / 2 + 1, PARTS = 130;    // 2.6 s
        static constexpr float FASTEST = 0.12f, LONGEST = 3.0f;               // seconds a room may ring
        // both: ears hear different things. Else one sound, for a room that is heard through a door. begin: leave out so much of the start.
        explicit Hall(bool both = true) : m_both(both) {}

        // left and right get added to. For one sound right is not used.
        void run(const float* in, const Ring& ring, float begin, float* left, float* right)
        {
            float loud = 0; for (int i = 0; i < STEP; ++i) loud = std::max(loud, std::fabs(in[i]));
            if (loud > 1e-6f) m_idle = 0; else if (m_idle < PARTS + 1) ++m_idle;
            if (silent()) { if (m_ready) { m_ready = false; m_next = 0; m_parts.clear(); m_heard.clear(); } return; }
            if (!m_ready) { m_ring = ring; m_begin = begin; m_parts.assign(PARTS, {}); m_heard.assign(PARTS, {}); m_ready = true; m_next = 0; m_left = parts(); }
            follow(ring, begin);
            // what came in, as a spectrum
            std::vector<C>& w = m_work; w.assign(N, C{}); for (int i = 0; i < STEP; ++i) w[i] = in[i];
            fourier().run(w.data(), false);
            m_at = (m_at + PARTS - 1) % PARTS; Spectrum& now = m_heard[m_at]; now.size(); now.quiet = loud <= 1e-6f;
            for (int k = 0; k < BINS; ++k) { now.re[k] = w[k].real(); now.im[k] = w[k].imag(); }

            Sum& old = m_old; Sum& change = m_change; old.clear(); change.clear(); bool changed = false;
            const int count = parts();
            // The start of the answer is needed first: a new room is made just ahead of the sound.
            for (int i = 0; i < 4 && m_left > 0; ++i, --m_left)
            {
                const int p = m_next++; Part fresh = make(p);
                if (!heard(p).quiet && heard(p).any()) { mix(change, heard(p), fresh, 1); if (m_parts[p].any()) mix(change, heard(p), m_parts[p], -1); changed = true; add_old(old, p); }
                m_parts[p] = std::move(fresh); m_fresh[i] = p;
            }
            for (int p = 0; p < count; ++p) if (m_parts[p].any() && heard(p).any() && !heard(p).quiet && !is_fresh(p)) mix(old, heard(p), m_parts[p], 1);
            std::fill(std::begin(m_fresh), std::end(m_fresh), -1);
            back(old, m_tail, left, right);
            if (changed) { float a[STEP]{}, b[STEP]{}; std::vector<C> tail(STEP); back(change, tail, a, b); for (int i = 0; i < STEP; ++i) { float f = (i + 0.5f) / STEP; left[i] += a[i] * f; if (right) right[i] += b[i] * f; } for (int i = 0; i < STEP; ++i) m_tail[i] += tail[i]; }
        }
        static void prepare() { noise(); fourier(); }                        // takes a few hundredths of a second: not while somebody listens
        bool silent() const { return m_idle > PARTS || (m_idle > 2 && m_idle * 0.02f > longest() * 1.1f + 0.1f); }
        // the answer itself, for tests
        const Ring& ring() const { return m_ring; }

      private:
        using C = std::complex<float>;
        struct Spectrum { std::vector<float> re, im; bool quiet{true}; void size() { if (re.empty()) { re.resize(BINS); im.resize(BINS); } } bool any() const { return !re.empty(); } };
        struct Part { std::vector<float> lr, li, rr, ri; int bins{0}; bool any() const { return bins > 0; } };
        struct Sum { std::vector<float> lr = std::vector<float>(BINS), li = lr, rr = lr, ri = lr; void clear() { for (auto* v : {&lr, &li, &rr, &ri}) std::fill(v->begin(), v->end(), 0.0f); } };

        static const Transform<N>& fourier() { static const Transform<N> f; return f; }
        // Noise, cut into octaves once and for all. Low notes are nearly the same at both ears, high ones are not.
        struct Noise
        {
            std::vector<float> band[2][BANDS];
            Noise()
            {
                static constexpr float ALIKE[BANDS] = {0.95f, 0.85f, 0.4f, 0.1f, 0, 0, 0};
                const int length = PARTS * STEP, runup = 4800; std::mt19937 g(20261227); std::normal_distribution<float> n;
                for (int b = 0; b < BANDS; ++b)
                {
                    std::vector<float> cut[3];
                    for (int k = 0; k < 3; ++k)
                    {
                        cut[k].resize(length + runup); for (float& x : cut[k]) x = n(g);    // another noise for each octave: the same one would cancel itself where they meet
                        if (b > 0) pass(cut[k], 125 * std::pow(2.0f, b - 0.5f), true);
                        if (b < BANDS - 1) pass(cut[k], 125 * std::pow(2.0f, b + 0.5f), false); else pass(cut[k], 13000, false);
                    }
                    const float same = std::sqrt(ALIKE[b]), own = std::sqrt(1 - ALIKE[b]);
                    for (int e = 0; e < 2; ++e) { band[e][b].resize(length); for (int i = 0; i < length; ++i) band[e][b][i] = same * cut[2][i + runup] + own * cut[e][i + runup]; }
                }
            }
            static void pass(std::vector<float>& v, float hz, bool high)      // Butterworth, 24 dB an octave: the powers of neighbours add up to one
            {
                for (float q : {0.5412f, 1.3066f}) half(v, hz, q, high);
            }
            static void half(std::vector<float>& v, float hz, float q, bool high)
            {
                const float w = 6.2831853f * hz / 48000, c = std::cos(w), a = std::sin(w) / (2 * q), k = 1 / (1 + a);
                const float b0 = (high ? 1 + c : 1 - c) / 2 * k, b1 = (high ? -(1 + c) : 1 - c) * k, a1 = -2 * c * k, a2 = (1 - a) * k;
                float x1 = 0, x2 = 0, y1 = 0, y2 = 0;
                for (float& x : v) { const float y = b0 * x + b1 * x1 + b0 * x2 - a1 * y1 - a2 * y2; x2 = x1; x1 = x; y2 = y1; y1 = y; x = y; }
            }
        };
        static const Noise& noise() { static const Noise n; return n; }

        const Spectrum& heard(int p) const { return m_heard[(m_at + p) % PARTS]; }
        bool is_fresh(int p) const { for (int f : m_fresh) if (f == p) return true; return false; }
        void add_old(Sum& s, int p) { if (m_parts[p].any()) mix(s, heard(p), m_parts[p], 1); }
        float longest() const { float t = 0; for (float s : m_ring.seconds) t = std::max(t, s); return std::min(t, LONGEST); }
        int parts() const { return std::clamp(static_cast<int>(std::ceil((longest() * 1.05f + 0.06f - std::min(m_begin, 0.2f)) / 0.02f)), 4, PARTS); }

        // Goes along with the room, never by leaps. The answer is made anew when it is noticeably another one.
        void follow(const Ring& to, float begin)
        {
            bool off = std::fabs(m_begin - begin) > 0.008f || std::fabs(to.across / m_ring.across - 1) > 0.1f;
            for (int b = 0; b < BANDS; ++b) off |= std::fabs(to.seconds[b] / m_ring.seconds[b] - 1) > 0.06f || std::fabs(to.loud[b] / m_ring.loud[b] - 1) > 0.06f;
            if (!off || m_left > 0) return;                                          // the one in the making is finished first
            for (int b = 0; b < BANDS; ++b) { m_ring.seconds[b] *= std::clamp(to.seconds[b] / m_ring.seconds[b], 0.7f, 1.4f); m_ring.loud[b] *= std::clamp(to.loud[b] / m_ring.loud[b], 0.7f, 1.4f); }
            m_ring.across *= std::clamp(to.across / m_ring.across, 0.7f, 1.4f); m_begin = begin; m_next = 0; m_left = parts();
        }
        Part make(int p)
        {
            const Noise& n = noise(); std::vector<C>& w = m_work2; w.assign(N, C{});
            const float dt = 1 / 48000.0f, start = m_begin + p * 0.02f; int top = -1;
            const float rise = std::clamp(m_ring.across / 343, 0.002f, 0.06f);        // the first walls take that long to answer
            for (int b = 0; b < BANDS; ++b)
            {
                const float t = std::clamp(m_ring.seconds[b], FASTEST, LONGEST), k = 13.8155f / t;
                if (start * 60 / t > 72) continue;
                top = b;
                // energy: loud squared all in all, if begun at the start
                float e = m_ring.loud[b] * std::sqrt(k * dt) * std::exp(-0.5f * k * start); const float down = std::exp(-0.5f * k * dt);
                const float* l = &n.band[0][b][p * STEP]; const float* r = &n.band[1][b][p * STEP];
                for (int i = 0; i < STEP; ++i) { w[i] += C{l[i] * e, r[i] * e}; e *= down; }
            }
            Part out; if (top < 0) return out;
            if (start < 1.5f * rise) for (int i = 0; i < STEP; ++i) { const float x = std::clamp((start + i * dt) / (1.5f * rise), 0.0f, 1.0f); w[i] *= x * x * (3 - 2 * x); }
            if (p >= PARTS - 20) for (int i = 0; i < STEP; ++i) w[i] *= (PARTS - p - i / float(STEP)) / 20;
            fourier().run(w.data(), false);
            out.bins = std::min(BINS, static_cast<int>(125 * std::pow(2.0f, top + 1.6f) * N / 48000) + 2); if (top == BANDS - 1) out.bins = BINS;
            out.lr.resize(out.bins); out.li.resize(out.bins); if (m_both) { out.rr.resize(out.bins); out.ri.resize(out.bins); }
            for (int i = 0; i < out.bins; ++i)
            {   // two real sounds in one transform: taken apart again
                const C a = w[i], b = std::conj(w[(N - i) % N]), x = 0.5f * (a + b), y = C{0, -0.5f} * (a - b);
                out.lr[i] = x.real(); out.li[i] = x.imag(); if (m_both) { out.rr[i] = y.real(); out.ri[i] = y.imag(); }
            }
            return out;
        }
        static void one(float* re, float* im, const float* a, const float* b, const float* c, const float* d, int n, float k)
        {
            for (int i = 0; i < n; ++i) { re[i] += k * (a[i] * c[i] - b[i] * d[i]); im[i] += k * (a[i] * d[i] + b[i] * c[i]); }
        }
        void mix(Sum& s, const Spectrum& x, const Part& h, float k) const
        {
            one(s.lr.data(), s.li.data(), x.re.data(), x.im.data(), h.lr.data(), h.li.data(), h.bins, k);
            if (m_both) one(s.rr.data(), s.ri.data(), x.re.data(), x.im.data(), h.rr.data(), h.ri.data(), h.bins, k);
        }
        void back(const Sum& s, std::vector<C>& tail, float* left, float* right)
        {
            std::vector<C>& w = m_work; w.assign(N, C{});
            for (int i = 0; i < BINS; ++i)
            {
                const C l{s.lr[i], s.li[i]}, r{s.rr[i], s.ri[i]}, j{0, 1};
                w[i] = l + j * r; if (i > 0 && i < N / 2) w[N - i] = std::conj(l) + j * std::conj(r);
            }
            fourier().run(w.data(), true);
            if (tail.empty()) tail.assign(STEP, C{});
            for (int i = 0; i < STEP; ++i)
            {
                const C y = w[i] * (1.0f / N) + tail[i]; left[i] += y.real(); if (right) right[i] += y.imag();
                tail[i] = w[i + STEP] * (1.0f / N);
            }
        }

        bool m_both, m_ready{false};
        Ring m_ring; float m_begin{0};
        std::vector<Part> m_parts; std::vector<Spectrum> m_heard; std::vector<C> m_tail, m_work, m_work2; Sum m_old, m_change;
        int m_at{0}, m_next{0}, m_left{0}, m_idle{PARTS + 1}, m_fresh[4]{-1, -1, -1, -1};
    };
}
