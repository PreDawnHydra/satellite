// Fans, hum and talking: numbers for voice_clean.hpp and for when the microphone opens. voice_noise [words.raw]: real words instead of made-up ones; WRITE=1 writes what comes out.
#define TOOL
#include "voice_engine_test.cpp"
// A PC fan: broad noise that falls with the pitch, the tone of the blades with its overtones, mains hum, all slowly breathing.
struct Fan
{
    std::mt19937 g; std::normal_distribution<float> n; float loud, tone; Biquad low, low2; double t = 0; float breath = 0; float ramp = 1;
    Fan(int seed, float loud_db, float hz, float tone_) : g(seed), loud(from_db(loud_db)), tone(tone_), m_hz(hz) { low.low(400, 0.6f); low2.low(3500, 0.6f); }
    float m_hz;
    void add(float* s) { for (int i = 0; i < FRAME; ++i) { t += 1.0 / RATE; float w = n(g); if (i == 0) breath += (n(g) * 1.5f - breath) * 0.05f; float v = low.run(w) * 4 + low2.run(w) * 0.8f; for (int k = 1; k < 5; ++k) v += tone * std::sin(2 * PI * m_hz * k * t) / k; v += 0.5f * tone * float(std::sin(2 * PI * 50 * t)); s[i] += v * loud * from_db(breath * 2) * ramp; } }
};
struct Words { std::vector<float> w; size_t at = 0; Speech sp; int f = 0; void add(float* s, float loud) { if (w.empty()) { float x[FRAME]; sp.make(x, FRAME, f % 170 > 120 ? 0 : loud); ++f; for (int i = 0; i < FRAME; ++i) s[i] += x[i]; } else for (int i = 0; i < FRAME; ++i) { s[i] += w[at] * loud / 0.15f; at = (at + 1) % w.size(); } } };
int main(int n, char** v)
{
    std::vector<float> words; if (n > 1) if (FILE* p = fopen(v[1], "rb")) { float x; while (fread(&x, 4, 1, p) == 1) words.push_back(x); fclose(p); }
    for (float loud : {-60.f, -50.f, -40.f, -32.f}) for (int kind = 0; kind < 3; ++kind)
    {
        Fan fan(kind + 1, loud - (kind == 1 ? 6 : 0), kind == 1 ? 220 : 110, kind == 0 ? 0.05f : kind == 1 ? 1.0f : 0.2f); Mic m; float s[FRAME]; int on = 0, early = 0; float most = -200, needed = 0; double e = 0, r = 0; float level = 0;
        for (int f = 0; f < 1500; ++f) { std::fill_n(s, FRAME, 0.f); fan.add(s); float q = rms(s, FRAME); bool o = m.run(s); if (o) (f < 100 ? early : on)++; if (f > 100) { most = std::max(most, m.level() - m.need()); e += std::pow(rms(s, FRAME), 2); r += q * q; } level = db(q); needed = m.need(); }
        printf("fan %d at %.0f dB: open %d of the first 100, %d of 1400; nearest %.1f dB to opening (needs %.1f); left %.1f dB\n", kind, level, early, on, most, needed, 10 * std::log10(e / r));
        // talking over it: does it open for each word, and how much closer to the clean words is what comes out
        for (float talk : {0.12f, 0.03f})
        {
            Fan f2(kind + 5, loud - (kind == 1 ? 6 : 0), kind == 1 ? 220 : 110, kind == 0 ? 0.05f : kind == 1 ? 1.0f : 0.2f); Mic a; Words w; w.w = words; std::vector<float> clean, got, was; int open = 0, voiced = 0, quiet = 0, wrong = 0; int since = 0;
            for (int f = 0; f < 1600; ++f) { float c[FRAME]{}, x[FRAME]; if (f > 100) w.add(c, talk); std::copy_n(c, FRAME, x); f2.add(x); std::vector<float> y(x, x + FRAME); bool o = a.run(x); if (f <= 300) continue; float l = rms(c, FRAME); if (l > talk * 0.25f) { ++voiced; open += o; since = 0; } else if (++since > 40) { ++quiet; wrong += o; } clean.insert(clean.end(), c, c + FRAME); got.insert(got.end(), x, x + FRAME); was.insert(was.end(), y.begin(), y.end()); }
            // the clean-up alone, against the words without the fan
            Fan f3(kind + 5, loud - (kind == 1 ? 6 : 0), kind == 1 ? 220 : 110, kind == 0 ? 0.05f : kind == 1 ? 1.0f : 0.2f); Clean cl; Words w3; w3.w = words; clean.assign(Clean::LATE, 0); was = clean; got.clear(); double pause = 0, before = 0;
            Biquad h[4]; for (auto& x : h) x.high(85);
            for (int f = 0; f < 1600; ++f) { float c[FRAME]{}, x[FRAME]; if (f > 100) w3.add(c, talk); bool still = rms(c, FRAME) < 1e-4f; std::copy_n(c, FRAME, x); f3.add(x); for (int i = 0; i < FRAME; ++i) { c[i] = h[1].run(h[0].run(c[i])); x[i] = h[3].run(h[2].run(x[i])); } clean.insert(clean.end(), c, c + FRAME); was.insert(was.end(), x, x + FRAME); if (still && f > 300) before += std::pow(rms(x, FRAME), 2); cl.run(x, FRAME); if (still && f > 300) pause += std::pow(rms(x, FRAME), 2); got.insert(got.end(), x, x + FRAME); }
            auto snr = [&](std::vector<float>& z) { double a = 0, b = 0; for (size_t i = 300 * FRAME; i < got.size(); ++i) { a += clean[i] * clean[i]; b += std::pow(z[i] - clean[i], 2); } return 10 * std::log10(a / b); };
            printf("     talking %.0f dB: open in %d of %d frames with words, %d of %d without; words over noise %.1f -> %.1f dB, pauses %.1f dB quieter\n", db(talk) , open, voiced, wrong, quiet, snr(was), snr(got), 10 * std::log10(before / (pause + 1e-12)));
            if (getenv("WRITE")) { char name[99]; snprintf(name, 99, "build/voice/real/fan%d_%d_%d", kind, int(-loud), int(-db(talk))); for (auto* z : {&was, &got}) { std::string nm = std::string(name) + (z == &was ? "_in.raw" : "_out.raw"); FILE* p = fopen(nm.c_str(), "wb"); fwrite(z->data(), 4, z->size(), p); fclose(p); } }
        }
    }
}
