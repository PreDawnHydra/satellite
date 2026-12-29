// Sound processing for voices: cleaning up the microphone, holding back packets until they can be played evenly, and placing a voice in
// space for two ears with the echo of the room. No game, no network, no sound device in here. 48 kHz, 20 ms at a time.
#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <string>
#include <vector>

#include "voice_clean.hpp"
#include "voice_hall.hpp"
#include "voice_rays.hpp"

namespace votvmp::voice
{
    constexpr int RATE = 48000, FRAME = 960, BLOCK = 60;             // BLOCK: how often filters follow the movement (1.25 ms)
    constexpr float PI = 3.14159265f;
    inline float db(float v) { return 20 * std::log10(std::max(v, 1e-7f)); }
    inline float from_db(float d) { return std::pow(10.0f, d / 20); }
    inline float rms(const float* s, int n) { double e = 0; for (int i = 0; i < n; ++i) e += double(s[i]) * s[i]; return static_cast<float>(std::sqrt(e / std::max(1, n))); }
    // Quiet below 0.8, then rounder and rounder: never beyond 1.
    inline float soft(float v)
    {
        float a = std::fabs(v);
        if (!(a < 1e6f)) return 0;                                   // also catches what is not a number
        return a <= 0.8f ? v : std::copysign(0.8f + 0.2f * std::tanh((a - 0.8f) / 0.2f), v);
    }

    struct Biquad
    {
        float b0{1}, b1{}, b2{}, a1{}, a2{}, z1{}, z2{};
        void low(float hz, float q = 0.7071f) { shape(hz, q, false); }
        void high(float hz, float q = 0.7071f) { shape(hz, q, true); }
        void shape(float hz, float q, bool high)
        {
            float w = 2 * PI * std::clamp(hz, 10.0f, RATE * 0.47f) / RATE, c = std::cos(w), al = std::sin(w) / (2 * q), a0 = 1 + al;
            float k = high ? (1 + c) / 2 : (1 - c) / 2;
            b0 = b2 = k / a0; b1 = (high ? -2 * k : 2 * k) / a0; a1 = -2 * c / a0; a2 = (1 - al) / a0;
        }
        float run(float x) { float y = b0 * x + z1; z1 = b1 * x - a1 * y + z2; z2 = b2 * x - a2 * y; return y; }
        void still() { if (std::fabs(z1) < 1e-15f) z1 = 0; if (std::fabs(z2) < 1e-15f) z2 = 0; }
    };

    // A lowpass that may be moved while it runs without a click (state variable filter).
    struct Glide
    {
        float c1{1}, c2{0}, c3{0}, s1{0}, s2{0};
        void low(float hz, float q)
        {
            float g = std::tan(PI * std::clamp(hz, 20.0f, RATE * 0.45f) / RATE);
            c1 = 1 / (1 + g * (g + 1 / q)); c2 = g * c1; c3 = g * c2;
        }
        float run(float x) { float v3 = x - s2, v1 = c1 * s1 + c2 * v3, v2 = s2 + c2 * s1 + c3 * v3; s1 = 2 * v1 - s1; s2 = 2 * v2 - s2; return v2; }
        void still() { if (std::fabs(s1) < 1e-15f) s1 = 0; if (std::fabs(s2) < 1e-15f) s2 = 0; }
    };

    // ---- the microphone ---------------------------------------------------------------------------------------
    // Takes out rumble and steady noise, finds out whether somebody talks, and brings everybody's usual talking to the same loudness.
    // Only the usual: a whisper stays a whisper and a shout carries further, as it should.
    class Mic
    {
      public:
        float boost{1};                                              // the player's own setting
        float sensitivity{0.5f};                                     // 0 = only loud talking opens it, 1 = nearly everything does
        bool clean{true};                                            // take fans and hum out
        static constexpr float USUAL = -23;                          // dB, what usual talking is brought to

        Mic() { m_rumble.high(85); m_rumble2.high(85, 0.9f); }

        // -> does somebody talk
        bool run(float* s)
        {
            for (int i = 0; i < FRAME; ++i)
            {
                float x = s[i]; if (!(std::fabs(x) < 8)) x = 0;
                s[i] = m_rumble2.run(m_rumble.run(x * boost));
            }
            m_clean.on = clean; m_clean.run(s, FRAME);
            // Steady noise is judged by what is left of it, not by how loud it is: a fan next to the microphone opens nothing.
            float loud = 10 * std::log10(m_clean.voice + 1e-9f), noise = 10 * std::log10(m_clean.noise + 1e-9f);
            m_level = loud;
            float above = 5 - 10 * sensitivity, floor = -54 - 14 * sensitivity;
            float need = std::max(noise + above, floor);
            m_need = need;
            // a click is one frame long, a syllable is not
            if (loud > need) ++m_loud_for; else m_loud_for = 0;
            if (m_loud_for >= 2) { m_open = true; m_hold = 20; }
            else if (m_open && loud > need - 5) m_hold = std::max(m_hold, 12);
            else if (m_open && --m_hold <= 0) m_open = false;
            // usual loudness, learned over half a minute of talking
            if (loud > need + 3)
            {
                float k = m_heard < 50 ? 0.08f : 0.0012f;
                m_usual += (loud - m_usual) * k; ++m_heard;
            }
            float want = from_db(std::clamp(USUAL - m_usual, -15.0f, 32.0f));
            for (int i = 0; i < FRAME; ++i) { m_gain += (want - m_gain) * 0.0002f; s[i] = soft(s[i] * m_gain); }
            return m_open;
        }
        float level() const { return m_level; }                      // dB, for the bar in the settings
        float need() const { return m_need; }
        void usual(float v) { m_usual = v; m_heard = 1000; }          // remembered from the last time
        float usual() const { return m_usual; }

      private:
        Biquad m_rumble, m_rumble2; Clean m_clean;
        float m_level{-90}, m_need{-50}, m_usual{-30}, m_gain{1};
        int m_loud_for{0}, m_hold{0}, m_heard{0};
        bool m_open{false};
    };

    // ---- packets ------------------------------------------------------------------------------------------------
    // Voice packets come unevenly and some never. They are held back as long as this connection needs, no longer.
    class Jitter
    {
      public:
        enum class Kind { Silence, Packet, Lost, Two };         // Two: play data and after together in the time of one
        struct Piece { Kind kind{Kind::Silence}; std::string data; std::string after; bool first{false}; };   // after: the packet behind a lost one, which can help to mend it
        static constexpr int SLOTS = 64, LEAST = 2, MOST = 15;

        void push(uint16_t seq, bool first, bool last, std::string data, double now_ms)
        {
            // straggler from what was already played or given up
            if (m_past && now_ms - m_past_at < 3000 && static_cast<int16_t>(seq - m_last) <= 0 && static_cast<int16_t>(seq - m_last) > -400) { ++late; if (m_base >= 0) note(seq, now_ms); return; }
            if (m_known && !first)
            {
                int ahead = static_cast<int16_t>(seq - m_next);
                if (ahead < -SLOTS || ahead >= SLOTS) { wipe(); m_known = false; }
            }
            // The sender numbers without a gap as long as it talks and says when it starts anew.
            if (!m_known || (first && !holds(seq))) begin(seq, first, now_ms);
            note(seq, now_ms);
            Slot& s = m_slots[seq % SLOTS];
            if (s.used && s.seq == seq) return;                       // the same twice
            s = {true, seq, first, last, std::move(data)};
        }

        // Every 20 ms from the player's side
        Piece pop(double now_ms)
        {
            if (!m_known) return {};
            int ready = count();
            if (!m_playing)
            {
                if (ready == 0) return {};
                bool complete = false; for (auto& s : m_slots) complete |= s.used && s.last;
                if (ready < target() && !complete && now_ms - m_begun < target() * 20) return {};
                m_next = oldest();                                    // what comes first may be missing
                m_playing = true; m_dry = 0; m_started = true;
            }
            if (holds(m_next))
            {
                Slot& s = m_slots[m_next % SLOTS];
                Piece p{Kind::Packet, std::move(s.data), {}, m_started};
                bool last = s.last; s = {}; played(now_ms); m_dry = 0; m_started = false;
                if (last) { finish(); return p; }
                if (too_many(ready) && holds(m_next) && !m_slots[m_next % SLOTS].last)
                {
                    p.kind = Kind::Two; p.after = std::move(m_slots[m_next % SLOTS].data); m_slots[m_next % SLOTS] = {}; played(now_ms); ++squeezed;
                }
                return p;
            }
            if (ready > 0)                                            // later ones are here: this one is lost
            {
                Piece p{Kind::Lost, {}, {}, false};
                if (holds(static_cast<uint16_t>(m_next + 1))) p.after = m_slots[(m_next + 1) % SLOTS].data;
                played(now_ms); ++lost;
                if (++m_dry > 5) { while (!holds(m_next)) played(now_ms); m_dry = 0; }                 // a long gap: go on behind it
                return p;
            }
            if (++m_dry > 6) { finish(); return {}; }                 // nothing more comes
            ++dried;
            return {Kind::Lost, {}, {}, false};                       // late: wait, without moving on
        }
        int target() const { return std::clamp(static_cast<int>(std::ceil(m_uneven / 20.0)) + 1, LEAST, MOST); }
        int count() const { int n = 0; for (auto& s : m_slots) n += s.used; return n; }
        bool playing() const { return m_playing; }
        void reset() { wipe(); *this = Jitter{}; }
        int late{0}, lost{0}, dried{0}, squeezed{0};

      private:
        struct Slot { bool used{false}; uint16_t seq{0}; bool first{false}, last{false}; std::string data; };
        bool holds(uint16_t seq) const { const Slot& s = m_slots[seq % SLOTS]; return s.used && s.seq == seq; }
        void played(double now_ms) { m_last = m_next++; m_past = true; m_past_at = now_ms; }
        // the oldest packet held; there is one
        uint16_t oldest() const { uint16_t o = 0; bool any = false; for (auto& s : m_slots) if (s.used && (!any || static_cast<int16_t>(s.seq - o) < 0)) { o = s.seq; any = true; } return o; }
        void wipe() { for (auto& s : m_slots) s = {}; m_playing = false; }
        void begin(uint16_t seq, bool first, double now_ms)
        {
            if (m_playing && first)
            {
                // the end of what was said before got lost: let what is here be, the new one follows on
                bool room = static_cast<int16_t>(seq - m_next) >= 0 && static_cast<int16_t>(seq - m_next) < SLOTS;
                if (!room) wipe();
            }
            if (!m_playing) { m_next = count() && static_cast<int16_t>(oldest() - seq) < 0 ? oldest() : seq; m_begun = now_ms; }
            m_known = true; m_base = -1;
        }
        void finish() { m_playing = false; bool any = count() > 0; m_known = any; if (any) m_next = oldest(); m_dry = 0; m_plenty = 0; }
        // How unevenly packets come: the quickest one gives the clock, the others are late by so much.
        void note(uint16_t seq, double now_ms)
        {
            if (m_base < 0) { m_base = now_ms; m_base_seq = seq; m_lead = 0; }
            double by = now_ms - (m_base + static_cast<int16_t>(seq - m_base_seq) * 20.0);
            if (by < m_lead) m_lead = by; else m_lead += 0.02;        // clocks drift apart
            double behind = by - m_lead;
            m_uneven += (behind - m_uneven) * (behind > m_uneven ? 0.5 : 0.004);
            m_uneven = std::min(m_uneven, 400.0);
            if (std::abs(static_cast<int16_t>(seq - m_base_seq)) > 8000) { m_base += static_cast<int16_t>(seq - m_base_seq) * 20.0; m_base_seq = seq; }
        }
        // More in hand than needed: play faster for a moment, so that the voice does not come later and later.
        bool too_many(int ready)
        {
            int over = ready - 1 - target();
            if (over > 0) ++m_plenty; else m_plenty = 0;
            if (m_plenty < (over > 6 ? 2 : over > 3 ? 6 : over > 1 ? 15 : 50)) return false;
            m_plenty = 0; return true;
        }
        std::array<Slot, SLOTS> m_slots{};
        bool m_known{false}, m_playing{false}, m_started{false};
        uint16_t m_next{0}, m_base_seq{0}, m_last{0};
        bool m_past{false}; double m_past_at{0};
        int m_dry{0}, m_plenty{0};
        double m_begun{0}, m_base{-1}, m_lead{0}, m_uneven{25};
    };

    // ---- two ears -----------------------------------------------------------------------------------------------
    struct Ears { V3 forward{1, 0, 0}, right{0, 1, 0}, up{0, 0, 1}; };

    // One way a voice arrives: later and duller at the ear turned away (a head as a ball, Brown and Duda).
    class Placed
    {
      public:
        void run(const std::vector<float>& line, size_t at, size_t mask, const Arrival& to, const Ears& ears, float* left, float* right, int n)
        {
            bool fresh = m_gain < 1e-6f && to.gain > 0;
            float x = to.dir.dot(ears.forward), y = to.dir.dot(ears.right), z = to.dir.dot(ears.up);
            float close = clamp01(to.length / 0.6f);                  // inside the head there is no side
            float want_delay = std::min(to.length / 343.0f * RATE, m_most_delay) + 8;
            if (fresh) { m_side = y * close; m_front = x; m_up = z; m_cutoff = to.cutoff; m_delay = want_delay; for (auto& e : m_low) for (auto& f : e) f = {}; }
            for (int i = 0; i < n; i += BLOCK)
            {
                int k = std::min(BLOCK, n - i);
                m_side += (y * close - m_side) * 0.06f; m_front += (x - m_front) * 0.06f; m_up += (z - m_up) * 0.06f;
                m_cutoff *= std::pow(std::max(to.cutoff, 50.0f) / m_cutoff, 0.04f);
                float gain_to = m_gain + (to.gain - m_gain) * 0.05f; if (gain_to < 1e-6f) gain_to = 0;
                float behind = clamp01(-m_front);                     // from behind, ears take off some of the highs
                float cut = std::min(m_cutoff, 20000 - 13000 * behind * close);
                for (auto& e : m_low) { e[0].low(cut, 0.541f); e[1].low(cut, 1.307f); }
                float step_gain = (gain_to - m_gain) / k;
                // the ball: angle between the way of the sound and each ear
                float lat = std::asin(std::clamp(m_side, -1.0f, 1.0f));
                float ear[2] = {std::acos(std::clamp(-m_side, -1.0f, 1.0f)), std::acos(std::clamp(m_side, -1.0f, 1.0f))};
                float extra = 0.0875f / 343 * RATE * (std::fabs(lat) + std::sin(std::fabs(lat)));
                float itd[2] = {lat > 0 ? extra : 0, lat < 0 ? extra : 0};
                const float w0 = 343 / 0.0875f, T = 1.0f / RATE;
                float b0[2], b1[2], a1 = (w0 * T - 1) / (w0 * T + 1);
                for (int e = 0; e < 2; ++e)
                {
                    float al = 1.05f + 0.95f * std::cos(ear[e] * 180 / 150.0f);
                    b0[e] = (al + w0 * T) / (1 + w0 * T); b1[e] = (w0 * T - al) / (1 + w0 * T);
                }
                float step_delay = std::clamp((want_delay - m_delay) * 0.02f, -6.0f, 6.0f) / k;
                for (int e = 0; e < 2; ++e) m_step[e] = (itd[e] - m_itd[e]) / k;
                if (fresh && i == 0) { m_itd[0] = itd[0]; m_itd[1] = itd[1]; m_step[0] = m_step[1] = 0; }
                for (int j = 0; j < k; ++j)
                {
                    m_gain += step_gain; m_delay += step_delay;
                    for (int e = 0; e < 2; ++e)
                    {
                        m_itd[e] += m_step[e];
                        float d = m_delay + m_itd[e]; size_t whole = static_cast<size_t>(d); float part = d - whole;
                        size_t p = at + i + j;
                        float a = line[(p - whole) & mask], b = line[(p - whole - 1) & mask];
                        m_ear[e] = a + (b - a) * part;
                    }
                    float in[2]; for (int e = 0; e < 2; ++e) in[e] = m_low[e][1].run(m_low[e][0].run(m_ear[e]));
                    float out[2];
                    for (int e = 0; e < 2; ++e)
                    {
                        out[e] = b0[e] * in[e] + b1[e] * m_x[e] - a1 * m_y[e]; m_x[e] = in[e]; m_y[e] = out[e];
                    }
                    left[i + j] += out[0] * m_gain; right[i + j] += out[1] * m_gain;
                }
                m_gain = gain_to;
                for (int e = 0; e < 2; ++e) { m_itd[e] = itd[e]; if (std::fabs(m_y[e]) < 1e-15f) m_y[e] = 0; }
                for (auto& e : m_low) for (auto& f : e) f.still();
            }
        }
        bool silent() const { return m_gain < 1e-6f; }

      private:
        static constexpr float m_most_delay = 0.5f * RATE;
        Glide m_low[2][2];                                       // two after each other for each ear
        float m_side{0}, m_front{1}, m_up{0}, m_gain{0}, m_cutoff{20000}, m_delay{8}, m_itd[2]{}, m_step[2]{}, m_ear[2]{}, m_x[2]{}, m_y[2]{};
    };

    // Everything one talker's voice goes through on its way to these ears, but for the room around them: that one all voices share (Hall).
    class Voice
    {
      public:
        Voice() : m_line(1 << 16, 0.0f) {}
        // room: what this voice adds to the sound in the listener's room gets added to it
        void run(const float* mono, const Hearing& h, const Ears& ears, float volume, float* left, float* right, float* room)
        {
            // In another room the voice makes that one ring first, and all of it comes through the door or the wall together.
            float said[FRAME]; std::copy_n(mono, FRAME, said);
            if (h.there_gain > 1e-3f || m_there_gain > 1e-3f)
            {
                if (!m_there) m_there = std::make_unique<Hall>(false);
                float in[FRAME]; const float step = (h.there_gain - m_there_gain) / FRAME;
                for (int i = 0; i < FRAME; ++i) in[i] = mono[i] * (m_there_gain += step);
                m_there_gain = h.there_gain; m_there->run(in, h.there, 0, said, nullptr);
            }
            else if (m_there) { float in[FRAME]{}; m_there->run(in, h.there, 0, said, nullptr); if (m_there->silent()) m_there.reset(); }
            for (int i = 0; i < FRAME; ++i) m_line[(m_at + i) & MASK] = said[i];
            Arrival a = h.straight, b = h.around; a.gain *= volume; b.gain *= volume;
            // The way sound takes makes no difference between the two of us here, only between the ways: nobody wants voices late.
            float first = std::min(a.gain > 1e-4f ? a.length : 1e9f, b.gain > 1e-4f ? b.length : 1e9f); if (first > 1e8f) first = 0;
            a.length = std::max(0.0f, a.length - first) + std::min(first, 0.6f) * 0; b.length = std::max(0.0f, b.length - first);
            m_straight.run(m_line, m_at, MASK, near(a, h.straight.length), ears, left, right, FRAME);
            m_around.run(m_line, m_at, MASK, near(b, h.around.length), ears, left, right, FRAME);
            echoes(h, ears, volume, left, right);
            {
                const float to = h.room_gain * volume, step = (to - m_room_gain) / FRAME;
                for (int i = 0; i < FRAME; ++i) room[i] += said[i] * (m_room_gain += step);
                m_room_gain = to;
            }
            m_at += FRAME;
            m_quiet = rms(mono, FRAME) < 1e-5f ? m_quiet + 1 : 0;
        }
        bool done() const { return m_quiet > 30 && (!m_there || m_there->silent()); }  // nothing more to be heard

      private:
        static constexpr size_t MASK = (1 << 16) - 1;
        // keeps the real nearness for the head although the time it takes is left out
        static Arrival near(Arrival a, float real) { if (real < 0.6f && a.length < real) a.length = real; else if (a.length < 0.6f) a.length = std::max(a.length, 0.6f); return a; }
        void echoes(const Hearing& h, const Ears& ears, float volume, float* left, float* right)
        {
            // keep each echo in its place as long as it lives; new ones take over a silent place
            std::array<float, 6> want{};
            std::vector<bool> taken(h.echoes.size(), false);
            for (size_t i = 0; i < m_echo.size(); ++i)
                for (size_t k = 0; k < h.echoes.size(); ++k)
                    if (!taken[k] && m_echo[i].gain > 1e-5f && std::fabs(m_echo[i].delay / RATE - h.echoes[k].delay) < 0.004f) { taken[k] = true; want[i] = h.echoes[k].gain * volume; m_echo[i].side = h.echoes[k].dir.dot(ears.right); m_echo[i].to = h.echoes[k].delay * RATE; m_echo[i].cutoff = h.echoes[k].cutoff; break; }
            for (size_t k = 0; k < h.echoes.size(); ++k)
                if (!taken[k]) for (size_t i = 0; i < m_echo.size(); ++i)
                    if (m_echo[i].gain <= 1e-5f && want[i] == 0) { m_echo[i].delay = m_echo[i].to = h.echoes[k].delay * RATE; m_echo[i].side = h.echoes[k].dir.dot(ears.right); m_echo[i].dull[0] = m_echo[i].dull[1] = 0; m_echo[i].cutoff = h.echoes[k].cutoff; want[i] = h.echoes[k].gain * volume; break; }
            for (size_t i = 0; i < m_echo.size(); ++i)
            {
                One& e = m_echo[i];
                if (e.gain <= 1e-5f && want[i] == 0) { e.gain = 0; continue; }
                float step = (want[i] - e.gain) / (FRAME * 3), turn = (e.to - e.delay) / FRAME * 0.2f;
                float l = std::sqrt(0.5f * (1 - 0.8f * e.side)), r = std::sqrt(0.5f * (1 + 0.8f * e.side));
                // Each ear gets it at its own time: the same echo at both would colour the voice, two different ones give it a side.
                const float apart = std::clamp(13.0f * e.side, -13.0f, 13.0f), soak = 1 - std::exp(-6.2831853f * e.cutoff / RATE);
                e.apart += (apart - e.apart) * 0.1f; const float far[2] = {std::max(0.0f, e.apart), std::max(0.0f, -e.apart)};
                for (int j = 0; j < FRAME; ++j)
                {
                    e.gain += step; e.delay += turn;
                    for (int k = 0; k < 2; ++k)
                    {
                        const float d = e.delay + far[k]; size_t whole = static_cast<size_t>(d); float part = d - whole;
                        float a = m_line[(m_at + j - whole) & MASK], b = m_line[(m_at + j - whole - 1) & MASK];
                        e.dull[k] += (a + (b - a) * part - e.dull[k]) * soak;    // walls take some of the highs
                    }
                    left[j] += e.dull[0] * e.gain * l; right[j] += e.dull[1] * e.gain * r;
                }
                if (e.gain < 0) e.gain = 0;
            }
        }
        struct One { float delay{0}, to{0}, gain{0}, side{0}, cutoff{9000}, apart{0}, dull[2]{}; };
        std::vector<float> m_line;
        size_t m_at{1 << 16};
        Placed m_straight, m_around;
        std::array<One, 6> m_echo{};
        std::unique_ptr<Hall> m_there; float m_there_gain{0}, m_room_gain{0};
        int m_quiet{0};
    };
}
