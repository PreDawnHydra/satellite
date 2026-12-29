// fit_tool reference <pak> <asset>                      the numbers of the game's own character for src/native/votvmp/fit_reference.hpp
// fit_tool check <poses file> <pak> <default> (<pak> <asset>)...       poses recorded in the game (VotVMPFit_Record) on each model: how deep the
//                                                       arms are in the body before and after, and where the feet end up
#include <cstdio>
#include "../../src/native/votvmp/fit.hpp"
#ifndef NO_REF
#include "../../src/native/votvmp/fit_reference.hpp"
#define HAVE_REF 1
#endif
using namespace fit;
static Mesh load(const char* pak, const std::string& n) { Pak p(std::string{pak}); return parse(p.read(n + ".uasset"), p.read(n + ".uexp")); }
int main(int argc, char** argv)
{
    std::string what = argc > 1 ? argv[1] : "";
    if (what == "reference")
    {
        Shape s = measure(load(argv[2], argv[3]));
        printf("// Made by tests/native/fit_tool.cpp: where the limbs of the game's own character bend, measured from its surface.\n#pragma once\n#include \"fit.hpp\"\nnamespace fit\n{\n    inline Shape reference()\n    {\n        Shape s; s.arms = %d; s.legs = %d; s.depth = %.2ff; s.heel = %.2ff; s.toe = %.2ff; s.leg = %.2ff; s.reach = %.2ff;\n        static const V3 j[PARTS] = {", s.arms, s.legs, s.depth, s.heel, s.toe, s.leg, s.reach);
        for (auto& j : s.joint) printf("{%.2ff, %.2ff, %.2ff}, ", j.x, j.y, j.z);
        printf("};\n        for (int i = 0; i < PARTS; ++i) s.joint[i] = j[i];\n        return s;\n    }\n}\n"); return 0;
    }
#ifdef HAVE_REF
    if (what == "try") { try { make(load(argv[2], argv[3]), reference()); return 0; } catch (const std::exception& e) { printf("%s\n", e.what()); return 3; } }
    if (what == "check")
    {
        // file: bones per pose, then for each pose 10 floats per bone (turn, place, size), as the joints of the default model
        std::ifstream f(argv[2], std::ios::binary); int32_t n; f.read((char*)&n, 4); std::vector<float> all; float x; while (f.read((char*)&x, 4)) all.push_back(x); int poses = int(all.size() / (10 * n));
        Mesh base = load(argv[3], argv[4]); int bad = 0;
        for (int a = 5; a + 1 < argc; a += 2)
        {
            Mesh m = load(argv[a], argv[a + 1]); Fit g = make(m, reference()); const Shape& s = g.shape;
            printf("%-24s arms %d legs %d  shoulder %.1f %.1f %.1f shift %.1f  elbow y %.1f  hip x %.1f knee x %.1f ankle x %.1f  thick %.1f %.1f %.1f %.1f %.1f\n", strrchr(argv[a + 1], '/') + 1, g.arms, g.legs, s.joint[ARM_R].x, s.joint[ARM_R].y, s.joint[ARM_R].z, g.shift[0].y, s.joint[FOREARM_R].y, s.joint[THIGH_R].x, s.joint[SHIN_R].x, s.joint[FOOT_R].x, s.thick[0][0], s.thick[0][1], s.thick[0][2], s.thick[0][3], s.thick[0][4]);
            std::vector<int> from; for (auto& b : m.bones) from.push_back(bone_of(base, b.name)); int count = int(m.bones.size());
            float before = 0, after = 0, sum0 = 0, sum1 = 0, slip = 0, jerk = 0; V3 hand[2], raw[2]; Memory memory;
            for (int p = 0; p < poses; ++p)
            {
                std::vector<Tr> l(count); for (int b = 0; b < count; ++b) if (from[b] >= 0) { const float* v = &all[size_t(p) * n * 10 + from[b] * 10]; l[b] = {{v[0], v[1], v[2], v[3]}, {v[4], v[5], v[6]}, v[7]}; }
                float d0 = 0, d1 = 0; auto get = [&](int b) { return l[b]; }; auto set = [&](int b, const Tr& t) { l[b] = t; };
                std::vector<Tr> r(count); for (int b = 0; b < count; ++b) r[b] = m.bones[b].parent < 0 ? l[b] : r[m.bones[b].parent] * l[b];
                pose(g, memory, 1 / 60.f, get, set, &d0);
                // what is left: the same measure on the finished pose, worked out from the joints themselves
                std::vector<Tr> c(count); for (int b = 0; b < count; ++b) c[b] = m.bones[b].parent < 0 ? l[b] : c[m.bones[b].parent] * l[b];
                for (int side = 0; side < 2; ++side)
                {
                    int arm = side ? ARM_L : ARM_R; auto pt = [&](int part, V3 rest) { const Tr& t = c[g.bones.part[part]]; return t.p + turn(t.q * inverse(g.bones.q[part]), rest - g.bones.p[part]); };
                    V3 e = pt(arm + 1, s.joint[arm + 1]), w = pt(arm + 2, s.joint[arm + 2]), t = pt(arm + 2, s.tip[side]); V3 q[5] = {e, (e + w) * .5f, w, (w + t) * .5f, t}, o;
                    for (int part : {PELVIS, BELLY, CHEST, THIGH_R, THIGH_L}) for (int i = 0; i < 5; ++i) { const Tr& t2 = c[g.bones.part[part]]; d1 = std::max(d1, s.outline[part].inside(turn(g.bones.q[part] * inverse(t2.q), q[i] - t2.p) + g.bones.p[part], s.thick[side][i], o)); }
                }
                for (int foot : {FOOT_R, FOOT_L}) { const Tr &now = c[g.bones.part[foot]], &was = r[g.bones.part[foot]]; Q4 t = now.q * inverse(g.bones.q[foot]);
                    // the ankle itself, not the joint the model hangs on; only while the game has the foot down
                    float d = std::fabs(now.p.z + turn(t, s.joint[foot] - g.bones.p[foot]).z - s.joint[foot].z - (was.p.z - g.bones.p[foot].z)); if (was.p.z > g.bones.p[foot].z + 3 || was.p.z < g.bones.p[foot].z - 5) d = std::isfinite(d) ? 0 : d; if (!std::isfinite(d)) { printf("   BROKEN pose %d\n", p); return 1; } slip = std::max(slip, d); }
                // how much more a hand jumps from one frame to the next than it does in the game's own movement
                for (int h = 0; h < 2; ++h) { V3 a = c[g.bones.part[h ? HAND_L : HAND_R]].p, b = r[g.bones.part[h ? HAND_L : HAND_R]].p; if (p) jerk = std::max(jerk, len(a - hand[h]) - len(b - raw[h])); hand[h] = a; raw[h] = b; }
                before = std::max(before, d0); after = std::max(after, d1); sum0 += d0; sum1 += d1;
            }
            printf("   %d poses: arms inside the body before: worst %.1f average %.1f cm; after: worst %.1f average %.1f cm; feet off by at most %.1f, extra jump of a hand %.1f\n", poses, before, sum0 / poses, after, sum1 / poses, slip, jerk);
            if (after > 2.5f || sum1 > 0.3f * poses || slip > 1 || jerk > 2.5f) { printf("   FAIL\n"); bad = 1; }
        }
        return bad;
    }
#endif
    return 2;
}
