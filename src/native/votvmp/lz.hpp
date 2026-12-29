#pragma once
// Makes a world save small enough to travel while people play: a save repeats itself so much that simple matching of
// earlier text brings it down to a small part. Own format: runs of [literal count][literals][match length][distance],
// numbers as 7 bits per byte. unpack() trusts nothing it is given.
#include <cstdint>
#include <cstring>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace lz
{
    inline void put(std::string& out, size_t n) { while (n >= 128) { out.push_back(static_cast<char>(n & 127 | 128)); n >>= 7; } out.push_back(static_cast<char>(n)); }
    inline bool get(std::string_view d, size_t& at, size_t& n)
    {
        n = 0;
        for (int shift = 0; shift < 35; shift += 7)
        {
            if (at >= d.size()) return false;
            const auto b = static_cast<uint8_t>(d[at++]);
            n |= static_cast<size_t>(b & 127) << shift;
            if (!(b & 128)) return true;
        }
        return false;
    }

    inline std::string pack(std::string_view d)
    {
        constexpr size_t MIN = 8, BITS = 18, REACH = 1u << 26;
        std::string out;
        out.reserve(d.size() / 6 + 64);
        std::vector<uint32_t> seen(size_t{1} << BITS, 0);                    // place + 1 of the last eight bytes with this hash
        auto eight = [&](size_t i) { uint64_t v; std::memcpy(&v, d.data() + i, 8); return v; };
        size_t from = 0, i = 0;
        while (i + MIN <= d.size())
        {
            const uint64_t v = eight(i);
            uint32_t& slot = seen[(v * 0x9E3779B97F4A7C15ull) >> (64 - BITS)];
            const size_t p = slot;
            slot = static_cast<uint32_t>(i + 1);
            if (p == 0 || i - (p - 1) > REACH || eight(p - 1) != v) { ++i; continue; }
            size_t a = p - 1, n = MIN;
            while (i + n < d.size() && d[a + n] == d[i + n]) ++n;
            put(out, i - from); out.append(d.substr(from, i - from));
            put(out, n); put(out, i - a);
            i += n; from = i;
        }
        put(out, d.size() - from); out.append(d.substr(from));
        return out;
    }

    // size: what must come out, no more and no less.
    inline std::optional<std::string> unpack(std::string_view d, size_t size)
    {
        std::string out;
        out.reserve(size);
        size_t at = 0, n = 0, far = 0;
        for (;;)
        {
            if (!get(d, at, n) || n > d.size() - at || n > size - out.size()) return std::nullopt;
            out.append(d.substr(at, n)); at += n;
            if (at == d.size()) break;
            if (!get(d, at, n) || !get(d, at, far) || far == 0 || far > out.size() || n > size - out.size()) return std::nullopt;
            for (size_t a = out.size() - far; n > 0; --n, ++a) out.push_back(out[a]);
        }
        if (out.size() != size) return std::nullopt;
        return out;
    }
}
