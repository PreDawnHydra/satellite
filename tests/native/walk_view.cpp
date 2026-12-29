// Draws a character through one whole turn of a movement, picture by picture, and writes down what its legs do, for looking at walking without the game.
// walk_view <poses> <ways> <pak> <default> <pak> <asset> <way name> <first picture> <every nth> <how many> <out.ppm> [raw]
// STOOP=1: crouched. Each column is one moment: above from the side (it faces right), below from the front. The line is the ground.
#include <cstdio>
#include <cstdlib>
#include <sstream>
#include "../../src/native/votvmp/fit.hpp"
#include "../../src/native/votvmp/fit_reference.hpp"
using namespace fit;
static Mesh load(const std::string& pak, const std::string& asset) { Pak p{pak}; return parse(p.read(asset + ".uasset"), p.read(asset + ".uexp")); }
struct Step { float dt, x, y, vx, vy, body, look; };
int main(int argc, char** argv)
{
    std::ifstream f(argv[1], std::ios::binary); int32_t n; f.read((char*)&n, 4); std::vector<float> all; { float x; while (f.read((char*)&x, 4)) all.push_back(x); }
    std::vector<Step> steps; { std::ifstream w(argv[2]); std::string line; bool in = false; while (std::getline(w, line)) if (line.rfind("way ", 0) == 0) in = line.substr(4) == argv[7]; else if (in) { Step s; std::istringstream(line) >> s.dt >> s.x >> s.y >> s.vx >> s.vy >> s.body >> s.look; steps.push_back(s); } }
    Mesh base = load(argv[3], argv[4]), m = load(argv[5], argv[6]); const bool rawly = argc > 12; Fit g = make(m, reference()); const Bones& B = g.bones; const int count = int(m.bones.size());
    std::vector<int> of; for (auto& b : m.bones) of.push_back(bone_of(base, b.name));
    auto raw = [&](int pose, int bone) { const float* v = &all[size_t(pose) * n * 10 + bone * 10]; return Tr{{v[0], v[1], v[2], v[3]}, {v[4], v[5], v[6]}, v[7]}; };
    const int fr = bone_of(base, "foot_R"); auto whole = [&](int pose, int bone) { Tr t = raw(pose, bone); for (int b = base.bones[bone].parent; b >= 0; b = base.bones[b].parent) t = raw(pose, b) * t; return t; };
    std::vector<int> top; for (int p = 240; p < 440; ++p) { float z = whole(p, fr).p.z; bool high = z > 18; for (int k = 1; k < 10 && high; ++k) high = z >= whole(p - k, fr).p.z && z > whole(p + k, fr).p.z; if (high) top.push_back(p); }
    const int from = top[0]; const float period = (top[2] - top[0]) / 2.f; if (!rawly) printf("one turn takes %.1f pictures of 1/60 s\n", period);
    const int first = atoi(argv[8]), every = atoi(argv[9]), many = atoi(argv[10]), W = 190, H = 230; std::vector<unsigned char> im(size_t(W) * many * H * 2 * 3, 235);
    auto dot_at = [&](int col, int row, float x, float z, unsigned char r, unsigned char gg, unsigned char b) { int px = int(col * W + W / 2 + x), py = int(row * H + H - 22 - z); if (px < col * W || px >= (col + 1) * W || py < row * H || py >= (row + 1) * H) return; auto* q = &im[(size_t(py) * W * many + px) * 3]; q[0] = r; q[1] = gg; q[2] = b; };
    Memory memory; memory.stoop = getenv("STOOP") ? float(atof(getenv("STOOP"))) : 0; memory.low = getenv("LOW") ? float(atof(getenv("LOW"))) : 0; float phase = 0; int k = 0;
    for (auto& s : steps)
    {
        const float v = std::hypot(s.vx, s.vy), go = std::clamp(v / 400, 0.f, 1.f); phase = std::fmod(phase + std::min(v / 400, 1.4f) * 1.1f * g.shape.pace, period);
        std::vector<Tr> l(count); const int idle = 5 + (k / 2) % 60, r0 = from + int(phase), r1 = r0 + 1; const float r = phase - int(phase);
        for (int b = 0; b < count; ++b) if (of[b] >= 0) { Tr i = raw(idle, of[b]), p = raw(r0, of[b]), q = raw(r1, of[b]), run{toward(p.q, q.q, r), p.p + (q.p - p.p) * r, p.s}; l[b] = {toward(i.q, run.q, go), i.p + (run.p - i.p) * go, i.s}; } else l[b] = B.usual[b];
        if (!rawly) { Gait& t = memory.gait; t.on = true; t.x = s.x; t.y = s.y; t.turn = (s.body - 90) * 0.01745329f; t.scale = 0.9f; t.vx = s.vx; t.vy = s.vy; t.twist = wrap((s.look - s.body) * 0.01745329f); pose(g, memory, s.dt, [&](int b) { return l[b]; }, [&](int b, const Tr& x) { l[b] = x; }); }
        const int at = k - first; ++k; if (at < 0 || at % every || at / every >= many) continue; const int col = at / every;
        std::vector<Tr> c(count), D(count); for (int b = 0; b < count; ++b) { c[b] = m.bones[b].parent < 0 ? l[b] : c[m.bones[b].parent] * l[b]; const Tr rest{m.bones[b].q, m.bones[b].p, m.bones[b].s}; D[b] = c[b] * under(rest, Tr{}); }
        std::vector<std::pair<float, std::pair<V3, int>>> pts; for (size_t q = 0; q < m.at.size(); q += std::max<size_t>(1, m.at.size() / 60000)) { V3 o; float w = 0; int best = 0, bw = 0; for (int j = 0; j < m.per; ++j) if (int u = m.weight[q * m.per + j]) { const Tr& t = D[m.bone[q * m.per + j]]; o = o + (t.p + turn(t.q, m.at[q] * t.s)) * float(u); w += u; if (u > bw) { bw = u; best = m.bone[q * m.per + j]; } } pts.push_back({0, {o * (1 / w), part_of(m, best)}}); }
        for (int row = 0; row < 2; ++row)
        {
            for (int x = -W / 2; x < W / 2; ++x) dot_at(col, row, float(x), 0, 120, 120, 120);
            for (auto& p : pts) p.first = row ? p.second.first.y : -p.second.first.x; std::sort(pts.begin(), pts.end(), [](auto& a, auto& b) { return a.first < b.first; });
            for (auto& p : pts) { const V3 q = p.second.first; const int part = p.second.second; unsigned char R = 150, G = 160, Bl = 175; if (part == THIGH_R || part == SHIN_R) R = 220, G = 90, Bl = 70; if (part == FOOT_R) R = 150, G = 20, Bl = 20; if (part == THIGH_L || part == SHIN_L) R = 80, G = 120, Bl = 220; if (part == FOOT_L) R = 20, G = 30, Bl = 140; if (part == ARM_R || part == FOREARM_R || part == HAND_R) R = 235, G = 170, Bl = 120; if (part == ARM_L || part == FOREARM_L || part == HAND_L) R = 150, G = 200, Bl = 235;
                for (int dx = 0; dx < 2; ++dx) for (int dz = 0; dz < 2; ++dz) dot_at(col, row, (row ? q.x : q.y) + dx, q.z + dz, R, G, Bl); }
        }
        auto pt = [&](int part, V3 rest) { const Tr& x = c[B.part[part]]; return x.p + turn(x.q * inverse(B.q[part]), rest - B.p[part]); }; const V3* J = g.shape.joint;
        printf("%3d:", k - 1); for (int i = 0; i < 2; ++i) { int th = i ? THIGH_L : THIGH_R; V3 h = pt(th, J[th]), kn = pt(th + 1, J[th + 1]), a = pt(th + 2, J[th + 2]), toe = pt(th + 2, J[th + 2] + V3{0, 14, 0}); const float full = len(J[th + 1] - J[th]) + len(J[th + 2] - J[th + 1]);
            auto deg = [](V3 u, V3 w) { return std::acos(std::clamp(dot(unit(u), unit(w)), -1.f, 1.f)) * 57.3f; }; printf("  %s foot %5.1f %5.1f %5.1f leg %3.0f%% knee %3.0f ankle %4.0f pitch %4.0f", i ? "left " : "right", a.x, a.y, a.z, 100 * len(a - h) / full, 180 - deg(h - kn, a - kn), deg(kn - a, toe - a) - 90, std::asin(std::clamp((toe.z - a.z) / 14, -1.f, 1.f)) * 57.3f); } printf("\n");
    }
    FILE* o = fopen(argv[11], "wb"); fprintf(o, "P6\n%d %d\n255\n", W * many, H * 2); fwrite(im.data(), 1, im.size(), o); fclose(o);
}
