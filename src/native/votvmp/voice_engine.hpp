// Voice chat between the sound devices, the network and the game. Three threads meet here: the microphone's, the
// loudspeakers' and the game's. Knows neither Windows nor Unreal; the tests run it as it is.
#pragma once
#include <atomic>
#include <deque>
#include <map>
#include <memory>
#include <mutex>

#include <opus.h>

#include "voice_dsp.hpp"

namespace votvmp::voice
{
    constexpr int LARGEST = 400;                                     // bytes in one packet
    enum Flags : uint8_t { FIRST = 1, LAST = 2 };
    enum class Mode : int { Off = 0, Push = 1, Open = 2 };            // the microphone: never, while a key is held, when somebody talks
    struct Packet { uint16_t seq{0}; uint8_t flags{0}; std::string data; };

    class Encoder
    {
      public:
        Encoder()
        {
            int e = 0; m_opus = opus_encoder_create(RATE, 1, OPUS_APPLICATION_VOIP, &e);
            if (!m_opus) return;
            opus_encoder_ctl(m_opus, OPUS_SET_BITRATE(32000)); opus_encoder_ctl(m_opus, OPUS_SET_INBAND_FEC(1)); opus_encoder_ctl(m_opus, OPUS_SET_PACKET_LOSS_PERC(8));
            opus_encoder_ctl(m_opus, OPUS_SET_COMPLEXITY(7)); opus_encoder_ctl(m_opus, OPUS_SET_SIGNAL(OPUS_SIGNAL_VOICE));
        }
        ~Encoder() { if (m_opus) opus_encoder_destroy(m_opus); }
        Encoder(const Encoder&) = delete;
        std::string run(const float* s)
        {
            unsigned char out[LARGEST]; int n = m_opus ? opus_encode_float(m_opus, s, FRAME, out, LARGEST) : 0;
            return n > 0 ? std::string(reinterpret_cast<char*>(out), static_cast<size_t>(n)) : std::string();
        }
        void fresh() { if (m_opus) opus_encoder_ctl(m_opus, OPUS_RESET_STATE); }
      private:
        OpusEncoder* m_opus{};
    };

    // Packets of one talker in, an even stream of sound out.
    class Decoder
    {
      public:
        Decoder() { int e = 0; m_opus = opus_decoder_create(RATE, 1, &e); }
        ~Decoder() { if (m_opus) opus_decoder_destroy(m_opus); }
        Decoder(const Decoder&) = delete;
        Jitter line;

        // -> is there any sound
        bool run(float* out, double now_ms)
        {
            std::fill_n(out, FRAME, 0.0f);
            Jitter::Piece p = line.pop(now_ms);
            if (!m_opus) return false;
            switch (p.kind)
            {
            case Jitter::Kind::Silence:
                if (m_gap == 0 && m_last_gain > 0) { fade(out); m_last_gain = 0; return true; }     // ends softly even if the end got lost
                return false;
            case Jitter::Kind::Lost:
                ++m_gap;
                if (p.after.empty() || !decode(p.after, out, true)) decode({}, out, false);
                if (m_gap > 1) { float g = std::max(0.0f, 1 - 0.25f * (m_gap - 1)), h = std::max(0.0f, g - 0.25f); for (int i = 0; i < FRAME; ++i) out[i] *= g + (h - g) * i / FRAME; }
                break;
            case Jitter::Kind::Two:
            {
                float b[FRAME];
                decode(p.data, out, false); decode(p.after, b, false);
                for (int i = 0; i < FRAME; ++i) { float t = static_cast<float>(i) / FRAME; out[i] = out[i] * std::cos(t * PI / 2) + b[i] * std::sin(t * PI / 2); }
                m_gap = 0; break;
            }
            case Jitter::Kind::Packet:
                if (p.first) opus_decoder_ctl(m_opus, OPUS_RESET_STATE);
                decode(p.data, out, false); m_gap = 0; break;
            }
            m_last_gain = 1;
            return true;
        }
      private:
        bool decode(const std::string& d, float* out, bool mend)
        {
            int n = opus_decode_float(m_opus, d.empty() ? nullptr : reinterpret_cast<const unsigned char*>(d.data()), static_cast<int>(d.size()), out, FRAME, mend ? 1 : 0);
            if (n < 0) { std::fill_n(out, FRAME, 0.0f); return false; }
            for (int i = n; i < FRAME; ++i) out[i] = 0;
            for (int i = 0; i < n; ++i) if (!(std::fabs(out[i]) < 4)) out[i] = 0;
            return true;
        }
        void fade(float* out) { decode({}, out, false); for (int i = 0; i < FRAME; ++i) out[i] *= std::max(0.0f, 1 - i / 240.0f); }
        OpusDecoder* m_opus{};
        int m_gap{0}; float m_last_gain{0};
    };

    class Engine
    {
      public:
        Engine() { Hall::prepare(); }
        // ---- the game's side ----
        void mode(Mode m) { m_mode = static_cast<int>(m); }
        void key(bool held) { m_key = held; }
        void boost(float v) { m_boost = std::clamp(v, 0.0f, 8.0f); }
        void sensitivity(float v) { m_sensitivity = clamp01(v); }
        void volume(float v) { m_volume = std::clamp(v, 0.0f, 4.0f); }
        void hear_myself(bool on) { m_myself = on; }
        void clean(bool on) { m_clean = on; }                        // take fans and hum out of the microphone
        void own(float v) { m_own = std::clamp(v, 0.0f, 4.0f); }      // how much of the room's answer to one's own voice is heard; 0 = none
        bool answers() const { return m_own > 0 && m_saying > 0; }      // the room is worth looking at
        void own_room(const Hearing& h) { std::lock_guard l(m_in_lock); m_own_hearing = h; }
        void late(bool microphone, float seconds) { std::atomic<float>& v = microphone ? m_mic_late : m_out_late; v = v + (std::clamp(seconds, 0.0f, 0.2f) - v) * 0.05f; }
        // from the mouth to the ears: the devices, the clean-up, and what waits in between
        float late() const { return m_mic_late + m_out_late + static_cast<float>(Clean::LATE + FRAME) / RATE; }
        void online(bool on) { m_online = on; if (!on) { std::lock_guard l(m_out_lock); m_out.clear(); } }
        bool online() const { return m_online; }
        // Outside of a session no device is open, whatever the settings; only the microphone test opens them.
        bool wants_microphone() const { return (m_online && m_mode != 0) || m_myself; }
        bool wants_speakers() const { return m_online || m_myself; }
        bool talking() const { return m_talking; }
        float level() const { return m_level; }                      // dB of the microphone just now
        float need() const { return m_need; }                        // dB it takes to open it
        void usual(float db) { std::lock_guard l(m_mic_lock); m_mic.usual(db); }
        float usual() { std::lock_guard l(m_mic_lock); return m_mic.usual(); }
        bool take(Packet& p)
        {
            std::lock_guard l(m_out_lock);
            if (m_out.empty()) return false;
            p = std::move(m_out.front()); m_out.pop_front(); return true;
        }
        void receive(int id, Packet p, double now_ms)
        {
            if (p.data.empty() || p.data.size() > LARGEST) return;
            std::lock_guard l(m_in_lock);
            auto& t = m_talkers[id]; if (!t) { if (m_talkers.size() > 64) { m_talkers.erase(id); return; } t = std::make_unique<Talker>(); }
            t->decoder.line.push(p.seq, p.flags & FIRST, p.flags & LAST, std::move(p.data), now_ms);
            t->heard_at = now_ms;
        }
        // Where a voice comes from. flat: not from any place, as among the dead.
        void place(int id, const Hearing& h, bool flat, float volume)
        {
            std::lock_guard l(m_in_lock);
            auto it = m_talkers.find(id); if (it == m_talkers.end()) return;
            it->second->hearing = h; it->second->flat = flat; it->second->volume = std::clamp(volume, 0.0f, 4.0f); it->second->placed = true;
        }
        void ears(const Ears& e) { std::lock_guard l(m_in_lock); m_ears = e; }
        void forget(int id) { std::lock_guard l(m_in_lock); m_talkers.erase(id); }
        void forget_all() { std::lock_guard l(m_in_lock); m_talkers.clear(); }
        // Who is to be heard just now or was a moment ago: for them ways are worth looking for.
        std::vector<int> active(double now_ms)
        {
            std::vector<int> v; std::lock_guard l(m_in_lock);
            for (auto& [id, t] : m_talkers) if (now_ms - t->heard_at < 1500) v.push_back(id);
            return v;
        }
        bool speaking(int id, double now_ms) { std::lock_guard l(m_in_lock); auto it = m_talkers.find(id); return it != m_talkers.end() && now_ms - it->second->heard_at < 250; }

        // ---- the microphone's thread: 20 ms at a time ----
        void captured(float* s)
        {
            bool speech;
            {
                std::lock_guard l(m_mic_lock);
                m_mic.boost = m_boost; m_mic.sensitivity = m_sensitivity; m_mic.clean = m_clean;
                speech = m_mic.run(s); m_level = m_mic.level(); m_need = m_mic.need();
            }
            if (m_myself) { std::lock_guard l(m_echo_lock); if (m_echo.size() < FRAME * 25) m_echo.insert(m_echo.end(), s, s + FRAME); }
            int mode = m_mode;
            if (mode == 1) { if (m_key) m_tail = 10; else if (m_tail > 0) --m_tail; }              // keys are let go before the last sound
            const bool online = m_online;
            bool on = online && (mode == 2 ? speech : mode == 1 && (m_key || m_tail > 0));
            answer(s, on);
            if (!online) { m_talking = false; m_before.clear(); m_started = false; m_sending = false; return; }
            // what was said just before the microphone opened belongs to it
            if (on && !m_sending) { m_encoder.fresh(); if (mode == 2) for (auto& f : m_before) emit(f.data(), f.data() == m_before.front().data(), false); m_started = mode == 2 && !m_before.empty(); }
            if (on) { emit(s, !m_started, false); m_started = true; }
            else if (m_sending) { emit(s, false, true); }
            m_talking = m_sending = on;
            if (on) m_before.clear();
            else { std::array<float, FRAME> f; std::copy_n(s, FRAME, f.begin()); m_before.push_back(f); if (m_before.size() > 3) m_before.pop_front(); }
        }
        void microphone_gone() { m_own_open = 0; m_saying = 0; m_talking = m_sending = false; m_level = -90; m_before.clear(); }

        // ---- the loudspeakers' thread: 20 ms, left and right in turn ----
        void render(float* out, double now_ms)
        {
            float left[FRAME]{}, right[FRAME]{}, mono[FRAME], room[FRAME]{};
            Ring around; Hearing own; Ears ears;
            {
                std::lock_guard l(m_in_lock);
                for (auto it = m_talkers.begin(); it != m_talkers.end();)
                {
                    Talker& t = *it->second;
                    bool any = t.decoder.run(mono, now_ms);
                    float v = t.placed ? t.volume * m_volume : 0;     // never louder than it should be, for want of a place
                    if (t.flat)
                    {
                        t.flat_gain += ((any ? v : 0) - t.flat_gain) * 0.5f;
                        for (int i = 0; i < FRAME; ++i) { left[i] += mono[i] * t.flat_gain * 0.8f; right[i] += mono[i] * t.flat_gain * 0.8f; }
                    }
                    else if (any || !t.voice.done()) { t.voice.run(mono, t.hearing, m_ears, v * LOUD, left, right, room); if (t.placed && any) m_here = t.hearing.here; }
                    if (!any && now_ms - t.heard_at > 20000) it = m_talkers.erase(it); else ++it;
                }
                around = m_here; own = m_own_hearing; ears = m_ears;
            }
            m_hall.run(room, around, 0, left, right);                    // not under the lock: the game waits for that one
            {   // One's own voice in the room. It gets here late, so the room's answer is joined where it would be by now.
                float wet[FRAME]{}; bool any;
                {
                    std::lock_guard l(m_echo_lock);
                    any = !m_myself && m_own_voice.size() >= (m_own_runs ? FRAME : FRAME * 3 / 2);
                    if (m_own_voice.size() > FRAME * 4) m_own_voice.erase(m_own_voice.begin(), m_own_voice.end() - FRAME * 3 / 2);
                    m_own_runs = any;
                    for (int i = 0; i < FRAME; ++i) if (any) { mono[i] = m_own_voice.front(); m_own_voice.pop_front(); } else mono[i] = 0;
                }
                if (any || !m_me.done()) m_me.run(mono, own, ears, m_own * m_volume * LOUD, left, right, wet);
                m_own_hall.run(wet, own.here, late(), left, right);
            }
            if (m_myself)
            {
                std::lock_guard l(m_echo_lock);
                if (m_echo_runs || m_echo.size() >= FRAME * 6)       // a little later than said: one's own voice at once is hard to judge
                {
                    m_echo_runs = m_echo.size() >= FRAME;
                    for (int i = 0; m_echo_runs && i < FRAME; ++i) { float x = m_echo.front() * m_volume; m_echo.pop_front(); left[i] += x; right[i] += x; }
                }
            }
            else if (m_echo_runs || !m_echo.empty()) { std::lock_guard l(m_echo_lock); m_echo.clear(); m_echo_runs = false; }
            for (int i = 0; i < FRAME; ++i) { out[2 * i] = soft(left[i]); out[2 * i + 1] = soft(right[i]); }
        }
        // packets lost, come too late, times of nothing to play: for the log
        std::string story()
        {
            std::string s; std::lock_guard l(m_in_lock);
            for (auto& [id, t] : m_talkers) { auto& j = t->decoder.line; s += std::to_string(id) + ": lost " + std::to_string(j.lost) + " late " + std::to_string(j.late) + " dry " + std::to_string(j.dried) + " squeezed " + std::to_string(j.squeezed) + " held " + std::to_string(j.target() * 20) + " ms; "; }
            return s;
        }

      private:
        static constexpr float LOUD = 1.6f;                          // usual talking at a metre and a half, against the game's own sounds
        struct Talker { Decoder decoder; Voice voice; Hearing hearing; bool flat{false}, placed{false}; float volume{1}, flat_gain{0}; double heard_at{0}; };
        void emit(const float* s, bool first, bool last)
        {
            Packet p; p.seq = m_seq++; p.flags = static_cast<uint8_t>((first ? FIRST : 0) | (last ? LAST : 0)); p.data = m_encoder.run(s);
            if (p.data.empty()) return;
            std::lock_guard l(m_out_lock);
            if (m_out.size() > 100) m_out.pop_front();                 // the game stands still: old words are worth nothing
            m_out.push_back(std::move(p));
        }
        // While the microphone is open for the others, the room hears it too. Softly on and off.
        void answer(const float* s, bool on)
        {
            if (on) m_saying = 75; else if (m_saying > 0) --m_saying;
            if (m_own <= 0) { m_own_open = 0; return; }
            if (!on && m_own_open <= 0) return;
            std::lock_guard l(m_echo_lock);
            for (int i = 0; i < FRAME; ++i) { m_own_open = std::clamp(m_own_open + (on ? 1.0f : -1.0f) / 480, 0.0f, 1.0f); m_own_voice.push_back(s[i] * m_own_open); }
        }
        std::atomic<float> m_own{0}, m_mic_late{0.02f}, m_out_late{0.04f}; std::atomic<int> m_saying{0}; std::atomic<bool> m_clean{true};
        std::deque<float> m_own_voice; float m_own_open{0}; bool m_own_runs{false}; Hearing m_own_hearing; Voice m_me; Hall m_own_hall, m_hall; Ring m_here;
        std::atomic<int> m_mode{0};
        std::atomic<bool> m_key{false}, m_online{false}, m_myself{false}, m_talking{false};
        std::atomic<float> m_boost{1}, m_sensitivity{0.5f}, m_volume{1}, m_level{-90}, m_need{-50};
        std::mutex m_mic_lock, m_out_lock, m_in_lock, m_echo_lock;
        Mic m_mic; Encoder m_encoder; uint16_t m_seq{0}; int m_tail{0}; bool m_started{false}, m_sending{false};
        std::deque<std::array<float, FRAME>> m_before;
        std::deque<Packet> m_out;
        std::map<int, std::unique_ptr<Talker>> m_talkers; Ears m_ears;
        std::deque<float> m_echo; bool m_echo_runs{false};
    };

    // From one rate to another, for sound devices that do not run at 48 kHz.
    class Resampler
    {
      public:
        void rates(double from, double to) { m_step = from / to; m_cut = std::min(1.0, to / from) * 0.95; m_in.assign(TAPS, 0.0f); m_at = TAPS / 2; }
        void push(const float* s, int n) { m_in.insert(m_in.end(), s, s + n); }
        // as many as there are, at most n
        int pull(float* out, int n)
        {
            int made = 0;
            while (made < n && static_cast<size_t>(m_at) + TAPS / 2 < m_in.size())
            {
                long whole = static_cast<long>(m_at); double part = m_at - whole, sum = 0, weight = 0;
                for (int k = -TAPS / 2 + 1; k <= TAPS / 2; ++k)
                {
                    double x = k - part, w = std::fabs(x) < 1e-9 ? m_cut : std::sin(PI * x * m_cut) / (PI * x);
                    w *= 0.5 + 0.5 * std::cos(2 * PI * x / (TAPS + 1)); sum += w * m_in[static_cast<size_t>(whole + k)]; weight += w;
                }
                out[made++] = static_cast<float>(sum / weight); m_at += m_step;
            }
            long done = static_cast<long>(m_at) - TAPS;
            if (done > 4096) { m_in.erase(m_in.begin(), m_in.begin() + done); m_at -= done; }
            return made;
        }
      private:
        static constexpr int TAPS = 32;
        std::vector<float> m_in; double m_step{1}, m_cut{1}, m_at{0};
    };
}
