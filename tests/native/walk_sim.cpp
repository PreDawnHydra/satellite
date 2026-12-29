// Plays the game's own recorded walking on a character while somebody plays with the keys (walk_ways.lua), and measures what comes out:
// legs going through each other, legs stretched out, ankles and feet turned otherwise than the game turns them, steps told at another
// time than the sole comes down, feet sliding, jerks, knees pointing elsewhere than toes, twist. Run by tests/native/run.sh.
// walk_sim <walk_poses.bin> <ways> <pak> <default> (<pak> <asset>)...    VERBOSE=1: every way of every model; TRACE="way": each picture of the first model
#include <array>
#include <cstdio>
#include <cstdlib>
#include <map>
#include <sstream>
#include "../../src/native/votvmp/fit.hpp"
#include "../../src/native/votvmp/fit_reference.hpp"
using namespace fit;
static Mesh load(const std::string& pak, const std::string& asset) { Pak p{pak}; return parse(p.read(asset + ".uasset"), p.read(asset + ".uexp")); }
struct Step { float dt, x, y, vx, vy, body, look; };
struct Way { std::string name; std::vector<Step> steps; };
static float apart(V3 a, V3 b, V3 c, V3 d)          // between two straight pieces
{
    float best = 1e9f; for (int i = 0; i <= 8; ++i) { V3 p = a + (b - a) * (i / 8.f), u = d - c; float t = std::clamp(dot(p - c, u) / std::max(dot(u, u), 1e-6f), 0.f, 1.f); best = std::min(best, len(p - (c + u * t))); } return best;
}
int main(int argc, char** argv)
{
    std::ifstream f(argv[1], std::ios::binary); int32_t n; f.read((char*)&n, 4); std::vector<float> all; { float x; while (f.read((char*)&x, 4)) all.push_back(x); }
    std::vector<Way> ways; { std::ifstream w(argv[2]); std::string line; while (std::getline(w, line)) if (line.rfind("way ", 0) == 0) ways.push_back({line.substr(4), {}}); else { Step s; std::istringstream(line) >> s.dt >> s.x >> s.y >> s.vx >> s.vy >> s.body >> s.look; ways.back().steps.push_back(s); } }
    Mesh base = load(argv[3], argv[4]); const int fr = bone_of(base, "foot_R");
    auto raw = [&](int pose, int bone) { const float* v = &all[size_t(pose) * n * 10 + bone * 10]; return Tr{{v[0], v[1], v[2], v[3]}, {v[4], v[5], v[6]}, v[7]}; };
    auto whole = [&](int pose, int bone) { Tr t = raw(pose, bone); for (int b = base.bones[bone].parent; b >= 0; b = base.bones[b].parent) t = raw(pose, b) * t; return t; };
    // the first model is the one the recording was made with: with any other, its poses would land on the wrong bones
    if (int(base.bones.size()) != n) { printf("the first model has %zu bones, the recording %d: give the game's own character first\n", base.bones.size(), n); return 2; }
    // one turn of the running movement: from one highest place of the right foot to the next
    std::vector<int> top; for (int p = 240; p < 440; ++p) { float z = whole(p, fr).p.z; bool high = z > 18; for (int k = 1; k < 10 && high; ++k) high = z >= whole(p - k, fr).p.z && z > whole(p + k, fr).p.z; if (high) top.push_back(p); }
    if (top.size() < 3) { printf("the recording has no steps\n"); return 2; }
    const int from = top[0], turn_long = top[2] - top[0]; const float period = turn_long / 2.f; int bad = 0;
    for (int a = 3; a + 1 < argc; a += 2)
    {
        // "asset@1.5" = the same model with feet that much longer
        std::string asset = argv[a + 1]; float feet = 1; if (auto k = asset.find('@'); k != std::string::npos) feet = std::stof(asset.substr(k + 1)), asset.resize(k);
        Mesh m = load(argv[a], asset); if (feet != 1) for (size_t k = 0; k < m.at.size(); ++k) { int big = 0, w = 0; for (int j = 0; j < m.per; ++j) if (m.weight[k * m.per + j] > w) { w = m.weight[k * m.per + j]; big = m.bone[k * m.per + j]; } if (int q = part_of(m, big); q == FOOT_R || q == FOOT_L) m.at[k].y *= feet; }
        Fit g = make(m, reference()); const Bones& B = g.bones; int count = int(m.bones.size()); std::vector<int> of; for (auto& b : m.bones) of.push_back(bone_of(base, b.name));
        // how thick a leg is: thigh above the knee, knee, calf, ankle, and the foot
        float thick[4] = {}; { std::vector<float> d[4]; const V3* J = g.shape.joint; for (size_t k = 0; k < m.at.size(); ++k) { int top_bone = 0, w = 0; for (int j = 0; j < m.per; ++j) if (m.weight[k * m.per + j] > w) { w = m.weight[k * m.per + j]; top_bone = m.bone[k * m.per + j]; }
              int part = part_of(m, top_bone); V3 p = m.at[k]; auto add = [&](int i, V3 q) { d[i].push_back(std::hypot(p.x - q.x, p.y - q.y)); };
              if (part == THIGH_R && p.z < J[THIGH_R].z * 0.45f + J[SHIN_R].z * 0.55f) add(0, J[THIGH_R] + (J[SHIN_R] - J[THIGH_R]) * ((J[THIGH_R].z - p.z) / (J[THIGH_R].z - J[SHIN_R].z)));
              if (part == SHIN_R) add(p.z > J[SHIN_R].z * 0.5f + J[FOOT_R].z * 0.5f ? 1 : 2, J[SHIN_R] + (J[FOOT_R] - J[SHIN_R]) * std::clamp((J[SHIN_R].z - p.z) / (J[SHIN_R].z - J[FOOT_R].z), 0.f, 1.f)); }
          for (int i = 0; i < 3; ++i) thick[i] = d[i].size() > 6 ? at_share(d[i], 0.5f) : 5; thick[3] = 4; }
        // the sole itself: the lowest points of each foot, to see when it really comes down
        std::vector<std::pair<int, V3>> soles[2]; float ground = 1e9f; { std::vector<std::pair<int, V3>> all_of[2]; for (size_t k = 0; k < m.at.size(); ++k) { int top_bone = 0, w = 0; for (int j = 0; j < m.per; ++j) if (m.weight[k * m.per + j] > w) { w = m.weight[k * m.per + j]; top_bone = m.bone[k * m.per + j]; }
              int part = part_of(m, top_bone); if (part == FOOT_R || part == FOOT_L) { all_of[part == FOOT_L].push_back({top_bone, m.at[k]}); ground = std::min(ground, m.at[k].z); } }
          for (int i = 0; i < 2; ++i) for (auto& q : all_of[i]) if (q.second.z < ground + 2.5f) soles[i].push_back(q); }
        float far_all = 0, bent_all = 0; std::string far_way, bent_way; float steady = 0; std::vector<float> sunk, sunk_o; std::vector<float> late; int silent = 0, extra = 0;
        constexpr int ODD = 9; std::vector<float> odd_steady[ODD], odd_mash[ODD]; float odd_worst[ODD] = {}; std::string odd_way[ODD]; float worst_in = 0, slid_all = 0, gone_all = 0; long in_all = 0, all_steps = 0; float jerk_hand = 0, jerk_foot = 0; std::string worst_way;
        for (auto& way : ways)
        {
            Memory memory, plain; float phase = 0, reach = 0; std::vector<float> bents; bool up[2] = {}; float came[2] = {-9, -9}, told[2] = {-9, -9}, now_t = 0; int landings = -1; float in = 0, slid = 0, gone = 0, twist = 0, knock = 0; int inside = 0, crossed = 0; V3 was[4], vel[4], before[2], bent_at[2]; float slow = 0; std::vector<float> hands, feet_acc; bool down[2] = {}; V3 stood[2]; int k = 0;
            for (auto& s : way.steps)
            {
                const float v = std::hypot(s.vx, s.vy), go = std::clamp(v / 400, 0.f, 1.f); phase = std::fmod(phase + std::min(v / 400, 1.4f) * 1.1f * g.shape.pace, period);      // walk_pace
                std::vector<Tr> l(count); const int idle = 5 + (k / 2) % 60, r0 = from + int(phase), r1 = r0 + 1; const float r = phase - int(phase);
                for (int b = 0; b < count; ++b)
                    if (of[b] >= 0) { Tr i = raw(idle, of[b]), p = raw(r0, of[b]), q = raw(r1, of[b]), run{toward(p.q, q.q, r), p.p + (q.p - p.p) * r, p.s}; l[b] = {toward(i.q, run.q, go), i.p + (run.p - i.p) * go, i.s}; }
                    else l[b] = B.usual[b];
                Gait& t = memory.gait; t.on = true; t.x = s.x; t.y = s.y; t.turn = (s.body - 90) * 0.01745329f; t.scale = 0.9f; t.vx = s.vx; t.vy = s.vy; t.twist = wrap((s.look - s.body) * 0.01745329f);
                std::vector<Tr> o = l; plain.gait.on = false; pose(g, plain, s.dt, [&](int b) { return o[b]; }, [&](int b, const Tr& x) { o[b] = x; });      // the game's own, only fitted
                pose(g, memory, s.dt, [&](int b) { return l[b]; }, [&](int b, const Tr& x) { l[b] = x; });
                std::vector<Tr> c(count); for (int b = 0; b < count; ++b) c[b] = m.bones[b].parent < 0 ? l[b] : c[m.bones[b].parent] * l[b];
                auto at = [&](int part, V3 rest) { const Tr& x = c[B.part[part]]; return x.p + turn(x.q * inverse(B.q[part]), rest - B.p[part]); };
                const V3* J = g.shape.joint; V3 hip[2], knee[2], foot[2], toe[2]; for (int i = 0; i < 2; ++i) { int th = i ? THIGH_L : THIGH_R; hip[i] = at(th, J[th]); knee[i] = at(th + 1, J[th + 1]); foot[i] = at(th + 2, J[th + 2]); toe[i] = at(th + 2, J[th + 2] + V3{0, 13, -3}); }
                now_t += s.dt; std::vector<Tr> co_(count); for (int b = 0; b < count; ++b) co_[b] = m.bones[b].parent < 0 ? o[b] : co_[m.bones[b].parent] * o[b];
                auto at_o = [&](int part, V3 rest) { const Tr& x = co_[B.part[part]]; return x.p + turn(x.q * inverse(B.q[part]), rest - B.p[part]); };
                for (int i = 0; i < 2; ++i)
                {
                    const int th = i ? THIGH_L : THIGH_R; reach = std::max(reach, len(foot[i] - hip[i]) / (len(J[th + 1] - J[th]) + len(J[th + 2] - J[th + 1])));
                    auto ankle = [](V3 kn, V3 fo, V3 to) { return std::acos(std::clamp(dot(unit(kn - fo), unit(to - fo)), -1.f, 1.f)) * 57.3f; };
                    if (std::fabs(wrap((s.look - s.body) * 0.01745329f)) < 0.1f && v > 300 && std::cos(std::atan2(s.vy, s.vx) - s.body * 0.01745329f) > 0.97f && t.ahead > 0.97f) bents.push_back(std::fabs(ankle(knee[i], foot[i], toe[i]) - ankle(at_o(th + 1, J[th + 1]), at_o(th + 2, J[th + 2]), at_o(th + 2, J[th + 2] + V3{0, 13, -3}))));
                    float z = 1e9f, zo = 1e9f; for (auto& q : soles[i]) zo = std::min(zo, at_o(th + 2, q.second).z - ground); for (auto& q : soles[i]) z = std::min(z, at(th + 2, q.second).z); z -= ground;
                    if (v > 300) { sunk.push_back(-z); sunk_o.push_back(-zo); }
                    if (getenv("SOLE") && way.name == getenv("SOLE") && k < 240) printf("%s%d %s %5.1f (%5.1f)%s", i ? " | " : "\n", i ? 0 : k, i ? "left" : "right", z, zo, t.landings != landings && t.side == i ? " TOLD" : "");
                    if (z > 3.5f) up[i] = true; else if (up[i] && z < 2.3f) { up[i] = false; came[i] = now_t; if (v > 100) { if (now_t - told[i] < 0.12f) { late.push_back(told[i] - now_t); told[i] = -9; came[i] = -9; } } else came[i] = -9; }
                    if (came[i] > 0 && now_t - came[i] > 0.12f) { ++silent; came[i] = -9; } if (told[i] > 0 && now_t - told[i] > 0.12f) { ++extra; told[i] = -9; }
                }
                if (landings >= 0 && t.landings != landings && v > 100) { int i = t.side; if (came[i] > 0) { late.push_back(now_t - came[i]); came[i] = -9; } else told[i] = now_t; } landings = t.landings;
                // how far one leg is inside the other: lower half of the thighs, shins, feet
                V3 mid[2] = {hip[0] * 0.4f + knee[0] * 0.6f, hip[1] * 0.4f + knee[1] * 0.6f}, calf[2] = {knee[0] * 0.5f + foot[0] * 0.5f, knee[1] * 0.5f + foot[1] * 0.5f}; float deep = 0;
                struct Piece { V3 a, b; float r; }; Piece legs[2][4]; for (int i = 0; i < 2; ++i) { legs[i][0] = {mid[i], knee[i], thick[0]}; legs[i][1] = {knee[i], calf[i], thick[1]}; legs[i][2] = {calf[i], foot[i], thick[2]}; legs[i][3] = {foot[i], toe[i], thick[3]}; }
                for (auto& p : legs[0]) for (auto& q : legs[1]) deep = std::max(deep, p.r + q.r - apart(p.a, p.b, q.a, q.b));
                in = std::max(in, deep); if (deep > 1.5f) ++inside; if (foot[0].x > foot[1].x) ++crossed;
                for (int i = 0; i < 2; ++i) { V3 front = toe[i] - foot[i], bend = knee[i] - (hip[i] + foot[i]) * 0.5f; front.z = bend.z = 0; if (len(bend) > 4) knock = std::max(knock, std::acos(std::clamp(dot(unit(front), unit(bend)), -1.f, 1.f)) * 57.3f); }
                // a leg sticking out, against the most that steady walking does: how far the foot is from under its hip, how far out to its own side or
                // over to the other, how far the feet are apart, how fast a foot goes past the body, and how far from under the hip it stays when nobody walks
                if (now_t > 0.5f) for (int i = 0; i < 2; ++i)
                {
                    const float full = len(J[SHIN_R] - J[THIGH_R]) + len(J[FOOT_R] - J[SHIN_R]), side = (i ? 1 : -1) * (foot[i].x - hip[i].x); slow = v < 60 ? slow + s.dt / 2 : 0; const bool mash = way.name[0] == 'm';
                    const float is[ODD] = {std::hypot(foot[i].x - hip[i].x, foot[i].y - hip[i].y), side, -side, std::hypot(foot[0].x - foot[1].x, foot[0].y - foot[1].y), len(foot[i] - before[i]) / s.dt / 10, slow > 0.15f ? std::hypot(foot[i].x - hip[i].x, foot[i].y - hip[i].y) : 0, side + std::max(0.f, foot[i].z - J[FOOT_R].z), len(knee[i] - bent_at[i]) / s.dt / 10, (i ? 1 : -1) * (knee[i].x - hip[i].x)};
                    for (int q = 0; q < ODD; ++q) { const float x = 100 * is[q] / full; (mash ? odd_mash : odd_steady)[q].push_back(x); if (mash && x > odd_worst[q]) { odd_worst[q] = x; odd_way[q] = way.name + " at " + std::to_string(k) + (i ? " left" : " right"); } }
                }
                before[0] = foot[0]; before[1] = foot[1]; bent_at[0] = knee[0]; bent_at[1] = knee[1];
                twist = std::max(twist, std::fabs(t.twist) * 57.3f);
                float co = std::cos(t.turn), si = std::sin(t.turn); auto world = [&](V3 p) { return V3{s.x + (p.x * co - p.y * si) * 0.9f, s.y + (p.x * si + p.y * co) * 0.9f, p.z * 0.9f}; };
                for (int i = 0; i < 2; ++i) { V3 w = world(foot[i]); bool low = foot[i].z < J[FOOT_R].z + 1.5f; if (low && down[i]) { slid += std::hypot(w.x - stood[i].x, w.y - stood[i].y); gone += std::max(v * s.dt, 0.f); } down[i] = low; stood[i] = w; }
                V3 now[4] = {at(HAND_R, J[HAND_R]), at(HAND_L, J[HAND_L]), foot[0], foot[1]}; for (int i = 0; i < 4; ++i) { V3 u = (now[i] - was[i]) * (1 / s.dt); if (k > 3) (i < 2 ? hands : feet_acc).push_back(len(u - vel[i]) / s.dt / 100); vel[i] = u; was[i] = now[i]; }
                if (const char* tr = getenv("TRACE"); tr && way.name == tr && a == (getenv("MODEL") ? 3 + 2 * atoi(getenv("MODEL")) : 3)) printf("%4d v %4.0f %4.0f body %4.0f look %4.0f | right %5.1f %5.1f %5.1f left %5.1f %5.1f %5.1f | knees %5.1f %5.1f / %5.1f %5.1f | in %4.1f t %.2f %.2f tight %d go %.2f way %.2f ahead %.2f\n", k, s.vx, s.vy, s.body, s.look, foot[0].x, foot[0].y, foot[0].z, foot[1].x, foot[1].y, foot[1].z, knee[0].x, knee[0].y, knee[1].x, knee[1].y, deep, t.foot[0].t, t.foot[1].t, t.tight, t.go, t.way, t.ahead);
                ++k;
            }
            const float jh = at_share(hands, 0.98f), jf = at_share(feet_acc, 0.98f); jerk_hand = std::max(jerk_hand, jh); jerk_foot = std::max(jerk_foot, jf); if (in > worst_in) { worst_in = in; worst_way = way.name; } if (reach > far_all) { far_all = reach; far_way = way.name; } if (!bents.empty()) if (float b = at_share(bents, 0.98f); b > bent_all) { bent_all = b; bent_way = way.name; } if (way.name == "ahead" || way.name == "right" || way.name == "left") steady = std::max(steady, 100 * slid / std::max(gone, 1.f)); in_all += inside; all_steps += k; slid_all += slid; gone_all += gone;
            if (getenv("VERBOSE")) printf("   %-28s so far %d steps, %d silent, %d without a step\n", way.name.c_str(), int(late.size()), silent, extra);
            if (getenv("VERBOSE")) printf("   %-28s legs inside each other: worst %4.1f cm, %3.0f%% of the time; crossed %3.0f%%; feet slide %3.0f%%; hands jerk %4.0f, feet %4.0f m/s2; knees off by %3.0f; twist %3.0f\n", way.name.c_str(), in, 100.f * inside / k, 100.f * crossed / k, gone > 10 ? 100 * slid / gone : 0, jh, jf, knock, twist);
        }
        if (!odd_mash[0].empty())
        {
            printf("%s\n", strrchr(argv[a + 1], '/') + 1); static const char* const what[ODD] = {"from under the hip", "out to the side", "over to the other side", "feet apart", "speed past the body", "from the hip, standing", "out and up", "speed of the knee", "knee out to the side"};
            for (int q = 0; q < ODD; ++q) printf("   %-24s steady %4.0f | hammering 99%% %4.0f  99.9%% %4.0f  most %4.0f (%s)\n", what[q], at_share(odd_steady[q], 1), at_share(odd_mash[q], 0.99f), at_share(odd_mash[q], 0.999f), odd_worst[q], odd_way[q].c_str());
            printf("%-24s legs inside each other: worst %4.1f cm (%s), %4.1f%% of the time\n", "", worst_in, worst_way.c_str(), 100.f * in_all / all_steps);
            // no leg goes further out than in steady walking, nothing leaps (before 0.4.6 feet did 380 to 650 and knees 390 to 720), no leg through the other
            static const float over[ODD] = {4, 4, 4, 6, 105, 42, 5, 110, 4}; bool fine = worst_in < 8 && 100.f * in_all / all_steps < 3;
            for (int q = 0; q < ODD; ++q) if (odd_worst[q] > (q == 5 ? 0 : at_share(odd_steady[q], 1)) + over[q]) { printf("   FAIL %s\n", what[q]); fine = false; } if (!fine) { printf("   FAIL\n"); bad = 1; }
            continue;
        }
        const float share = 100.f * in_all / all_steps, slide = 100 * slid_all / std::max(gone_all, 1.f);
        printf("%-24s legs inside each other: worst %4.1f cm (%s), %4.1f%% of the time; feet slide %2.0f%%, going one way %2.0f%%; hands jerk %3.0f, feet %3.0f m/s2\n", strrchr(argv[a + 1], '/') + 1, worst_in, worst_way.c_str(), share, slide, steady, jerk_hand, jerk_foot);
        const float steps_n = float(late.size() + silent + extra), first = late.empty() ? 9 : at_share(late, 0.05f), half = late.empty() ? 9 : at_share(late, 0.5f), last = late.empty() ? 9 : at_share(late, 0.95f), missed = 100 * (silent + extra) / std::max(steps_n, 1.f);
        printf("%-24s legs reach %3.0f%% (%s); ankles bent %2.0f degrees otherwise than in the game (%s); %d steps told %3.0f to %3.0f, mostly %3.0f ms after the sole is down, %d without a sound, %d sounds without a step; soles in the ground %.1f cm at most (game %.1f)\n", "", far_all * 100, far_way.c_str(), bent_all, bent_way.c_str(), int(late.size()), first * 1000, last * 1000, half * 1000, silent, extra, at_share(sunk, 0.99f), at_share(sunk_o, 0.99f));
        // ankles: the game sinks its toes 7 to 12 cm into the ground, which nobody here does: the longer the foot, the more its ankle differs
        // sliding: the game's own walk slides nearly half of the way, and it is not to be worse than that
        if (worst_in > 5.5f || share > 3 || steady > 48 || far_all > 0.995f || bent_all > 26 + at_share(sunk_o, 0.99f) || first < -0.09f || last > 0.051f || std::fabs(half) > 0.034f || missed > 12 || at_share(sunk, 0.99f) > 2.5f) { printf("   FAIL\n"); bad = 1; }
    }
    return bad;
}
