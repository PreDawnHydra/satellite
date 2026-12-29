// lz.hpp: what goes in comes out, and damaged input is refused without harm. Files named on the command line are tried too.
#include "../../src/native/votvmp/lz.hpp"
#include <chrono>
#include <cstdio>
#include <fstream>
#include <iterator>
#include <random>
int main(int n, char** a)
{
    std::mt19937 r(7); int bad = 0;
    auto check = [&](const std::string& s, const char* what) { auto p = lz::pack(s); auto u = lz::unpack(p, s.size()); if (!u || *u != s) { printf("FAIL %s\n", what); bad = 1; } return p; };
    check("", "empty"); check("a", "one"); check(std::string(100000, 'x'), "one letter");
    for (int k = 0; k < 400; ++k) { std::string s; int kinds = 1 + r() % 255; for (int i = r() % 5000; i > 0; --i) { if (r() % 50 == 0 && s.size() > 30) s += s.substr(r() % 20, 10 + r() % s.size()); else s.push_back(char(r() % kinds)); if (s.size() > 60000) break; } check(s, "random"); }
    std::string s; for (int i = 0; i < 3000; ++i) s += "property " + std::to_string(r() % 100) + " of thing;";
    const auto p = lz::pack(s); int refused = 0;
    for (int k = 0; k < 4000; ++k) { auto q = p; if (k % 4 == 0) q.resize(r() % q.size()); else for (int c = 1 + r() % 5; c > 0; --c) q[r() % q.size()] = char(r()); auto u = lz::unpack(q, s.size()); if (!u) ++refused; else if (u->size() != s.size()) bad = 1; }
    if (lz::unpack(p, s.size() - 1) || lz::unpack(p, s.size() + 1)) { printf("FAIL wrong size taken\n"); bad = 1; }
    printf("lz: %d of 4000 damaged refused, the rest had the right size\n", refused);
    for (int i = 1; i < n; ++i) { std::ifstream f(a[i], std::ios::binary); std::string d((std::istreambuf_iterator<char>(f)), {}); auto t = std::chrono::steady_clock::now(); auto q = check(d, a[i]);
        printf("lz: %zu -> %zu bytes, both ways %lld ms\n", d.size(), q.size(), (long long)std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now() - t).count()); }
    puts(bad ? "lz FAILED" : "lz fine"); return bad;
}
