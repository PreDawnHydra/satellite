// Made-up speech as a file. voice_speech make <file> <seconds> <seed> <channels> | voice_speech compare <said, mono> <heard, stereo>
#define TOOL
#include "voice_engine_test.cpp"
static std::vector<float> load(const char* f, int channels) { std::vector<float> v; FILE* p = fopen(f, "rb"); if (!p) return v; float s[2]; while (fread(s, 4, channels, p) == size_t(channels)) v.push_back(channels == 2 ? (s[0] + s[1]) / 2 : s[0]); fclose(p); return v; }
int main(int n, char** v)
{
    if (n > 5 && std::string(v[1]) == "make")
    {
        Speech sp; sp.rng.seed(atoi(v[4])); FILE* p = fopen(v[2], "wb"); std::mt19937 g(atoi(v[4])); std::normal_distribution<float> gauss;
        for (int f = 0; f < atof(v[3]) * 50; ++f) { float s[FRAME]; int k = (f + 37 * atoi(v[4])) % 170; sp.make(s, FRAME, k > 120 ? 0 : 0.15f); for (float x : s) { x += gauss(g) * 0.0004f; for (int c = 0; c < atoi(v[5]); ++c) fwrite(&x, 4, 1, p); } }
        fclose(p); return 0;
    }
    if (n > 3 && std::string(v[1]) == "compare")
    {
        // what was heard may start seconds later than what was said: the best fit over all starts
        auto a = load(v[2], 1), b = load(v[3], 2); int step = 480; float best = -1; int where = 0;
        std::vector<float> x, y; for (size_t i = 0; i + step <= a.size(); i += step) x.push_back(rms(&a[i], step)); for (size_t i = 0; i + step <= b.size(); i += step) y.push_back(rms(&b[i], step));
        int window = std::min<int>(300, y.size() / 2); int from = (int(y.size()) - window) / 2;
        for (int s = 0; s + window <= int(x.size()); ++s) { double sx = 0, sy = 0, xx = 0, yy = 0, xy = 0; for (int i = 0; i < window; ++i) { double p = x[s + i], q = y[from + i]; sx += p; sy += q; xx += p * p; yy += q * q; xy += p * q; } double c = (xy - sx * sy / window) / std::sqrt((xx - sx * sx / window) * (yy - sy * sy / window) + 1e-12); if (c > best) best = float(c), where = s; }
        // holes: 10 ms of nothing in the middle of sound
        int holes = 0; for (size_t i = 2; i + 2 < y.size(); ++i) if (y[i] < 1e-5f && y[i - 1] > 0.01f && y[i + 1] > 0.01f) ++holes;
        printf("likeness %.2f at %.2f s, loudness %.1f dB, holes %d, %.1f s\n", best, where * 0.01, db(rms(b.data(), int(b.size()))), holes, b.size() / 48000.0); return best > 0.8f ? 0 : 1;
    }
    return 2;
}
