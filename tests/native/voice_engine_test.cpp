// The whole way of a voice without the game: microphone, codec, a bad line, ears.
#define main voice_test_main
#include "voice_test.cpp"
#undef main
#include "../../src/native/votvmp/voice_engine.hpp"
#include <thread>

// how much of a is in b, whatever the delay (up to 400 ms) and the loudness: envelopes compared, 10 ms steps
static float alike(const std::vector<float>& a, const std::vector<float>& b, int* delay = nullptr)
{
    auto env = [](const std::vector<float>& s) { std::vector<float> e; for (size_t i = 0; i + 480 <= s.size(); i += 480) e.push_back(rms(&s[i], 480)); return e; };
    auto x = env(a), y = env(b); float best = -1;
    for (int d = 0; d < 60; ++d)
    {
        double sx = 0, sy = 0, xx = 0, yy = 0, xy = 0; int n = 0;
        for (size_t i = 0; i < x.size() && i + d < y.size(); ++i) { sx += x[i]; sy += y[i + d]; xx += x[i] * x[i]; yy += y[i + d] * y[i + d]; xy += x[i] * y[i + d]; ++n; }
        if (n < 50) continue;
        double c = (xy - sx * sy / n) / std::sqrt((xx - sx * sx / n) * (yy - sy * sy / n) + 1e-12); if (c > best) { best = float(c); if (delay) *delay = d * 10; }
    }
    return best;
}
static Hearing near_by() { Hearing h; h.straight = {{1, 0, 0}, 0.75f, 20000, 2}; return h; }

struct Result { std::vector<float> said, heard; int packets = 0; size_t bytes = 0; double worst_bend = 0; };
static Result talk(Engine& me, Engine& you, double seconds, double loss, double jitter, int seed, bool flat = false, float noise = 0.0005f)
{
    Result r; Speech sp; std::mt19937 g(seed); std::uniform_real_distribution<double> u(0, 1); std::normal_distribution<float> gauss;
    std::vector<std::pair<double, Packet>> way;
    for (int f = 0; f < seconds * 50; ++f)
    {
        double now = 1000 + f * 20; float in[FRAME], out[2 * FRAME];
        bool pause = f % 200 > 150; sp.make(in, FRAME, pause ? 0 : 0.12f); for (float& x : in) x += gauss(g) * noise;
        r.said.insert(r.said.end(), in, in + FRAME);
        me.captured(in);
        Packet p; while (me.take(p)) { ++r.packets; r.bytes += p.data.size(); if (u(g) >= loss) way.push_back({now + 30 + u(g) * jitter, p}); }
        std::sort(way.begin(), way.end(), [](auto& a, auto& b) { return a.first < b.first; });
        while (!way.empty() && way.front().first <= now) { you.receive(2, way.front().second, now); way.erase(way.begin()); }
        you.place(2, near_by(), flat, 1); you.render(out, now);
        for (int i = 0; i < FRAME; ++i) r.heard.push_back(out[2 * i]);
    }
    return r;
}

#ifndef TOOL                                                         // voice_speech.cpp uses what is above
int main(int n, char**)
{
    chatty = n > 1;
    const bool quick = getenv("QUICK");                               // under the checkers: the same, but less of it
    { Engine a, b; a.mode(Mode::Open); a.online(true); b.online(true); int late; Result r = talk(a, b, 20, 0, 5, 1); float c = alike(r.said, r.heard, &late);
      CHECK("open microphone, good line", c > 0.9f, "likeness %.2f, %d ms later, %.1f kbit/s while talking", c, late, r.bytes * 8.0 / (r.packets * 0.02) / 1000);
      CHECK("not late", late <= 130, "%d ms", late);
      CHECK("pauses are not sent", r.packets < 20 * 50 * 0.93, "%d of 1000", r.packets); }
    for (int seed = 1; seed <= (quick ? 1 : 5); ++seed) { Engine a, b; a.mode(Mode::Open); a.online(true); b.online(true); Result r = talk(a, b, 20, 0.08, 60, seed); float c = alike(r.said, r.heard); CHECK("open microphone, bad line", c > 0.8f, "likeness %.2f; %s", c, b.story().c_str()); }
    { Engine a, b; a.mode(Mode::Open); a.online(true); b.online(true); Result r = talk(a, b, 10, 0, 5, 1, true); CHECK("without a place", alike(r.said, r.heard) > 0.9f, "%.2f", alike(r.said, r.heard)); }
    { Engine a, b; a.mode(Mode::Off); a.online(true); b.online(true); a.key(true); Result r = talk(a, b, 3, 0, 5, 1); CHECK("off sends nothing", r.packets == 0 && !a.wants_microphone(), "%d packets", r.packets); }
    { Engine a, b; a.mode(Mode::Push); a.online(true); b.online(true); Result r = talk(a, b, 3, 0, 5, 1); CHECK("push to talk, key up: nothing", r.packets == 0, "%d", r.packets); a.key(true); r = talk(a, b, 3, 0, 5, 1); CHECK("key down: everything", r.packets == 150, "%d", r.packets); a.key(false); r = talk(a, b, 3, 0, 5, 1); CHECK("let go: a short rest", r.packets > 5 && r.packets < 15, "%d", r.packets); }
    { Engine a, b; a.mode(Mode::Open); a.online(false); Result r = talk(a, b, 3, 0, 5, 1); CHECK("alone: nothing leaves", r.packets == 0 && !a.wants_microphone(), "%d", r.packets); }
    { Engine a; a.hear_myself(true); a.mode(Mode::Off); std::vector<float> said, heard; Speech sp; for (int f = 0; f < 300; ++f) { float in[FRAME], out[2 * FRAME]; sp.make(in, FRAME, 0.1f); said.insert(said.end(), in, in + FRAME); a.captured(in); a.render(out, f * 20); for (int i = 0; i < FRAME; ++i) heard.push_back(out[2 * i]); } Packet p; CHECK("hearing oneself", alike(said, heard) > 0.9f && !a.take(p), "%.2f", alike(said, heard)); }
    { // one's own voice in the room: quieter than it was said, only while the microphone is open for the others
      auto own = [](Mode mode, bool key, float much, float coupling, float* after, float* level, bool* shut) {
          Engine e; e.online(true); e.mode(mode); e.key(key); e.own(much); Hearing h; h.straight.gain = h.around.gain = 0; h.room_gain = 0.3f; h.here = Ring::even(0.8f); e.own_room(h);
          Speech sp; std::mt19937 g(5); std::normal_distribution<float> n; double during = 0, later = 0, said = 0; std::deque<float> air(FRAME * 2, 0.0f); int open = 0;
          for (int f = 0; f < 900; ++f)
          {
              float in[FRAME], out[2 * FRAME]; sp.make(in, FRAME, f >= 50 && f < 400 ? 0.12f : 0);
              for (int i = 0; i < FRAME; ++i) { in[i] += n(g) * 0.0003f + air.front() * coupling; air.pop_front(); }
              e.captured(in); Packet p; while (e.take(p)) {} e.render(out, f * 20);
              for (int i = 0; i < FRAME; ++i) air.push_back(out[2 * i]);
              float o = rms(out, 2 * FRAME); if (f > 100 && f < 400) { during += o * o; said += std::pow(rms(in, FRAME), 2); } if (f > 650) { later += o * o; open += e.talking(); }
          }
          *after = db(float(std::sqrt(later / 249))); *level = db(float(std::sqrt(during / 299))); *shut = open == 0; };
      float after, level; bool shut;
      own(Mode::Open, false, 0, 0, &after, &level, &shut); CHECK("own echo off: silence", level < -120, "%.1f dB", level);
      own(Mode::Open, false, 0.7f, 0, &after, &level, &shut); CHECK("own echo: soft, and it ends", level > -50 && level < -26 && after < -90 && shut, "%.1f dB while talking, %.1f dB after", level, after);
      own(Mode::Push, false, 0.7f, 0, &after, &level, &shut); CHECK("own echo: not while the key is up", level < -120, "%.1f dB", level);
      own(Mode::Push, true, 0.7f, 0, &after, &level, &shut); CHECK("own echo: while the key is held", level > -50, "%.1f dB", level);
      for (float c : {0.1f, 0.2f, 0.35f, 0.5f}) { own(Mode::Open, false, 2.4f, c, &after, &level, &shut); CHECK("own echo over loudspeakers does not howl", after < -60 && shut && level < -10, "microphone %.0f dB from the loudspeakers: %.1f dB while talking, %.1f dB after, %s", db(c), level, after, shut ? "shut" : "stays open"); } }
    { // hosting with nobody there: the room answers, also to a quiet microphone. Without a session: nothing, however loud the own echo is set
      for (float loud : {0.12f, 0.02f, 0.006f}) { Engine e; e.mode(Mode::Open); e.own(1.2f); e.online(true); CHECK("session: devices wanted", e.wants_microphone() && e.wants_speakers(), "-");
        Hearing h; h.straight.gain = h.around.gain = 0; h.room_gain = 0.3f; h.here = Ring::even(0.5f); e.own_room(h); Speech sp; std::mt19937 g(5); std::normal_distribution<float> n; double sum = 0, after = 0; int packets = 0; bool shown = false; Packet p;
        for (int f = 0; f < 800; ++f) { float in[FRAME], out[2 * FRAME]; sp.make(in, FRAME, loud); for (float& x : in) x += n(g) * 0.0002f; if (f == 500) { e.online(false); while (e.take(p)) {} } e.captured(in); e.render(out, f * 20); double r = std::pow(rms(out, 2 * FRAME), 2); if (f > 300 && f < 500) sum += r; if (f >= 650) { after += r; shown |= e.talking(); } }
        float level = db(float(std::sqrt(sum / 199))), rest = db(float(std::sqrt(after / 150))); CHECK("session: own echo is heard", level > -45 && level < -22, "microphone %.0f dB: %.1f dB", db(loud), level);
        while (e.take(p)) ++packets; CHECK("left: silence, no sign, nothing packed", rest < -100 && !shown && packets == 0, "%.1f dB, sign %d, %d packets", rest, shown, packets); CHECK("left: no devices", !e.wants_microphone() && !e.wants_speakers(), "-"); }
      Engine e; e.mode(Mode::Open); e.own(2.4f); CHECK("alone: no devices", !e.wants_microphone() && !e.wants_speakers(), "-"); }
    { // a talker nobody has given a place to yet is not heard at full loudness
      Engine a, b; a.mode(Mode::Open); a.online(true); float most = 0; Speech sp; for (int f = 0; f < 100; ++f) { float in[FRAME], out[2 * FRAME]; sp.make(in, FRAME, 0.2f); a.captured(in); Packet p; while (a.take(p)) b.receive(3, p, f * 20); b.render(out, f * 20); for (float x : out) most = std::max(most, std::fabs(x)); } CHECK("no place, no sound", most < 0.001f, "%.3f", most); }
    { // rubbish from the network
      Engine b; std::mt19937 g(4); bool fine = true; for (int i = 0; i < (quick ? 4000 : 20000); ++i) { Packet p; p.seq = uint16_t(g() % 3 ? i : g()); p.flags = uint8_t(g()); p.data.resize(g() % 600); for (char& c : p.data) c = char(g()); int id = g() % 100; b.receive(id, p, i * 5); b.place(id, near_by(), g() % 2, 1); if (i % 4 == 0) { float out[2 * FRAME]; b.render(out, i * 5); for (float x : out) fine &= std::isfinite(x) && std::fabs(x) <= 1; } }
      CHECK("rubbish from the network", fine, "sound stays within bounds"); }
    { // eight at once, on three threads as in the game
      Engine e; e.online(true); e.mode(Mode::Open); std::atomic<bool> stop{false}; std::vector<Packet> some; { Engine a; a.online(true); a.mode(Mode::Open); Speech sp; for (int f = 0; f < 200; ++f) { float in[FRAME]; sp.make(in, FRAME, 0.2f); a.captured(in); Packet p; while (a.take(p)) some.push_back(p); } }
      std::thread mic([&] { Speech sp; while (!stop) { float in[FRAME]; sp.make(in, FRAME, 0.2f); e.captured(in); } }); double worst = 0; std::atomic<long> frames{0}; auto t0 = std::chrono::steady_clock::now();
      std::thread spk([&] { while (!stop) { float out[2 * FRAME]; auto s = std::chrono::steady_clock::now(); e.render(out, frames * 20); worst = std::max(worst, std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - s).count()); ++frames; } });
      for (size_t k = 0; std::chrono::steady_clock::now() - t0 < std::chrono::seconds(2); ++k) { for (int id = 2; id < 9; ++id) { Packet p = some[k % some.size()]; p.seq = uint16_t(k); e.receive(id, p, frames * 20); e.place(id, near_by(), false, 1); } e.active(0); e.speaking(3, 0); Packet p; while (e.take(p)) {} if (k % 500 == 0) e.forget(int(k / 500 % 7) + 2); std::this_thread::sleep_for(std::chrono::microseconds(200)); }
      stop = true; mic.join(); spk.join(); CHECK("three threads at once", frames > (quick ? 100 : 200), "%ld times 20 ms played in 2 s, the longest took %.1f ms", frames.load(), worst)   /* the checkers slow it down many times: real time is enough there */; }
    for (double from : {44100.0, 96000.0, 16000.0})
    { Resampler r; r.rates(from, 48000); std::vector<float> out; double ph = 0; float buf[441]; for (int k = 0; k < 200; ++k) { for (float& x : buf) { x = 0.5f * float(std::sin(2 * PI * ph)); ph = std::fmod(ph + 1000 / from, 1.0); } r.push(buf, 441); float o[960]; int m; while ((m = r.pull(o, 960)) > 0) out.insert(out.end(), o, o + m); }
      // what is left when the 1 kHz tone is taken out
      double s = 0, c = 0, e = 0; size_t a = 2000, z = a + (out.size() - 4000) / 48 * 48; for (size_t i = a; i < z; ++i) { s += out[i] * std::sin(2 * PI * i / 48.0); c += out[i] * std::cos(2 * PI * i / 48.0); e += out[i] * out[i]; } double nn = double(z - a), tone = 2 * (s * s + c * c) / nn; double rest = 10 * std::log10(std::max(1e-12, (e - tone) / e));
      CHECK("other rates", rest < -50 && std::fabs(out.size() - 200 * 441 * 48000.0 / from) < 100, "%.0f Hz: rest %.0f dB, %zu samples", from, rest, out.size()); }
    printf("%d checks, %d failed\n", checks, bad);
    return bad ? 1 : 0;
}
#endif
