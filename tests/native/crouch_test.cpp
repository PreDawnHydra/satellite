// Somebody crouched plays with the keys (walk_ways.lua): knees do not fold up, stay above the ground and out of each other, ankles bend as
// ankles do, soles are on the ground, hands are neither in the body nor stuck, nothing leaps while going down and getting up.
// crouch_test <walk_poses.bin> <ways> <pak> <default> (<pak> <asset>)...
#include <cstdio>
#include <map>
#include <sstream>
#include "../../src/native/votvmp/fit.hpp"
#include "../../src/native/votvmp/fit_reference.hpp"
using namespace fit;
static Mesh load(const std::string& pak, const std::string& asset) { Pak p{pak}; return parse(p.read(asset + ".uasset"), p.read(asset + ".uexp")); }
struct Step { float dt, x, y, vx, vy, body, look; };
static float apart(V3 a, V3 b, V3 c, V3 d) { float best = 1e9f; for (int i = 0; i <= 8; ++i) { V3 p = a + (b - a) * (i / 8.f), u = d - c; float t = std::clamp(dot(p - c, u) / std::max(dot(u, u), 1e-6f), 0.f, 1.f); best = std::min(best, len(p - (c + u * t))); } return best; }
int main(int argc, char** argv)
{
    std::ifstream f(argv[1], std::ios::binary); int32_t n; f.read((char*)&n, 4); std::vector<float> all; { float x; while (f.read((char*)&x, 4)) all.push_back(x); }
    std::vector<std::pair<std::string, std::vector<Step>>> ways; { std::ifstream w(argv[2]); std::string line; while (std::getline(w, line)) if (line.rfind("way ", 0) == 0) ways.push_back({line.substr(4), {}}); else { Step s; std::istringstream(line) >> s.dt >> s.x >> s.y >> s.vx >> s.vy >> s.body >> s.look; ways.back().second.push_back(s); } }
    Mesh base = load(argv[3], argv[4]); int bad = 0;
    auto raw = [&](int pose, int bone) { const float* v = &all[size_t(pose) * n * 10 + bone * 10]; return Tr{{v[0], v[1], v[2], v[3]}, {v[4], v[5], v[6]}, v[7]}; };
    const int fr = bone_of(base, "foot_R"); auto height = [&](int pose) { Tr t = raw(pose, fr); for (int b = base.bones[fr].parent; b >= 0; b = base.bones[b].parent) t = raw(pose, b) * t; return t.p.z; };
    std::vector<int> top; for (int p = 240; p < 440; ++p) { float z = height(p); bool high = z > 18; for (int k = 1; k < 10 && high; ++k) high = z >= height(p - k) && z > height(p + k); if (high) top.push_back(p); }
    if (top.size() < 3) { printf("the recording has no steps\n"); return 2; }
    const int from = top[0]; const float period = (top[2] - top[0]) / 2.f;
    for (int a = 3; a + 1 < argc; a += 2)
    {
        Mesh m = load(argv[a], argv[a + 1]); Fit g = make(m, reference()); const Bones& B = g.bones; const Shape& S = g.shape; const V3* J = S.joint; const int count = int(m.bones.size());
        std::vector<int> of; for (auto& b : m.bones) of.push_back(bone_of(base, b.name));
        float fold = 0, fold_low = 0, knee_low = 1e9f, legs = 0, ankle = 0, sunk = 0, deep = 0, leap = 0, frozen = 1e9f, head = 0, head_low = 0; std::string where; int pictures = 0, touching = 0;
        // small = under something low; ups = crouches and gets up again all the time
        for (int kind = 0; kind < 3; ++kind) for (auto& way : ways)
        {
            const bool small = kind == 1, ups = kind == 2; Memory memory; memory.low = small; float phase = 0, time = 0; V3 hand[2], foot0[2], least[2] = {{1e9f, 0, 0}, {1e9f, 0, 0}}, most[2] = {{-1e9f, 0, 0}, {-1e9f, 0, 0}}; int k = 0;
            for (auto& s : way.second)
            {
                const float v = std::hypot(s.vx, s.vy), go = std::clamp(v / 400, 0.f, 1.f); phase = std::fmod(phase + std::min(v / 400, 1.4f) * 1.1f * S.pace, period); time += s.dt;
                // the game takes about a fifth of a second to go down
                memory.stoop = ups ? std::clamp(std::fabs(std::fmod(time, 2.f) - 1) / 0.2f - 2, 0.f, 1.f) : 1;
                std::vector<Tr> l(count); const int idle = 5 + (k / 2) % 60, r0 = from + int(phase), r1 = r0 + 1; const float r = phase - int(phase);
                for (int b = 0; b < count; ++b) if (of[b] >= 0) { Tr i = raw(idle, of[b]), p = raw(r0, of[b]), q = raw(r1, of[b]), run{toward(p.q, q.q, r), p.p + (q.p - p.p) * r, p.s}; l[b] = {toward(i.q, run.q, go), i.p + (run.p - i.p) * go, i.s}; } else l[b] = B.usual[b];
                Gait& t = memory.gait; t.on = true; t.x = s.x; t.y = s.y; t.turn = (s.body - 90) * 0.01745329f; t.scale = 0.9f; t.vx = s.vx; t.vy = s.vy; t.twist = wrap((s.look - s.body) * 0.01745329f);
                pose(g, memory, s.dt, [&](int b) { return l[b]; }, [&](int b, const Tr& x) { l[b] = x; });
                std::vector<Tr> c(count); for (int b = 0; b < count; ++b) c[b] = m.bones[b].parent < 0 ? l[b] : c[m.bones[b].parent] * l[b];
                auto at = [&](int part, V3 rest) { const Tr& x = c[B.part[part]]; return x.p + turn(x.q * inverse(B.q[part]), rest - B.p[part]); };
                V3 hip[2], knee[2], foot[2], toe[2];
                for (int i = 0; i < 2; ++i)
                {
                    const int th = i ? THIGH_L : THIGH_R, arm = i ? ARM_L : ARM_R; hip[i] = at(th, J[th]); knee[i] = at(th + 1, J[th + 1]); foot[i] = at(th + 2, J[th + 2]); toe[i] = at(th + 2, J[th + 2] + V3{0, S.toe, 0});
                    if (!std::isfinite(foot[i].x + knee[i].z)) { printf("   BROKEN\n"); return 1; }
                    const V3 h = at(arm + 2, J[arm + 2]);
                    if (k > 3) leap = std::max({leap, len(h - hand[i]) / s.dt / 100, (len(foot[i] - foot0[i]) - v * s.dt) / s.dt / 100});
                    hand[i] = h; foot0[i] = foot[i]; if (ups) continue;
                    const float bent = 180 - std::acos(std::clamp(dot(unit(hip[i] - knee[i]), unit(foot[i] - knee[i])), -1.f, 1.f)) * 57.3f; float& f = small ? fold_low : fold; if (bent > f) { f = bent; if (!small) where = way.first + " at " + std::to_string(k); }
                    knee_low = std::min(knee_low, knee[i].z - S.leg * 0.5f); const Q4 turned = c[B.part[th + 2]].q * inverse(B.q[th + 2]); const V3 shank = unit(knee[i] - foot[i]);
                    ankle = std::max(ankle, std::atan2(dot(shank, turn(turned, V3{0, 1, 0})), dot(shank, turn(turned, V3{0, 0, 1}))) * 57.3f);
                    for (float y : {S.heel, S.toe * 0.62f}) sunk = std::max(sunk, -at(th + 2, J[th + 2] + V3{0, y, -J[th + 2].z}).z);
                    const V3 q = h - at(CHEST, B.p[CHEST]); if (v > 100 && way.first == "creeping") { least[i].x = std::min(least[i].x, q.y); most[i].x = std::max(most[i].x, q.y); }
                    const V3 e = at(arm + 1, J[arm + 1]), tip = at(arm + 2, S.tip[i]); V3 p[5] = {e, (e + h) * .5f, h, (h + tip) * .5f, tip}, o; float in = 0;
                    for (int part : {PELVIS, BELLY, CHEST, THIGH_R, THIGH_L}) for (int j = 0; j < 5; ++j) { const Tr& x = c[B.part[part]]; in = std::max(in, S.outline[part].inside(turn(B.q[part] * inverse(x.q), p[j] - x.p) + (part >= THIGH_R ? J[part] : B.p[part]), S.thick[i][j], o)); }
                    ++pictures; if (in > 3) ++touching; deep = std::max(deep, in);
                }
                ++k; if (ups) continue;
                for (int i = 0; i < 4; ++i) { V3 p[2][4] = {{hip[0] * 0.4f + knee[0] * 0.6f, knee[0], foot[0], toe[0]}, {hip[1] * 0.4f + knee[1] * 0.6f, knee[1], foot[1], toe[1]}}; for (int q = 0; q < 3 && i < 3; ++q) legs = std::max(legs, S.leg - (i + q > 1 ? 4 : 0) - apart(p[0][i], p[0][i + 1], p[1][q], p[1][q + 1])); }
                float& hd = small ? head_low : head; hd = std::max(hd, at(HEAD, B.p[HEAD]).z);
            }
            if (!kind && way.first == "creeping") for (int i = 0; i < 2; ++i) frozen = std::min(frozen, most[i].x - least[i].x);
        }
        const float touch = 100.f * touching / std::max(pictures, 1);
        printf("%-24s crouched: knees bend %3.0f degrees at most (%s; under something low %3.0f) and stay %4.1f cm off the ground; ankles %2.0f; soles %.1f cm in the ground; legs %4.1f cm into each other; hands swing %2.0f cm, in the body %.1f cm at most, %.1f%% of the time; fastest limb %.1f m/s; neck at %.0f, %.0f under something low\n",
            strrchr(argv[a + 1], '/') + 1, fold, where.c_str(), fold_low, knee_low, ankle, sunk, legs, frozen, deep, touch, leap, head, head_low);
        if (fold > 138 || fold_low > 158 || knee_low < 0 || ankle > 45 || sunk > 3 || legs > 6 || frozen < 8 || touch > 3 || leap > 14 || head_low > head - 20) { printf("   FAIL\n"); bad = 1; }
    }
    return bad;
}
