// Fitting the game's movements to the shape of a character. Every model hangs on the same joints as the game's own
// character, wherever its shoulders, hips and hands really are, and is moved exactly like that one: arms sit too far
// back, hands go through wide hips. Here the real limbs are measured from the model's surface, compared with those of the
// game's character, and each pose is worked out anew: arms start where this model's shoulders are, legs reach for the same
// steps with their own length and width, and hands and forearms are kept out of the body. Nothing has to be set up in a pack.
// Plain C++ without the engine. The model stands along +z, faces +y, its right hand is at -x (centimetres).
#pragma once
#include "skinmesh.hpp"
#include "gait.hpp"

namespace fit
{
    using namespace skinmesh;
    enum Part { PELVIS, BELLY, CHEST, NECK, HEAD, ARM_R, FOREARM_R, HAND_R, ARM_L, FOREARM_L, HAND_L, THIGH_R, SHIN_R, FOOT_R, THIGH_L, SHIN_L, FOOT_L, PARTS };
    inline const char* NAMES[PARTS] = {"pelvis", "belly", "chest", "neck", "head", "upperarm_R", "forearm_R", "hand_R", "upperarm_L", "forearm_L", "hand_L", "thigh_R", "lowerLeg_R", "foot_R", "thigh_L", "lowerLeg_L", "foot_L"};

    // The outline of a part of the body around its upright middle line: how far the surface reaches, by height and direction.
    struct Outline
    {
        static constexpr int H = 24, A = 16; static constexpr float STEP = 4;
        float bottom = 0; int rows = 0; float cx[H] = {}, cy[H] = {}, r[H][A] = {};
        // How deep p with a margin around it is inside, and the way out.
        float inside(V3 p, float margin, V3& out) const
        {
            float h = (p.z - bottom) / STEP - 0.5f; if (!rows || h < -0.5f || h > rows - 0.5f) return 0;
            int a = std::clamp(int(std::floor(h)), 0, rows - 1), b = std::min(a + 1, rows - 1); float t = std::clamp(h - a, 0.f, 1.f);
            float x = p.x - (cx[a] + (cx[b] - cx[a]) * t), y = p.y - (cy[a] + (cy[b] - cy[a]) * t), d = std::sqrt(x * x + y * y);
            float g = (std::atan2(y, x) / 6.2831853f + 1) * A; int i = int(g); float u = g - i; i %= A; int j = (i + 1) % A;
            auto row = [&](int k) { return r[k][i] + (r[k][j] - r[k][i]) * u; };
            float reach = row(a) + (row(b) - row(a)) * t; if (reach <= 0) return 0;
            out = d > 0.1f ? V3{x / d, y / d, 0} : V3{p.x < 0 ? -1.f : 1.f, 0, 0};
            return std::max(0.f, reach + margin - d);
        }
    };
    struct Shape
    {
        bool arms = false, legs = false;
        V3 joint[PARTS];                         // where the limbs really bend, in the resting pose
        float depth = 0;                         // front-to-back middle of the waist
        float thick[2][5] = {};                  // arm: elbow, half way, wrist, palm, fingers: from its middle line to the surface
        V3 tip[2];                               // end of the fingers
        Outline outline[PARTS];                  // pelvis, belly, chest, thighs
        float leg = 13;                          // how far apart the middles of two legs are when they touch, from the knees down
        float under = 10;                        // how far below the hip joint a seat is, when sitting: as thick as the back of the thigh
        float heel = -6, toe = 20, inner = 4, wide = 5;      // what stands on the ground of a foot, from its ankle: how far back, ahead, to the other foot and to the outside
        float reach = 95;                        // from hip to ankle along the leg
        // Its own walk, against that of the game's character: how long its steps are and how quickly they follow. Long legs and long feet
        // go further with each step, so they need fewer; thick ones swing less far.
        float stride = 1, pace = 1;
    };

    inline int part_of(const Mesh& m, int b) { for (; b >= 0; b = m.bones[b].parent) for (int i = 0; i < PARTS; ++i) if (m.bones[b].name == NAMES[i]) return i; return -1; }
    inline int bone_of(const Mesh& m, const std::string& name) { for (size_t i = 0; i < m.bones.size(); ++i) if (m.bones[i].name == name) return int(i); return -1; }
    inline float at_share(std::vector<float>& v, float share) { size_t k = std::min(v.size() - 1, size_t(share * v.size())); std::nth_element(v.begin(), v.begin() + k, v.end()); return v[k]; }
    inline float middle(std::vector<float>& v) { float a = at_share(v, 0.04f); return (a + at_share(v, 0.96f)) / 2; }

    inline Shape measure(const Mesh& m)
    {
        Shape s; int bone[PARTS]; for (int i = 0; i < PARTS; ++i) { bone[i] = bone_of(m, NAMES[i]); if (bone[i] < 0) throw Damaged("another set of joints"); s.joint[i] = m.bones[bone[i]].p; }
        std::vector<int8_t> of; for (size_t b = 0; b < m.bones.size(); ++b) of.push_back(int8_t(part_of(m, int(b))));
        std::vector<int8_t> main(m.at.size(), -1);                              // the part that moves each point most
        for (size_t k = 0; k < m.at.size(); ++k)
        {
            int w[PARTS] = {}, best = 0; for (int j = 0; j < m.per; ++j) { int p = of[m.bone[k * m.per + j]]; if (p >= 0) w[p] += m.weight[k * m.per + j]; }
            for (int p = 0; p < PARTS; ++p) if (w[p] > best) { best = w[p]; main[k] = int8_t(p); }
        }
        std::vector<float> a, b, c;
        // the middle of the surface of these parts in a slice across the axis
        auto slice = [&](std::initializer_list<int> parts, int axis, float where, float half, V3& out) {
            a.clear(); b.clear(); c.clear();
            for (size_t k = 0; k < m.at.size(); ++k)
            {
                const V3& p = m.at[k]; if (std::fabs((axis ? p.z : p.x) - where) > half) continue;
                for (int q : parts) if (main[k] == q) { a.push_back(p.x); b.push_back(p.y); c.push_back(p.z); break; }
            }
            if (a.size() < 6) return false;
            out = {axis ? middle(a) : where, middle(b), axis ? where : middle(c)}; return true;
        };
        // The middle of the waist. The chest is no measure: it carries backpacks behind and other things in front.
        V3 v; s.arms = slice({PELVIS, BELLY, CHEST}, 1, 115, 7, v); s.depth = v.y; s.legs = true;
        for (int side = 0; side < 2; ++side)
        {
            int arm = side ? ARM_L : ARM_R, thigh = side ? THIGH_L : THIGH_R; float sign = side ? 1.f : -1.f;
            V3 sh = s.joint[arm], el = s.joint[arm + 1], wr = s.joint[arm + 2], up, e, w; float l = std::fabs(el.x - sh.x);
            // points can be few and far between on simple models: look wider until there are enough
            auto wide = [&](std::initializer_list<int> parts, int axis, float where, V3& out) { for (float h : {3.f, 6.f, 10.f}) if (slice(parts, axis, where, h, out)) return true; return false; };
            if (s.arms && wide({arm}, 0, sh.x + sign * l * 0.55f, up) && wide({arm, arm + 1}, 0, el.x, e) && wide({arm + 1, arm + 2}, 0, wr.x, w))
            {
                // the shoulder is where the surface belongs to arm and chest alike; on simple models it belongs to one or the other
                float sum = 0, place = 0; int n = 0; a.clear();
                for (size_t k = 0; k < m.at.size(); ++k)
                {
                    if (main[k] == arm) a.push_back(m.at[k].x * sign);
                    int u = 0, c = 0; for (int j = 0; j < m.per; ++j) { int q = of[m.bone[k * m.per + j]]; if (q == arm) u += m.weight[k * m.per + j]; else if (q == CHEST) c += m.weight[k * m.per + j]; }
                    if (float both = u * c / 65025.f; both > 0.05f) { sum += both; place += both * m.at[k].x * sign; ++n; }
                }
                float root = n >= 12 ? place / sum : at_share(a, 0.1f), usual = std::fabs(sh.x);
                s.joint[arm] = {std::clamp(root, usual - 6, usual + 6) * sign, up.y, up.z}; s.joint[arm + 1] = {el.x, e.y, e.z}; s.joint[arm + 2] = {wr.x, w.y, w.z};
                a.clear(); for (size_t k = 0; k < m.at.size(); ++k) if (main[k] == arm + 2) a.push_back(m.at[k].x * sign);
                if (a.empty()) s.arms = false;
                else
                {
                    float end = std::min(at_share(a, 0.97f), std::fabs(wr.x) + 20); s.tip[side] = {end * sign, w.y, w.z};
                    V3 line[5] = {s.joint[arm + 1], (s.joint[arm + 1] + s.joint[arm + 2]) * 0.5f, s.joint[arm + 2], s.joint[arm + 2] * 0.5f + s.tip[side] * 0.5f, s.tip[side]};
                    for (int i = 0; i < 5; ++i)
                    {
                        a.clear(); for (float h : {3.f, 7.f}) if (a.size() < 6) for (size_t k = 0; k < m.at.size(); ++k) if ((main[k] >= arm && main[k] <= arm + 2) && std::fabs(m.at[k].x - line[i].x) < h) a.push_back(std::hypot(m.at[k].y - line[i].y, m.at[k].z - line[i].z));
                        s.thick[side][i] = a.empty() ? 3 : std::clamp(at_share(a, 0.6f), 1.f, i < 2 ? 10.f : 6.f);
                    }
                }
            }
            else s.arms = false;
            V3 hip = s.joint[thigh], kn = s.joint[thigh + 1], an = s.joint[thigh + 2], t, k, f;
            if (wide({thigh}, 1, hip.z - (hip.z - kn.z) * 0.35f, t) && wide({thigh, thigh + 1}, 1, kn.z, k) && wide({thigh + 1, thigh + 2}, 1, an.z + 7, f))
                { s.joint[thigh] = {t.x, t.y, hip.z}; s.joint[thigh + 1] = k; s.joint[thigh + 2] = {f.x, f.y, an.z}; }
            else s.legs = false;
        }
        a.clear(); for (size_t k = 0; k < m.at.size(); ++k) if ((main[k] == THIGH_R || main[k] == THIGH_L) && m.at[k].z > s.joint[THIGH_R].z - 25) a.push_back(s.joint[THIGH_R].y - m.at[k].y);
        b.clear(); for (size_t k = 0; k < m.at.size(); ++k) if (main[k] == SHIN_R) { const float t = std::clamp((s.joint[SHIN_R].z - m.at[k].z) / std::max(1.f, s.joint[SHIN_R].z - s.joint[FOOT_R].z), 0.f, 1.f); if (t < 0.6f) { const V3 q = s.joint[SHIN_R] + (s.joint[FOOT_R] - s.joint[SHIN_R]) * t; b.push_back(std::hypot(m.at[k].x - q.x, m.at[k].y - q.y)); } }
        if (b.size() > 8) s.leg = at_share(b, 0.6f) * 2 + 2;
        b.clear(); for (size_t k = 0; k < m.at.size(); ++k) if (const float z = m.at[k].z, h = s.joint[THIGH_R].z, n = s.joint[SHIN_R].z; main[k] == THIGH_R && z < h * 0.35f + n * 0.65f) { const V3 q = s.joint[THIGH_R] + (s.joint[SHIN_R] - s.joint[THIGH_R]) * ((h - z) / (h - n)); b.push_back(std::hypot(m.at[k].x - q.x, m.at[k].y - q.y)); }
        if (b.size() > 8) s.leg = std::max(s.leg, at_share(b, 0.55f) * 2 + 1); s.leg = std::clamp(s.leg, 11.f, 19.f);
        // The soles, as they are on the ground. Both feet of a model are alike.
        {
            std::vector<float> x, y; for (int side = 0; side < 2; ++side) { const int foot = side ? FOOT_L : FOOT_R; const V3 j = s.joint[foot]; for (size_t k = 0; k < m.at.size(); ++k) if (main[k] == foot && m.at[k].z < 3) { x.push_back((m.at[k].x - j.x) * (side ? 1.f : -1.f)); y.push_back(m.at[k].y - j.y); } }
            if (x.size() > 8) { s.heel = std::clamp(at_share(y, 0.03f), -16.f, -3.f); s.toe = std::clamp(at_share(y, 0.97f), 8.f, 34.f); s.inner = std::clamp(-at_share(x, 0.03f), 1.f, 12.f); s.wide = std::clamp(at_share(x, 0.97f), 1.f, 16.f); }
            s.reach = len(s.joint[SHIN_R] - s.joint[THIGH_R]) + len(s.joint[FOOT_R] - s.joint[SHIN_R]);
        }
        if (a.size() > 8) s.under = std::clamp(at_share(a, 0.93f), 6.f, 18.f);
        for (int part : {PELVIS, BELLY, CHEST, THIGH_R, THIGH_L})
        {
            Outline& o = s.outline[part]; a.clear(); for (size_t k = 0; k < m.at.size(); ++k) if (main[k] == part) a.push_back(m.at[k].z);
            if (a.size() < 12) continue;
            o.bottom = at_share(a, 0.01f); o.rows = std::clamp(int((at_share(a, 0.99f) - o.bottom) / Outline::STEP) + 1, 1, Outline::H);
            if (part == CHEST) o.rows = std::min(o.rows, std::max(1, int((148 - o.bottom) / Outline::STEP)));      // the arms come out above
            std::vector<std::vector<V3>> rows(o.rows); for (size_t k = 0; k < m.at.size(); ++k) if (main[k] == part) { int h = int((m.at[k].z - o.bottom) / Outline::STEP); if (h >= 0 && h < o.rows) rows[h].push_back(m.at[k]); }
            std::vector<bool> have(o.rows);
            for (int h = 0; h < o.rows; ++h)
            {
                if (rows[h].size() < 6) continue;
                a.clear(); b.clear(); for (auto& p : rows[h]) { a.push_back(p.x); b.push_back(p.y); } o.cx[h] = middle(a); o.cy[h] = middle(b);
                std::vector<float> dirs[Outline::A];
                for (auto& p : rows[h]) { float x = p.x - o.cx[h], y = p.y - o.cy[h]; dirs[int((std::atan2(y, x) / 6.2831853f + 1) * Outline::A + 0.5f) % Outline::A].push_back(std::hypot(x, y)); }
                for (int d = 0; d < Outline::A; ++d) if (dirs[d].size()) o.r[h][d] = at_share(dirs[d], 0.9f);
                // directions without a point lie between their neighbours
                for (int d = 0; d < Outline::A; ++d) if (dirs[d].empty()) { int i = 1, j = 1; while (i < Outline::A && dirs[(d + Outline::A - i) % Outline::A].empty()) ++i; while (j < Outline::A && dirs[(d + j) % Outline::A].empty()) ++j; float p = o.r[h][(d + Outline::A - i) % Outline::A], q = o.r[h][(d + j) % Outline::A]; o.r[h][d] = p + (q - p) * i / (i + j); }
                have[h] = true;
            }
            for (int h = 0; h < o.rows; ++h) if (!have[h]) { int i = h, j = h; while (i >= 0 && !have[i]) --i; while (j < o.rows && !have[j]) ++j; int from = i >= 0 ? i : j < o.rows ? j : -1; if (from >= 0) { o.cx[h] = o.cx[from]; o.cy[h] = o.cy[from]; std::copy(o.r[from], o.r[from] + Outline::A, o.r[h]); } }
        }
        return s;
    }

    // Fingers hang on the joints of the game's thin hand; on armour or bigger hands they would be bent around places beside
    // them and drawn out long. So their joints are looked for in the surface, too.
    struct Finger { int bone, parent; V3 rest, joint; Q4 q, align; bool hand; };        // hand: hangs on the hand itself
    struct Tr { Q4 q; V3 p; float s = 1; };
    inline Tr operator*(const Tr& a, const Tr& b) { return {a.q * b.q, a.p + turn(a.q, b.p * a.s), a.s * b.s}; }
    inline Tr under(const Tr& a, const Tr& c) { Q4 i = inverse(a.q); float s = a.s != 0 ? 1 / a.s : 1; return {i * c.q, turn(i, c.p - a.p) * s, c.s * s}; }
    struct Bones { int count = 0; std::vector<int> parent; std::vector<int> need; int part[PARTS]; Q4 q[PARTS]; V3 p[PARTS]; std::vector<Tr> usual; };     // need: parents before children; usual: each at rest, seen from its parent
    struct Fit { Bones bones; Shape shape; std::vector<Finger> fingers[2]; V3 shift[2]; bool arms = false, legs = false, plain = false; };      // plain: the same as the game's own character

    inline std::vector<Finger> find_fingers(const Mesh& m, bool left, V3 wrist_off)
    {
        std::vector<Finger> out; const char* tail = left ? "_L" : "_R"; std::vector<int> bones, ends;
        for (int f = 1; f <= 4; ++f) for (int k = 1; k <= 3; ++k)
        {
            int b = bone_of(m, "finger_" + std::to_string(f) + "_" + std::to_string(k) + tail); if (b < 0) return {};
            bones.push_back(b); if (k == 3) { int e = bone_of(m, "finger_" + std::to_string(f) + "_3" + tail + "_end"); ends.push_back(e); }
        }
        std::vector<V3> sum(bones.size()), own(bones.size()); std::vector<float> w(bones.size()), ow(bones.size()); std::vector<int> n(bones.size());
        for (size_t v = 0; v < m.at.size(); ++v) for (int j = 0; j < m.per; ++j)
        {
            int wa = m.weight[v * m.per + j]; if (!wa) continue;
            for (size_t i = 0; i < bones.size(); ++i) if (m.bone[v * m.per + j] == bones[i])
            {
                own[i] = own[i] + m.at[v] * (wa / 255.f); ow[i] += wa / 255.f;
                for (int k = 0; k < m.per; ++k) if (m.weight[v * m.per + k] && m.bone[v * m.per + k] == m.bones[bones[i]].parent)
                    if (float both = wa * m.weight[v * m.per + k] / 65025.f; both > 0.04f) { sum[i] = sum[i] + m.at[v] * both; w[i] += both; ++n[i]; }
            }
        }
        for (size_t i = 0; i < bones.size(); ++i)
        {
            const Bone& b = m.bones[bones[i]]; Finger f{bones[i], b.parent, b.p, b.p + wrist_off, b.q, {}, i % 3 == 0};
            if (n[i] >= 5) { V3 at = sum[i] * (1 / w[i]); if (len(at - f.rest) < 7) f.joint = at; }
            else if (i % 3) f.joint = f.rest + (out[i - 1].joint - out[i - 1].rest);
            out.push_back(f);
        }
        // a hand that rests half closed must not be closed by the whole movement again
        for (size_t i = 0; i < bones.size(); ++i)
        {
            V3 usual, here;
            if (i % 3 < 2) { usual = out[i + 1].rest - out[i].rest; here = out[i + 1].joint - out[i].joint; }
            else { int e = ends[i / 3]; usual = e >= 0 ? m.bones[e].p - out[i].rest : V3{}; here = ow[i] > 0.5f ? own[i] * (1 / ow[i]) - out[i].joint : usual; }
            if (len(usual) > 0.3f && len(here) > 0.3f && dot(unit(usual), unit(here)) > 0.2f) out[i].align = between(here, usual);
        }
        return out;
    }

    // ref = the game's own character, measured the same way: what is the same there needs no change here.
    inline Fit make(const Mesh& m, const Shape& ref)
    {
        Fit f; f.shape = measure(m); Bones& b = f.bones; b.count = int(m.bones.size());
        for (auto& x : m.bones) { b.parent.push_back(x.parent); const Tr t{x.q, x.p, x.s}; b.usual.push_back(x.parent < 0 ? t : under(Tr{m.bones[x.parent].q, m.bones[x.parent].p, m.bones[x.parent].s}, t)); }
        std::vector<bool> need(b.count);
        for (int i = 0; i < PARTS; ++i) { b.part[i] = bone_of(m, NAMES[i]); b.q[i] = m.bones[b.part[i]].q; b.p[i] = m.bones[b.part[i]].p; for (int k = b.part[i]; k >= 0; k = b.parent[k]) need[k] = true; }
        for (int i = 0; i < b.count; ++i) if (need[i]) b.need.push_back(i);
        f.arms = f.shape.arms && ref.arms; f.legs = f.shape.legs && ref.legs;
        auto near = [](V3 bone, V3 d, float most) { float l = len(d); return bone + (l > most ? d * (most / l) : d); };
        Shape& s = f.shape; auto old = s;
        for (int i = ARM_R; i < PARTS; ++i) s.joint[i] = near(b.p[i], old.joint[i] - ref.joint[i], 12);
        for (int side = 0; side < 2; ++side)
        {
            int arm = side ? ARM_L : ARM_R; float usual = std::fabs(b.p[arm].x);
            s.joint[arm].x = std::copysign(std::clamp(std::fabs(old.joint[arm].x), usual, usual + 2.5f), b.p[arm].x);       // further out, shoulder pads would tip up
            f.shift[side] = {0, std::clamp(-0.7f * ((old.joint[arm].y - old.depth) - (ref.joint[arm].y - ref.depth)), -6.f, 6.f), 0};
        }
        if (f.arms) for (int side = 0; side < 2; ++side) f.fingers[side] = find_fingers(m, side, s.joint[side ? HAND_L : HAND_R] - b.p[side ? HAND_L : HAND_R]);
        {
            // its walk: a step is as long as the legs reach, and the foot rolls on for a part of its own length
            const auto step = [](const Shape& q) { return q.reach + 0.5f * (q.toe - q.heel) - 0.5f * q.leg; };
            s.stride = std::clamp(step(s) / step(ref), 0.6f, 1.5f); s.pace = 1 / s.stride;
        }
        f.plain = f.arms && f.legs; for (int i = ARM_R; i < PARTS; ++i) if (len(s.joint[i] - b.p[i]) > 0.3f) f.plain = false;
        if (f.plain) f.legs = false;
        return f;
    }


    inline Q4 toward(Q4 a, Q4 b, float t) { float d = a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w, k = d < 0 ? -t : t; return unit(Q4{a.x * (1 - t) + b.x * k, a.y * (1 - t) + b.y * k, a.z * (1 - t) + b.z * k, a.w * (1 - t) + b.w * k}); }
    // What a body needs to remember from one frame to the next: how far its arms are held off. They give way quickly and
    // come back slowly, so that a hand brushing past a hip does not twitch.
    struct Memory { Q4 held[2]; bool fresh = true; bool grips = false; V3 grip[2]; float stoop = 0, low = 0, air = 0; bool chair = false; float floor = 0; bool climb = false; float rung = 0, spacing = 55; bool swim = false; float stroke = 0, level = 0; float seat = -1000, edge = -1000; Gait gait; Tr usual[10], last[10]; bool swung = false; float hips = 0; V3 bends[2]; bool bending = false; };
    // grips: the hands hold something there, a handlebar. stoop, air: 0 to 1, how far crouched and how much off the ground.
    // low: 0 to 1, crouched under something so low that it has to make itself as small as it can
    // chair: sits on one, with the floor at this height
    // seat, edge: height of what it sits on and how far ahead it ends, below -900 when that is not known
    // climb: on a ladder in front of it; rung = how many rungs its soles are above the lowest one, spacing = between two of them
    // swim: off the ground under water; stroke = how far through its strokes, one for each whole number;
    // level = 0 treading water, 1 lying flat in it: the arms reach where the head points
    constexpr float LADDER = 55, TOWARD = 15;                                  // how far ahead a ladder is, and how much closer a body holds itself
    // Every limb holds on to a rung while the body passes it, then goes two rungs further: hands and feet by turns.
    // -> how high above the soles it is, and how far on its way (0 = holds on)
    inline float limb(const Memory& m, bool second, int base, float& way)
    {
        float u = (m.rung + 0.12f) * 0.5f + (second ? 0.5f : 0.f), k = std::floor(u), t = std::max(0.f, (u - k - 0.55f) / 0.45f);
        way = t; return ((k + t * t * (3 - 2 * t)) * 2 - (second ? 1 : 0) + float(base) - m.rung) * m.spacing;
    }

    // get(bone) -> its place relative to its parent; set(bone, place). Heights are above the ground the model stands on.
    // seconds = since this body's last pose.
    template <class Get, class Set> void pose(const Fit& f, Memory& memory, float seconds, Get&& get, Set&& set, float* deepest = nullptr)
    {
        const Bones& b = f.bones; std::vector<Tr>& c = [&]() -> std::vector<Tr>& { thread_local std::vector<Tr> t; if (int(t.size()) < b.count) t.resize(b.count); return t; }();
        const float stoop = std::clamp(memory.stoop, 0.f, 1.f), air = std::clamp(memory.air, 0.f, 1.f); const bool chair = memory.chair, climb = memory.climb && !chair, swim = memory.swim && !chair && !climb, walks = memory.gait.on && !chair && !climb && !swim && !memory.grips, bent = stoop > 0.01f || air > 0.01f || chair || climb || swim || walks;
        if (f.plain && !memory.grips && !bent) return;
        for (int i : b.need) { Tr l = get(i); c[i] = b.parent[i] < 0 ? l : c[b.parent[i]] * l; }
        auto now = [&](int part) -> Tr& { return c[b.part[part]]; };
        Gait& gait = memory.gait; if (!walks) { gait.fresh = true; memory.swung = false; }
        if (walks)
        {
            // the ankles of this model, not the joints it hangs on
            const V3* J0 = f.shape.joint; const V3 rest[2] = {J0[FOOT_R], J0[FOOT_L]}, off[2] = {J0[FOOT_R] - b.p[FOOT_R], J0[FOOT_L] - b.p[FOOT_L]}; V3 feet[2] = {now(FOOT_R).p + off[0], now(FOOT_L).p + off[1]};
            gait.leg = f.shape.leg; gait.stride = f.shape.stride; gait.inner = f.shape.inner; gait.hips = std::fabs(J0[THIGH_R].x - J0[THIGH_L].x); gait.crouch = stoop;
            // how each foot is turned from standing flat, and the lowest point of its sole, heel or toes
            Q4 rolled[2]; float sole[2]; auto lowest = [&](int i, V3 ankle, Q4 r) { return std::min((ankle + turn(r, V3{0, f.shape.heel, -rest[i].z})).z, (ankle + turn(r, V3{0, f.shape.toe, -rest[i].z})).z); };
            for (int i = 0; i < 2; ++i) { const int part = i ? FOOT_L : FOOT_R; rolled[i] = unit(now(part).q * inverse(b.q[part])); sole[i] = lowest(i, feet[i], rolled[i]); }
            walk(gait, seconds, rest, feet, sole, air);
            // The game's walk swings arms, waist and hips widely. Every joint of these keeps to the middle of its swing and goes only a
            // part of the way out; that middle follows slowly, so that setting off and stopping are soft, too.
            static const int swinging[10] = {PELVIS, BELLY, CHEST, NECK, ARM_R, FOREARM_R, ARM_L, FOREARM_L, HAND_R, HAND_L}; constexpr float SWING = 0.5f;
            const float much = std::clamp(gait.go * 1.5f, 0.f, 1.f), k = seconds > 0.5f || !memory.swung ? 1 : 1 - std::exp(-std::max(seconds, 0.f) / 0.4f);
            const Q4 face = now(HEAD).q;
            for (int i = 0; i < 10; ++i)
            {
                const int bone = b.part[swinging[i]]; Tr l = get(bone); Tr& u = memory.usual[i];
                u.q = toward(u.q, l.q, k); u.p = u.p + (l.p - u.p) * k; u.s = l.s;
                if (much > 0.01f) { const float part = 1 - (1 - SWING) * much; l.q = toward(u.q, l.q, part); l.p = u.p + (l.p - u.p) * part; }
                Tr& z = memory.last[i]; const float soon = !memory.swung || seconds > 0.5f ? 1 : 1 - std::exp(-std::max(seconds, 0.f) / 0.05f) * (i ? std::min(1.f, much * 3) : 0);      // no jolts; but hips go with the legs
                z.q = toward(z.q, l.q, soon); z.p = z.p + (l.p - z.p) * soon; l.q = z.q; l.p = z.p; if (much > 0.01f) set(bone, l);
            }
            memory.swung = true;
            if (much > 0.01f)
            {
                for (int i : b.need) { Tr l = get(i); c[i] = b.parent[i] < 0 ? l : c[b.parent[i]] * l; }
                now(HEAD).q = face; set(b.part[HEAD], under(c[b.parent[b.part[HEAD]]], now(HEAD)));      // the eyes stay on what they look at
            }
            Q4 stand[2];
            for (int i = 0; i < 2; ++i)
            {
                Q4 r = toward(Q4{}, gait.roll < 0 ? inverse(rolled[i]) : rolled[i], std::fabs(gait.roll)); const Q4 flat = about(V3{0, 0, 1}, gait.turned[i]); r = unit(flat * about(V3{1, 0, 0}, -gait.tiptoe[i]) * r);
                // Not into the ground, as the game's own does with its toes: the foot rolls a little less and the heel comes up, as far as
                // this foot is long. A whole foot far below is meant so: the game has felt for a lower step there.
                const float below = std::clamp(2 - std::max(0.f, rest[i].z - 1 - feet[i].z) / 4, 0.f, 1.f);
                if (const float low = lowest(i, feet[i], r); low < 0) r = toward(r, flat, std::min(0.35f, -low * 0.05f) * below);
                if (const float low = lowest(i, feet[i], r); low < 0) feet[i].z -= low * below;
                stand[i] = r;
            }
            {
                // How high the hips are carried: as high as these legs reach in the longest part of their step without being stretched. Down at
                // once, up slowly, so that they do not bob more than the game's.
                float up = 5; for (int i = 0; i < 2; ++i) { const V3 hip = now(PELVIS).p + turn(now(PELVIS).q * inverse(b.q[PELVIS]), J0[i ? THIGH_L : THIGH_R] - b.p[PELVIS]), d = feet[i] - hip; const float l = f.shape.reach * 0.955f; up = std::min(up, feet[i].z + std::sqrt(std::max(l * l - d.x * d.x - d.y * d.y, 0.f)) - hip.z); }
                up = std::max(up, -12.f); const float old = memory.hips; memory.hips += (up - old) * (seconds > 0.5f || gait.go <= 0 ? 1 : 1 - std::exp(-std::max(seconds, 0.f) / (up < old ? 0.05f : 0.6f)));
                if (much > 0.01f)
                {
                    const int bone = b.part[PELVIS]; Tr w = now(PELVIS); w.p.z += memory.hips * much; set(bone, under(b.parent[bone] < 0 ? Tr{} : c[b.parent[bone]], w));
                    for (int i : b.need) { Tr l = get(i); c[i] = b.parent[i] < 0 ? l : c[b.parent[i]] * l; }
                }
            }
            for (int i = 0; i < 2; ++i) { const int part = i ? FOOT_L : FOOT_R; now(part).p = feet[i] - off[i]; now(part).q = unit(stand[i] * b.q[part]); }
        }
        Q4 moved[PARTS]; for (int i = 0; i < PARTS; ++i) moved[i] = unit(now(i).q * inverse(b.q[i]));      // how each part is turned from its resting pose
        const V3* J = f.shape.joint; V3 at[PARTS];                                                   // where its joint is now
        auto carried = [&](int body, V3 rest) { return now(body).p + turn(moved[body], rest - b.p[body]); };
        for (int i = PELVIS; i <= HEAD; ++i) at[i] = now(i).p;
        V3 slid[2]; for (int side = 0; side < 2; ++side) { int arm = side ? ARM_L : ARM_R; slid[side] = now(arm).p - carried(CHEST, b.p[arm]); }
        if (stoop > 0.01f)
        {
            // Crouched: the game only makes its player smaller. Here the legs bend about as far as people creep, no further: hips
            // come down behind the feet, the back leans over them, the face stays up; the legs below find their own way to the ground.
            const float low = std::clamp(memory.low, 0.f, 1.f), drop = f.shape.reach * (0.4f + 0.2f * low), hind = 20;
            const float lean[] = {32 + 12 * low, 14 + 6 * low, 10 + 6 * low, -28 - 10 * low, -28 - 10 * low};      // pelvis, belly, chest, neck, head: degrees, each on top of the one before
            Tr upper[5]; upper[0] = now(PELVIS); for (int i = 1; i < 5; ++i) upper[i] = under(now(i - 1), now(i));
            const V3 side_axis = turn(moved[PELVIS], V3{1, 0, 0}), back = turn(moved[PELVIS], V3{0, -1, 0});
            for (int i = 0; i < 5; ++i)
            {
                Tr t = i ? now(i - 1) * upper[i] : upper[0];
                if (!i) t.p = t.p + (V3{0, 0, -drop} + V3{back.x, back.y, 0} * hind) * stoop;
                t.q = unit(about(side_axis, -lean[i] * stoop * 0.0174533f) * t.q); now(i) = t; moved[i] = unit(t.q * inverse(b.q[i])); at[i] = t.p;
                set(b.part[i], under(c[b.parent[b.part[i]]], t));
            }
            for (int arm : {ARM_R, ARM_L}) for (int i = 0; i < 3; ++i) moved[arm + i] = unit(about(side_axis, (i ? 60.f : 20.f) * stoop * 0.0174533f) * moved[arm + i]);
        }
        if (walks && (std::fabs(gait.twist) > 0.01f || gait.dip > 0))
        {
            // Looking to the side: the hips stay over the feet, waist and chest turn a part of the way each. The game's own
            // movement has turned the head already, all the way.
            static const float share[] = {0, 0.28f, 0.6f, 0.8f, 0};             // pelvis, belly, chest, neck, head
            Tr old[5]; for (int i = 0; i < 5; ++i) old[i] = now(i);
            for (int i = 0; i < 5; ++i)
            {
                Tr t = old[i]; if (i) t.p = now(i - 1).p + turn(about(V3{0, 0, 1}, gait.twist * share[i - 1]), old[i].p - old[i - 1].p); else t.p = t.p + V3{gait.sway, 0, -gait.dip};
                t.q = unit(about(V3{0, 0, 1}, gait.twist * share[i]) * t.q); now(i) = t; moved[i] = unit(t.q * inverse(b.q[i])); at[i] = t.p;
                set(b.part[i], under(c[b.parent[b.part[i]]], t));
            }
            const Q4 along = about(V3{0, 0, 1}, gait.twist * share[CHEST]);
            for (int side = 0; side < 2; ++side) { int arm = side ? ARM_L : ARM_R; slid[side] = turn(along, slid[side]); for (int i = 0; i < 3; ++i) moved[arm + i] = unit(along * moved[arm + i]); }
        }
        if (chair && memory.seat > -900)
        {
            // down or up until what this model sits on touches the seat
            const float by = std::clamp(memory.seat + f.shape.under - carried(PELVIS, J[THIGH_R]).z, -25.f, 25.f);
            // and forward until the knees are over the edge: nobody's shins go through a couch
            const float knees = carried(PELVIS, J[THIGH_R]).y + len(J[SHIN_R] - J[THIGH_R]) * 0.93f, on = memory.edge > -900 ? std::clamp(memory.edge + 7 - knees, 0.f, 45.f) : 0;
            for (int i = PELVIS; i <= HEAD; ++i) { now(i).p = now(i).p + V3{0, on, by}; at[i] = now(i).p; }
            set(b.part[PELVIS], under(c[b.parent[b.part[PELVIS]]], now(PELVIS)));
        }
        if (climb || swim)
        {
            const V3 by = climb ? V3{0, TOWARD, 0} : V3{};
            for (int i = PELVIS; i <= HEAD; ++i) { now(i).p = now(i).p + by; at[i] = now(i).p; }
            set(b.part[PELVIS], under(c[b.parent[b.part[PELVIS]]], now(PELVIS)));
        }
        const bool legs = f.legs || (f.plain && bent);
        auto step = [&](int thigh, float& reach) {                              // where the ankle of this leg belongs, and how far the leg reaches
            int shin = thigh + 1, foot = thigh + 2; float l = len(J[shin] - J[thigh]) + len(J[foot] - J[shin]); reach = l * 0.9995f;
            float scale = walks ? 1 : l / std::max(1.f, len(b.p[shin] - b.p[thigh]) + len(b.p[foot] - b.p[shin]));
            V3 aim = J[foot] + (now(foot).p - b.p[foot]) * scale;
            const bool right = thigh == THIGH_R;
            if (!walks && !chair) aim.y += (J[foot].y + AHEAD[!right] - aim.y) * stoop;
            if (climb) { float way, high = limb(memory, right, 1, way); return V3{std::copysign(std::max(std::fabs(J[thigh].x), 9.f), J[thigh].x), LADDER - 15 - 9 * std::sin(way * 3.14159f), high + J[foot].z}; }
            if (swim) { float kick = std::sin(memory.stroke * 6.28319f * 2 + (right ? 0 : 3.14159f)); return J[foot] + V3{0, kick * 20 - 6, 6 + 5 * std::fabs(kick)}; }
            if (air > 0.01f) aim = aim * (1 - 0.7f * air) + (J[foot] + turn(moved[PELVIS], V3{0, foot == FOOT_R ? 14.f : -12.f, 0}) + V3{0, 0, foot == FOOT_R ? 20.f : 10.f}) * (0.7f * air);
            return aim;
        };
        if (legs)
        {
            // a leg that is a little too short is never stretched: the hips come down
            float down = 0;
            for (int thigh : {THIGH_R, THIGH_L})
            {
                float reach; V3 way = step(thigh, reach) - carried(PELVIS, J[thigh]); float flat = way.x * way.x + way.y * way.y;
                if (dot(way, way) > reach * reach && way.z < 0) down = std::max(down, -way.z - std::sqrt(std::max(0.f, reach * reach - flat)));
            }
            down = std::min(down, 7.f);
            if (down > 0.02f && !chair && !swim) { for (int i = PELVIS; i <= HEAD; ++i) { now(i).p.z -= down; at[i].z -= down; } set(b.part[PELVIS], under(c[b.parent[b.part[PELVIS]]], now(PELVIS))); }
        }
        if (legs)
        {
            struct Leg { V3 hip, aim, bend, knee, up, low; float l1, l2; } leg[2];
            auto knee_of = [](Leg& g) {
                V3 way = g.aim - g.hip, dir = unit(way), out = unit(g.bend - dir * dot(g.bend, dir)); const float d = std::max(len(way), std::fabs(g.l1 - g.l2) + 0.1f), x = (g.l1 * g.l1 - g.l2 * g.l2 + d * d) / (2 * d);
                g.knee = g.hip + dir * x + out * std::sqrt(std::max(0.f, g.l1 * g.l1 - x * x));
            };
        for (int thigh : {THIGH_R, THIGH_L})
        {
            int shin = thigh + 1, foot = thigh + 2; V3 hip = carried(PELVIS, J[thigh]), up = J[shin] - J[thigh], low = J[foot] - J[shin]; float l1 = len(up), l2 = len(low);
            float reach; V3 aim = step(thigh, reach);
            if (chair)
            {
                // thighs side by side to the front, shins straight down, soles on the floor or hanging above it
                float out = std::max(std::fabs(J[thigh].x), 9.f) + 2, side = J[thigh].x < 0 ? -1.f : 1.f, sole = J[foot].z;
                moved[thigh] = moved[shin] = moved[foot] = Q4{};
                // on a high seat the knees come down a little and the toes point at the floor
                const float lowest = hip.z - l1 * 0.16f - l2 * 0.99f, ground = memory.floor + sole;
                aim = {at[PELVIS].x + side * out, hip.y + l1 * 0.93f, std::max(ground, lowest)};
                if (lowest > ground) moved[foot] = about(V3{1, 0, 0}, -std::clamp((lowest - ground) / 15, 0.f, 0.55f));
            }
            if (climb || swim) moved[thigh] = moved[shin] = moved[foot] = Q4{};
            V3 way = aim - hip; float d = len(way);
            // the knee: as far to the front as the game bends it, with this model's lengths
            float most = (l1 + l2) * 0.9995f; if (d > most) { aim = hip + way * (most / d); way = aim - hip; d = most; }
            V3 line = unit(now(foot).p - now(thigh).p), bend = now(shin).p - now(thigh).p; bend = bend - line * dot(bend, line);
            V3 front = turn(moved[thigh], V3{0, 1, 0}); bend = chair ? V3{0, 1, 0.6f} : climb ? V3{J[thigh].x < 0 ? -0.45f : 0.45f, 1, 0.5f} : bend + front * 1.5f; if (walks) bend = turn(about(V3{0, 0, 1}, gait.turned[thigh == THIGH_L] * 0.6f), V3{J[thigh].x < 0 ? -0.1f : 0.1f, 1, 0});      // knees go where hips and toes point 
            if (stoop > 0.01f) bend = unit(bend) + V3{J[thigh].x < 0 ? -0.18f : 0.18f, 0, 0} * stoop;
            Leg& g = leg[thigh == THIGH_L]; g = {hip, aim, bend, {}, up, low, l1, l2}; knee_of(g);
            // An ankle only bends so far: crouched, the heel comes up and the foot stands on its ball.
            if (stoop > 0.01f && !chair && !climb && !swim) for (int n = 0; n < 5; ++n)
            {
                const V3 shank = unit(g.knee - g.aim), ahead = turn(moved[foot], V3{0, 1, 0}), above = turn(moved[foot], V3{0, 0, 1});
                const float over = std::atan2(dot(shank, ahead), dot(shank, above)) - 0.6f - (1 - stoop) * 1.2f; if (over < 0.01f) break;
                const V3 ball{0, f.shape.toe * 0.62f, -J[foot].z}, stands = g.aim + turn(moved[foot], ball);
                moved[foot] = unit(about(turn(moved[foot], V3{1, 0, 0}), -std::min(over, 0.5f) * 0.8f) * moved[foot]); g.aim = stands - turn(moved[foot], ball); knee_of(g);
            }
        }
            // knees that would touch make room for each other
            if (walks) for (int n = 0; n < 5; ++n)
            {
                V3 way = leg[0].knee - leg[1].knee; way.z = 0; const float d = len(way), room = f.shape.leg * 0.98f; if (d >= room) break;
                way.x -= room * 0.6f; if (len(way) < 1) way = V3{-1, 0, 0}; way = unit(way) * ((room - d) / 14);
                for (int i = 0; i < 2; ++i) { leg[i].bend = unit(leg[i].bend) + (i ? way * -1 : way); knee_of(leg[i]); }
            }
            // and no knee swings round to another side all at once
            if (walks) for (int i = 0; i < 2; ++i)
            {
                Leg& g = leg[i]; const V3 dir = unit(g.aim - g.hip); auto across = [&](V3 v) { return v - dir * dot(v, dir); };
                V3 to = across(g.bend); const V3 from = across(memory.bends[i]);
                if (memory.bending && seconds <= 0.5f && len(from) > 0.05f && len(to) > 0.05f)
                {
                    to = unit(to); const V3 a = unit(from); const float angle = std::acos(std::clamp(dot(a, to), -1.f, 1.f)), most = 9 * std::max(seconds, 0.f);
                    if (angle > most) { V3 aside = to - a * dot(a, to); if (len(aside) < 0.02f) aside = across(V3{0, 1, 0}); aside = aside - a * dot(a, aside); if (len(aside) > 0.02f) to = a * std::cos(most) + unit(aside) * std::sin(most); g.bend = to; knee_of(g); }
                }
                memory.bends[i] = unit(to);
            }
            memory.bending = walks;
            for (int i = 0; i < 2; ++i)
            {
                const int thigh = i ? THIGH_L : THIGH_R, shin = thigh + 1, foot = thigh + 2; const Leg& g = leg[i];
                moved[thigh] = unit(between(turn(moved[thigh], g.up), g.knee - g.hip) * moved[thigh]); moved[shin] = unit(between(turn(moved[shin], g.low), g.aim - g.knee) * moved[shin]);
                at[thigh] = g.hip; at[shin] = g.knee; at[foot] = g.aim;
            }
        }
        else for (int i = THIGH_R; i < PARTS; ++i) at[i] = carried(i, J[i]);
        const bool arms = f.arms && (!f.plain || memory.grips || stoop > 0.01f || chair || climb || swim) && now(ARM_R).s > 0.3f;          // one's own body has none, the game shows others in front of the eyes
        if (arms) for (int side = 0; side < 2; ++side)
        {
            int arm = side ? ARM_L : ARM_R;
            at[arm] = carried(CHEST, J[arm] + f.shift[side]) + slid[side];
            V3 up = J[arm + 1] - J[arm], low = J[arm + 2] - J[arm + 1];
            Q4 a1 = between(up, b.p[arm + 1] - b.p[arm]), a2 = between(low, b.p[arm + 2] - b.p[arm + 1]);
            moved[arm] = unit(moved[arm] * a1); moved[arm + 1] = unit(moved[arm + 1] * a2); moved[arm + 2] = unit(moved[arm + 2] * a2);
            auto place = [&] { at[arm + 1] = at[arm] + turn(moved[arm], up); at[arm + 2] = at[arm + 1] + turn(moved[arm + 1], low); };
            place();
            const bool squat = stoop > 0.01f;
            if (memory.grips || chair || climb || swim || squat)
            {
                // reaching for a handlebar: elbows out and down, wrists straight, the palm on the grip
                constexpr float PALM = 7; V3 hold = memory.grip[side];
                if (!memory.grips) { int thigh = side ? THIGH_L : THIGH_R; hold = at[thigh] + (at[thigh + 1] - at[thigh]) * 0.72f + V3{0, 0, 8 + f.shape.thick[side][3] * 0.6f}; }      // on a chair: on the thighs
                if (climb) { float way, high = limb(memory, side == 1, 3, way); hold = {side ? 17.f : -17.f, LADDER - 2 - 10 * std::sin(way * 3.14159f), high}; }
                if (swim)
                {
                    // both hands together: stretched out ahead, out to the sides and back, in under the chin
                    float t = memory.stroke - std::floor(memory.stroke), high = at[arm].z, out = side ? 1.f : -1.f; auto ease = [](float x) { x = std::clamp(x, 0.f, 1.f); return x * x * (3 - 2 * x); };
                    const float l = std::clamp(memory.level, 0.f, 1.f);
                    const V3 ahead{out * 9, at[arm].y + 52 - 20 * l, high + 4 + 38 * l}, wide{out * 50, at[arm].y + 14, high - 6 + 18 * l}, close{out * 11, at[arm].y + 20, high - 16 + 10 * l};
                    hold = t < 0.45f ? ahead + (wide - ahead) * ease(t / 0.45f) : t < 0.7f ? wide + (close - wide) * ease((t - 0.45f) / 0.25f) : close + (ahead - close) * ease((t - 0.7f) / 0.3f);
                }
                V3 bend{side ? 0.8f : -0.8f, -0.2f, -0.6f};
                if (squat && !memory.grips && !chair && !climb && !swim)
                {
                    // Crouched, the arms hang from the shoulders, a little bent, and swing against the legs.
                    const int other = side ? FOOT_R : FOOT_L; const float out = side ? 1.f : -1.f, full = len(up) + len(low);
                    const V3 was = at[arm + 2] + turn(moved[arm + 2], V3{out * PALM, 0, 0}), was_bend = at[arm + 1] - (at[arm] + was) * 0.5f;
                    const float swing = std::clamp((at[other].y - at[PELVIS].y - 18) * 0.4f, -13.f, 13.f);
                    const V3 hangs{at[arm].x + out * 5, at[arm].y + full * 0.24f + swing, at[arm].z - full * 0.8f + std::fabs(swing) * 0.25f};
                    hold = was + (hangs - was) * stoop; bend = unit(was_bend) * (1 - stoop) + V3{out * 0.45f, -0.8f, -0.1f} * stoop;
                }
                V3 way = hold - at[arm]; float l1 = len(up), low_l = len(low), l2 = low_l + PALM, d = len(way), most = (l1 + l2) * 0.998f;
                d = std::clamp(d, std::fabs(l1 - l2) + 0.1f, most);
                V3 dir = unit(way); bend = unit(bend - dir * dot(bend, dir));
                float x = (l1 * l1 - l2 * l2 + d * d) / (2 * d); V3 elbow = at[arm] + dir * x + bend * std::sqrt(std::max(0.f, l1 * l1 - x * x)), end = at[arm] + dir * d;
                moved[arm] = between(up, elbow - at[arm]); moved[arm + 1] = moved[arm + 2] = between(low, end - elbow);
                at[arm + 1] = elbow; at[arm + 2] = elbow + unit(end - elbow) * low_l; if (!squat || memory.grips || chair || climb || swim) { memory.held[side] = Q4{}; continue; }
            }
            static const int body[] = {PELVIS, BELLY, CHEST, THIGH_R, THIGH_L}; const V3 out_way = turn(moved[PELVIS], V3{side ? 1.f : -1.f, 0, 0});
            Q4 free[3] = {moved[arm], moved[arm + 1], moved[arm + 2]}, off;
            for (int round = 0; round < 8; ++round)
            {
                V3 tip = at[arm + 2] + turn(moved[arm + 2], f.shape.tip[side] - J[arm + 2]);
                V3 sample[5] = {at[arm + 1], (at[arm + 1] + at[arm + 2]) * 0.5f, at[arm + 2], (at[arm + 2] + tip) * 0.5f, tip};
                float worst = 0.15f; int which = -1; V3 push;
                for (int i = 0; i < 5; ++i) for (int part : body)
                {
                    const Outline& o = f.shape.outline[part]; if (!o.rows) continue;
                    V3 rest = turn(inverse(moved[part]), sample[i] - at[part]) + (part >= THIGH_R && legs ? J[part] : b.p[part]), away; float in = o.inside(rest, f.shape.thick[side][i], away);
                    if (in <= worst) continue;
                    V3 radial = turn(moved[part], away), u = unit(radial + out_way); float share = dot(radial, u); if (share < 0.35f) { u = out_way; share = std::max(0.35f, dot(radial, u)); }
                    worst = in; which = i; push = u * std::min(in / share, 30.f);
                }
                if (deepest && round == 0) *deepest = std::max(*deepest, which < 0 ? 0 : worst);
                if (which < 0) break;
                V3 reach = sample[which] - at[arm]; Q4 swing = between(reach, reach + push);
                for (int i = 0; i < 3; ++i) moved[arm + i] = unit(swing * moved[arm + i]);
                off = unit(swing * off); place();
            }
            Q4& held = memory.held[side];
            if (memory.fresh || seconds > 0.5f) held = off;
            else held = toward(held, off, 1 - std::exp(-seconds / (std::fabs(off.w) < std::fabs(held.w) ? (walks ? 0.06f : 0.016f) : (walks ? 0.3f : 0.15f))));
            for (int i = 0; i < 3; ++i) moved[arm + i] = unit(held * free[i]);
            place();
        }
        memory.fresh = false;
        auto put = [&](int part) {
            Tr t = now(part); t.q = unit(moved[part] * b.q[part]); t.p = at[part] + turn(moved[part], b.p[part] - J[part]);
            int i = b.part[part]; c[i] = t; set(i, under(c[b.parent[i]], t));
        };
        if (legs) for (int i = THIGH_R; i < PARTS; ++i) put(i);
        if (arms) for (int side = 0; side < 2; ++side)
        {
            int hand = side ? HAND_L : HAND_R; const Tr was = now(hand);
            // fingers are bent as the game bends them, seen from the hand
            thread_local std::vector<Tr> kept; kept.clear();
            if (!f.plain) for (auto& g : f.fingers[side]) { kept.push_back((g.hand ? was : kept[kept.size() - 1]) * get(g.bone)); }
            for (int i = hand - 2; i <= hand; ++i) put(i);
            Tr last; Q4 last_moved; V3 last_at, last_joint;
            const Q4 change = moved[hand] * b.q[hand] * inverse(was.q);
            for (size_t i = 0; i < kept.size(); ++i)
            {
                const Finger& g = f.fingers[side][i]; if (g.hand) { last = now(hand); last_moved = moved[hand]; last_at = at[hand]; last_joint = J[hand]; }
                Q4 m = unit(change * kept[i].q * inverse(g.q) * g.align); V3 joint = last_at + turn(last_moved, g.joint - last_joint);
                Tr t{unit(m * g.q), joint + turn(m, g.rest - g.joint), kept[i].s}; set(g.bone, under(last, t));
                last = t; last_moved = m; last_at = joint; last_joint = g.joint;
            }
        }
    }
}
