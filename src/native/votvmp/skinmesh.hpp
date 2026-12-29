// Reading the surface of a character out of a skin pack: where every point is and which joints move it. The engine drops
// all this once a model is on the graphics card, and a model's own shape is what fit.hpp fits its movements to.
// Plain C++ without the engine, also built on its own for tests and tools (tools_fit.cpp). Packs are strangers' files:
// everything read is checked, and anything unexpected ends in Damaged and the model being used as it is.
#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <fstream>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <vector>

namespace skinmesh
{
    struct Damaged : std::runtime_error { using std::runtime_error::runtime_error; };
    using Bytes = std::vector<uint8_t>;

    struct Reader
    {
        const uint8_t* d; size_t size, at = 0;
        Reader(const Bytes& b, size_t from = 0) : d(b.data()), size(b.size()), at(from) {}
        void need(uint64_t n) const { if (n > size - at || at > size) throw Damaged("ends too early"); }
        template <class T> T get() { need(sizeof(T)); T v; std::memcpy(&v, d + at, sizeof(T)); at += sizeof(T); return v; }
        int32_t i32() { return get<int32_t>(); }
        uint32_t u32() { return get<uint32_t>(); }
        void skip(uint64_t n) { need(n); at += n; }
        uint32_t count(uint64_t element, uint32_t most = 64000000) { int32_t n = i32(); if (n < 0 || uint32_t(n) > most) throw Damaged("impossible count"); need(uint64_t(n) * element); return n; }
        std::string text()
        {
            int32_t n = i32(); if (n == 0) return {};
            if (n < 0) { if (n < -4096) throw Damaged("impossible text"); std::string s; for (int i = 0; i < -n; ++i) { uint16_t c = get<uint16_t>(); if (c) s += c < 128 ? char(c) : '?'; } return s; }
            if (n > 4096) throw Damaged("impossible text");
            need(n); std::string s(reinterpret_cast<const char*>(d + at), n - 1); at += n; return s;
        }
    };

    // zlib streams (RFC 1950 and 1951)
    inline Bytes inflate(const uint8_t* in, size_t n, size_t out_size)
    {
        struct Bits
        {
            const uint8_t* d; size_t n, at = 2; uint32_t hold = 0; int have = 0;
            uint32_t take(int c) { while (have < c) { if (at >= n) throw Damaged("packed data ends too early"); hold |= uint32_t(d[at++]) << have; have += 8; } uint32_t v = hold & ((1u << c) - 1); hold >>= c; have -= c; return v; }
        } b{in, n};
        struct Code
        {
            uint16_t count[16] = {}, sym[320] = {};
            void make(const uint8_t* len, int n) { std::memset(count, 0, sizeof count); for (int i = 0; i < n; ++i) ++count[len[i]]; count[0] = 0; uint16_t off[16] = {}; for (int i = 1; i < 15; ++i) off[i + 1] = off[i] + count[i]; for (int i = 0; i < n; ++i) if (len[i]) sym[off[len[i]]++] = uint16_t(i); }
            int read(Bits& b) const { int code = 0, first = 0, index = 0; for (int l = 1; l < 16; ++l) { code |= b.take(1); int c = count[l]; if (code - c < first) return sym[index + code - first]; index += c; first = (first + c) << 1; code <<= 1; } throw Damaged("packed data is damaged"); }
        };
        static const uint16_t lb[] = {3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258}, le[] = {0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0};
        static const uint16_t db[] = {1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,257,385,513,769,1025,1537,2049,3073,4097,6145,8193,12289,16385,24577}, de[] = {0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13};
        if (n < 6 || (in[0] & 15) != 8) throw Damaged("not packed the way we know");
        Bytes out; out.reserve(out_size);
        for (bool last = false; !last;)
        {
            last = b.take(1); uint32_t kind = b.take(2);
            if (kind == 0)
            {
                b.hold = 0; b.have = 0; if (b.at + 4 > n) throw Damaged("packed data ends too early");
                size_t len = in[b.at] | in[b.at + 1] << 8; b.at += 4;
                if (len > n - b.at || out.size() + len > out_size) throw Damaged("packed data is damaged");
                out.insert(out.end(), in + b.at, in + b.at + len); b.at += len; continue;
            }
            if (kind == 3) throw Damaged("packed data is damaged");
            Code lit, dist; uint8_t len[320] = {};
            if (kind == 1) { for (int i = 0; i < 288; ++i) len[i] = i < 144 ? 8 : i < 256 ? 9 : i < 280 ? 7 : 8; lit.make(len, 288); for (int i = 0; i < 30; ++i) len[i] = 5; dist.make(len, 30); }
            else
            {
                int nl = b.take(5) + 257, nd = b.take(5) + 1, nc = b.take(4) + 4; static const uint8_t order[] = {16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15};
                if (nl > 286 || nd > 30) throw Damaged("packed data is damaged");
                for (int i = 0; i < nc; ++i) len[order[i]] = uint8_t(b.take(3));
                Code cl; cl.make(len, 19); uint8_t all[320] = {};
                for (int i = 0; i < nl + nd;)
                {
                    int s = cl.read(b); if (s < 16) { all[i++] = uint8_t(s); continue; }
                    uint8_t v = 0; int rep; if (s == 16) { if (!i) throw Damaged("packed data is damaged"); v = all[i - 1]; rep = 3 + b.take(2); } else rep = s == 17 ? 3 + b.take(3) : 11 + b.take(7);
                    if (i + rep > nl + nd) throw Damaged("packed data is damaged"); while (rep--) all[i++] = v;
                }
                lit.make(all, nl); dist.make(all + nl, nd);
            }
            for (;;)
            {
                int s = lit.read(b); if (s == 256) break;
                if (s < 256) { if (out.size() >= out_size) throw Damaged("packed data is damaged"); out.push_back(uint8_t(s)); continue; }
                s -= 257; if (s >= 29) throw Damaged("packed data is damaged"); size_t l = lb[s] + b.take(le[s]);
                int ds = dist.read(b); if (ds >= 30) throw Damaged("packed data is damaged"); size_t back = db[ds] + b.take(de[ds]);
                if (back > out.size() || out.size() + l > out_size) throw Damaged("packed data is damaged");
                for (size_t i = 0, from = out.size() - back; i < l; ++i) out.push_back(out[from + i]);
            }
        }
        if (out.size() != out_size) throw Damaged("packed data is damaged");
        return out;
    }

    // One file out of a pak (version 11, as Unreal Engine 4.27 writes them), by the end of its name.
    class Pak
    {
        std::ifstream f; uint64_t size = 0; Bytes entries; std::unordered_map<std::string, int32_t> files;
        Bytes part(uint64_t at, uint64_t n) { if (at > size || n > size - at || n > (1u << 30)) throw Damaged("damaged pack"); Bytes b(n); f.seekg(std::streamoff(at)); f.read(reinterpret_cast<char*>(b.data()), std::streamsize(n)); if (!f) throw Damaged("could not read the pack"); return b; }
      public:
        template <class Path> explicit Pak(const Path& path) : f(path, std::ios::binary | std::ios::ate)
        {
            if (!f) throw Damaged("could not open the pack");
            size = uint64_t(f.tellg()); if (size < 221) throw Damaged("not a pack");
            Bytes tail = part(size - 221, 221); Reader t(tail, 16); if (t.get<uint8_t>()) throw Damaged("locked pack");
            if (t.u32() != 0x5A6F12E1 || t.u32() != 11) throw Damaged("another kind of pack");
            uint64_t at = t.get<uint64_t>(), n = t.get<uint64_t>(); Bytes index = part(at, n); Reader r(index);
            r.text(); r.i32(); r.skip(8); if (r.i32()) r.skip(36); if (!r.i32()) throw Damaged("a pack without a list of names");
            uint64_t dir = r.get<uint64_t>(), dir_n = r.get<uint64_t>(); r.skip(20);
            uint32_t en = r.count(1); entries.assign(r.d + r.at, r.d + r.at + en);
            Bytes names = part(dir, dir_n); Reader d(names);
            for (uint32_t i = d.count(8); i; --i) { std::string folder = d.text(); for (uint32_t k = d.count(8); k; --k) { std::string name = d.text(); files[folder + name] = d.i32(); } }
        }
        Bytes read(const std::string& ending)
        {
            for (auto& [name, at] : files) if (name.size() >= ending.size() && name.compare(name.size() - ending.size(), ending.size(), ending) == 0 && at >= 0)
            {
                Reader r(entries, size_t(at)); uint32_t v = r.u32(); if ((v & 0x3f) == 0x3f) r.skip(4);
                uint32_t blocks = v >> 6 & 0xffff, packed = v >> 23 & 0x3f; if (v >> 22 & 1) throw Damaged("locked pack");
                auto num = [&](int bit) -> uint64_t { return v >> bit & 1 ? r.u32() : r.get<uint64_t>(); };
                uint64_t off = num(31), whole = num(30), stored = packed ? num(29) : whole;
                if (whole > (1u << 29)) throw Damaged("too large");
                uint64_t head = 53 + (packed ? 4 + 16 * uint64_t(blocks) : 0);
                if (!packed) return part(off + head, whole);
                uint32_t step = (v & 0x3f) << 11; if ((v & 0x3f) == 0x3f) step = Reader(entries, size_t(at) + 4).u32();
                if (!step || !blocks) throw Damaged("damaged pack");
                Bytes out; out.reserve(whole); uint64_t from = off + head;
                for (uint32_t b = 0; b < blocks; ++b)
                {
                    uint64_t n = blocks == 1 ? stored : r.u32(); Bytes in = part(from, n); from += n;
                    size_t want = size_t(std::min<uint64_t>(step, whole - out.size())); Bytes one = inflate(in.data(), in.size(), want); out.insert(out.end(), one.begin(), one.end());
                }
                if (out.size() != whole) throw Damaged("damaged pack");
                return out;
            }
            throw Damaged("not in the pack");
        }
    };

    struct V3 { float x = 0, y = 0, z = 0; };
    struct Q4 { float x = 0, y = 0, z = 0, w = 1; };
    inline V3 operator+(V3 a, V3 b) { return {a.x + b.x, a.y + b.y, a.z + b.z}; }
    inline V3 operator-(V3 a, V3 b) { return {a.x - b.x, a.y - b.y, a.z - b.z}; }
    inline V3 operator*(V3 a, float s) { return {a.x * s, a.y * s, a.z * s}; }
    inline float dot(V3 a, V3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
    inline V3 cross(V3 a, V3 b) { return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x}; }
    inline float len(V3 a) { return std::sqrt(dot(a, a)); }
    inline V3 unit(V3 a) { float l = len(a); return l > 1e-6f ? a * (1 / l) : V3{}; }
    inline Q4 operator*(Q4 a, Q4 b) { return {a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y, a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x, a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w, a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z}; }
    inline Q4 inverse(Q4 q) { return {-q.x, -q.y, -q.z, q.w}; }
    inline Q4 unit(Q4 q) { float l = std::sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w); return l > 1e-6f ? Q4{q.x / l, q.y / l, q.z / l, q.w / l} : Q4{}; }
    inline V3 turn(Q4 q, V3 v) { V3 u{q.x, q.y, q.z}, t = cross(u, v) * 2; return v + t * q.w + cross(u, t); }
    inline Q4 between(V3 a, V3 b) { a = unit(a); b = unit(b); V3 c = cross(a, b); float w = 1 + dot(a, b); if (w < 1e-4f) { V3 o = std::fabs(a.x) < 0.8f ? V3{1, 0, 0} : V3{0, 1, 0}; c = unit(cross(a, o)); return {c.x, c.y, c.z, 0}; } return unit(Q4{c.x, c.y, c.z, w}); }
    inline Q4 about(V3 axis, float angle) { axis = unit(axis) * std::sin(angle / 2); return {axis.x, axis.y, axis.z, std::cos(angle / 2)}; }

    struct Bone { std::string name; int parent; Q4 q; V3 p; float s; };        // q, p, s: resting place in the model
    struct Mesh { std::vector<Bone> bones; std::vector<V3> at; std::vector<uint16_t> bone; std::vector<uint8_t> weight; int per = 0; };

    inline Mesh parse(const Bytes& header, const Bytes& body)
    {
        // the package's list of names
        Reader h(header); if (h.u32() != 0x9E2A83C1) throw Damaged("not a package"); if (h.i32() != -4) h.i32(); h.i32(); h.i32();
        h.skip(20ull * h.count(20)); h.i32(); h.text(); uint32_t flags = h.u32(); uint32_t name_n = h.u32(), name_at = h.u32(); (void)flags;
        if (name_n > 100000) throw Damaged("impossible count");
        Reader n(header, name_at); std::vector<std::string> names; for (uint32_t i = 0; i < name_n; ++i) { names.push_back(n.text()); n.skip(4); }
        // the joints: a count, then name, number and parent of each; the first has no parent
        Mesh m; size_t found = 0;
        for (size_t at = 0; at + 64 < body.size() && !found; ++at)
        {
            int32_t v[4]; std::memcpy(v, body.data() + at, 16);
            if (v[0] < 40 || v[0] > 1000 || v[3] != -1 || v[2] != 0 || v[1] < 0 || size_t(v[1]) >= names.size() || names[v[1]] != "rootKerfur") continue;
            Reader r(body, at + 4 + 12ull * v[0]); if (body.size() - at > 4 + 12ull * v[0] + 4 && r.i32() == v[0]) found = at;
        }
        if (!found) throw Damaged("no joints found");
        Reader r(body, found); int nb = r.i32();
        for (int i = 0; i < nb; ++i) { int a = r.i32(), num = r.i32(), par = r.i32(); if (a < 0 || size_t(a) >= names.size() || par >= i || (i && par < 0)) throw Damaged("damaged joints"); m.bones.push_back({names[a] + (num ? "_" + std::to_string(num - 1) : ""), par, {}, {}, 1}); }
        r.i32();
        for (auto& b : m.bones)
        {
            float t[10]; for (float& f : t) { f = r.get<float>(); if (!std::isfinite(f)) throw Damaged("damaged joints"); }
            b.q = unit(Q4{t[0], t[1], t[2], t[3]}); b.p = {t[4], t[5], t[6]}; b.s = t[7];
            if (b.parent >= 0) { const Bone& o = m.bones[b.parent]; b.p = o.p + turn(o.q, b.p * o.s); b.q = o.q * b.q; b.s *= o.s; }
        }
        r.skip(12ull * r.count(12)); if (!r.i32() || r.i32() < 1) throw Damaged("no model inside");
        r.skip(2); if (r.i32() || !r.i32()) throw Damaged("model kept elsewhere"); r.skip(2ull * r.count(2));
        struct Section { uint32_t first, n; std::vector<uint16_t> map; }; std::vector<Section> sections; uint32_t ns = r.count(40, 64);
        for (uint32_t i = 0; i < ns; ++i)
        {
            Section s; r.skip(2 + 2 + 8 + 4 + 1 + 4); s.first = r.u32(); if (r.i32()) throw Damaged("has cloth");
            uint32_t c = r.count(2, 1000); for (; c; --c) { s.map.push_back(r.get<uint16_t>()); if (s.map.back() >= nb) throw Damaged("damaged model"); }
            s.n = r.u32(); r.skip(4 + 2 + 20); r.skip(4ull * r.count(4)); r.skip(8ull * r.count(8)); r.i32(); sections.push_back(std::move(s));
        }
        r.skip(2ull * r.count(2)); r.skip(4 + 2 + 1);
        auto bulk = [&](uint32_t& e) { e = r.u32(); if (e > 64) throw Damaged("damaged model"); uint32_t c = r.count(e); size_t at = r.at; r.skip(uint64_t(e) * c); return std::pair<size_t, uint32_t>{at, c}; };
        uint32_t e; bulk(e); uint32_t stride = r.u32(), nv = r.u32(); auto pos = bulk(e); if (stride != 12 || e != 12 || pos.second != nv || !nv || nv > 2000000) throw Damaged("another kind of model");
        m.at.resize(nv); std::memcpy(m.at.data(), body.data() + pos.first, 12ull * nv); for (auto& p : m.at) if (!std::isfinite(p.x + p.y + p.z) || len(p) > 5000) throw Damaged("damaged model");
        r.skip(2 + 4 + 4 + 8); bulk(e); bulk(e);
        // colours may follow; then how the joints move each point
        size_t limit = std::min<size_t>(body.size() - 28, r.at + 4ull * nv + 400);
        for (size_t p = r.at; p < limit; ++p)
        {
            uint32_t v[7]; std::memcpy(v, body.data() + p, 28);
            if (v[3] != nv || (v[1] != 4 && v[1] != 8 && v[1] != 12) || v[0] || v[4] > 1 || v[5] != 1 || v[6] % nv > 8 || v[6] / nv != v[1] * (2 + v[4])) continue;
            uint32_t per = v[1], wide = v[4], step = v[6] / nv; const uint8_t* d = body.data() + p + 28; if (v[6] > body.size() - p - 28) break;
            m.per = int(per); m.bone.assign(size_t(nv) * per, 0); m.weight.assign(size_t(nv) * per, 0);
            for (auto& s : sections) for (uint64_t k = s.first; k < uint64_t(s.first) + s.n; ++k)
            {
                if (k >= nv) throw Damaged("damaged model"); const uint8_t* q = d + k * step;
                for (uint32_t j = 0; j < per; ++j)
                {
                    uint8_t w = q[per * (1 + wide) + j]; uint32_t b = wide ? q[2 * j] | q[2 * j + 1] << 8 : q[j];
                    if (w) { if (b >= s.map.size()) throw Damaged("damaged model"); m.bone[k * per + j] = s.map[b]; m.weight[k * per + j] = w; }
                }
            }
            return m;
        }
        throw Damaged("another kind of model");
    }
}
