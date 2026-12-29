// Takes steady noise (fans, hum, hiss) out of the microphone and says how much of what is left could be a voice. Works on 50 Hz
// wide slices of the sound, 100 times a second. 10 ms late. 48 kHz.
// How loud the noise is: Gerkmann and Hendriks 2012 (a slice counts as noise as far as it is not likely to be a voice), held down
// by the quietest moment of the last while, so that a long vowel does not become noise. How much is taken away: Ephraim and Malah's
// log amplitude estimate, after Cohen (OM-LSA).
#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <complex>
#include <cstring>

namespace votvmp::voice
{
    template <int Points> class Transform                            // in place
    {
      public:
        static constexpr int N = Points;
        using C = std::complex<float>;
        Transform()
        {
            for (int i = 0; i < N / 2; ++i) m_turn[i] = std::polar(1.0f, -2 * 3.14159265f * i / N);
            for (int i = 0, j = 0; i < N; ++i) { m_order[i] = j; for (int b = N >> 1; (j ^= b) < b && b; b >>= 1) {} }
        }
        void run(C* v, bool back) const
        {
            for (int i = 0; i < N; ++i) if (i < m_order[i]) std::swap(v[i], v[m_order[i]]);
            for (int len = 2; len <= N; len <<= 1)
                for (int i = 0; i < N; i += len)
                    for (int k = 0, step = N / len; k < len / 2; ++k)
                    {
                        const C t = m_turn[k * step], b = v[i + k + len / 2], a = v[i + k];
                        const float im = back ? -t.imag() : t.imag();
                        const C w{b.real() * t.real() - b.imag() * im, b.real() * im + b.imag() * t.real()};
                        v[i + k] = a + w; v[i + k + len / 2] = a - w;
                    }
        }
      private:
        std::array<C, N / 2> m_turn; std::array<int, N> m_order;
    };
    using Fourier = Transform<1024>;

    class Clean
    {
      public:
        static constexpr int HOP = 480, WINDOW = 960, BINS = Fourier::N / 2 + 1, LATE = HOP;
        static constexpr float MOST = 0.063f;                        // what is left of noise: -24 dB. Nothing at all sounds like a broken line.
        bool on{true};                                               // off: the sound stays as it is, only later; the numbers below are still right
        float noise{1e-9f}, voice{0};                                // power between 250 and 3800 Hz: of the noise, of what is left without it

        Clean() { for (int i = 0; i < WINDOW; ++i) m_window[i] = std::sin(3.14159265f * (i + 0.5f) / WINDOW); m_before.fill(1); }

        void run(float* s, int n)                                    // n: whole steps of HOP
        {
            float noises = 0, voices = 0; int steps = 0;
            for (int at = 0; at + HOP <= n; at += HOP, ++steps)
            {
                std::copy(m_in.begin() + HOP, m_in.end(), m_in.begin()); std::copy_n(s + at, HOP, m_in.begin() + HOP);
                step();
                for (int i = 0; i < HOP; ++i) { s[at + i] = m_out[i]; m_out[i] = m_out[i + HOP]; m_out[i + HOP] = 0; }
                noises += noise; voices += voice;
            }
            if (steps) { noise = noises / steps; voice = voices / steps; }
        }

      private:
        static float e1(float x)                                     // the integral of exp(-t)/t from x on
        {
            if (x < 1) return -std::log(x) - 0.57721566f + x * (0.99999193f + x * (-0.24991055f + x * (0.05519968f + x * (-0.00976004f + x * 0.00107857f))));
            return std::exp(-x) / x * ((x * (x + 2.334733f) + 0.250621f) / (x * (x + 3.330657f) + 1.681534f));
        }
        void step()
        {
            Fourier::C v[Fourier::N]{};
            for (int i = 0; i < WINDOW; ++i) v[i] = m_in[i] * m_window[i];
            m_fourier.run(v, false);
            float power[BINS], all = 0; for (int k = 0; k < BINS; ++k) { power[k] = std::norm(v[k]); all += power[k]; }
            if (!m_known)
            {
                if (all < 1e-6f) { std::fill_n(m_out.begin() + HOP, HOP, 0.0f); noise = 1e-9f; voice = 0; return; }     // a device that has only been switched on gives nothing yet
                if (m_first < 6) for (int k = 0; k < BINS; ++k) m_noise[k] = m_first ? std::min(m_noise[k] * 1.3f, m_noise[k] * 0.7f + power[k] * 0.3f) : power[k];
                m_known = ++m_first >= 6;
                m_least = m_least_now = m_noise;
            }
            const bool turn = ++m_age % 50 == 0;                     // the quietest of 2 to 2.5 s
            if (turn) { m_slot = (m_slot + 1) % 4; }
            float in = 0, left = 0;
            for (int k = 0; k < BINS; ++k)
            {
                float& n = m_noise[k]; n = std::max(n, LEAST);
                // how likely is this a voice: at 15 dB over the noise certainly
                const float after = power[k] / n;
                float p = 1 / (1 + 32.6228f * std::exp(-std::min(after, 80.0f) * 0.969347f));
                m_sure[k] = 0.9f * m_sure[k] + 0.1f * p; if (m_sure[k] > 0.99f) p = std::min(p, 0.99f);
                n = 0.8f * n + 0.2f * (p * n + (1 - p) * power[k]);
                m_smooth[k] = 0.85f * m_smooth[k] + 0.15f * power[k];
                if (turn) { m_past[m_slot][k] = m_least_now[k]; m_least_now[k] = m_smooth[k]; m_least[k] = std::min({m_past[0][k], m_past[1][k], m_past[2][k], m_past[3][k]}); }
                m_least_now[k] = std::min(m_least_now[k], m_smooth[k]);
                if (m_age > 250) n = std::min(n, 4 * std::max(std::min(m_least[k], m_least_now[k]), LEAST));
                // how much of it is voice
                const float now = std::min(power[k] / n, 1000.0f);
                const float before = std::max(0.97f * m_before[k] + 0.03f * std::max(now - 1, 0.0f), 0.0025f);
                const float share = before / (1 + before), x = std::max(share * now, 1e-4f);
                float gain = std::min(1.0f, share * std::exp(0.5f * e1(x)));
                m_before[k] = gain * gain * now;
                const float likely = 1 / (1 + 0.6f * (1 + before) * std::exp(-std::min(x, 60.0f)));
                gain = std::pow(std::max(gain, 1e-3f), likely) * std::pow(MOST, 1 - likely);
                gain = std::max(gain, MOST);
                if (k >= 5 && k <= 81) { in += n; left += power[k] * gain * gain; }
                m_gain[k] = gain;
            }
            const float to_power = 2.0f / (Fourier::N * WINDOW * 0.5f);     // Parseval, and what the window takes away
            noise = in * to_power; voice = m_age > 15 ? left * to_power : 0;      // the noise is not known at once
            if (on) for (int k = 0; k < BINS; ++k)
            {
                // neighbours together: single slices that flicker sound like water
                const float g = 0.25f * m_gain[std::max(0, k - 1)] + 0.5f * m_gain[k] + 0.25f * m_gain[std::min(BINS - 1, k + 1)];
                v[k] *= g; if (k > 0 && k < Fourier::N / 2) v[Fourier::N - k] = std::conj(v[k]);
            }
            m_fourier.run(v, true);
            for (int i = 0; i < WINDOW; ++i) m_out[i] += v[i].real() / Fourier::N * m_window[i];
        }
        static constexpr float LEAST = 1e-7f;                        // the softest noise there is: about -100 dB
        Fourier m_fourier;
        std::array<float, WINDOW> m_window{}, m_in{}, m_out{};
        std::array<float, BINS> m_noise{}, m_sure{}, m_smooth{}, m_least{}, m_least_now{}, m_before{}, m_gain{};
        std::array<std::array<float, BINS>, 4> m_past{};
        bool m_known{false}; int m_first{0}, m_age{0}, m_slot{0};
    };
}
