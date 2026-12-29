// Two ends of the connection, one of which stops polling for longer than the timeout, as the game does while it loads a world.
#include "../../src/native/votvmp/net.hpp"
#include <cstdio>
#include <cstdlib>
using namespace votvmp; using namespace std::chrono_literals;
static void nap(int ms) { std::this_thread::sleep_for(std::chrono::milliseconds(ms)); }
#define CHECK(x) if (!(x)) { printf("FAILED line %d: %s\n", __LINE__, #x); exit(1); }
int main()
{
    Net a, b, c; std::string err; NetEvent e;
    CHECK(a.host(7893, 8, err)); CHECK(b.connect("127.0.0.1", 7893, err)); CHECK(c.connect("127.0.0.1", 7893, err));
    int joined = 0, bs = 0, cs = 0;
    for (int i = 0; i < 200 && (joined < 2 || !bs || !cs); i++) { while (a.poll(e)) joined += e.kind == NetEventKind::Connect; while (b.poll(e)) bs = e.peer; while (c.poll(e)) cs = e.peer; nap(10); }
    CHECK(joined == 2 && bs && cs);
    // b stands still; a and c go on, and 400 lines that must arrive are said meanwhile, among many that need not
    for (int i = 0; i < 1900; i++)
    {
        while (a.poll(e)) CHECK(e.kind != NetEventKind::Disconnect);
        while (c.poll(e)) CHECK(e.kind != NetEventKind::Disconnect);
        a.send(-1, ChanState, false, "place"); a.send(-1, ChanVoice, false, "voice");
        if (i % 4 == 0 && i < 1600) a.send(-1, ChanControl, true, "line " + std::to_string(i / 4));
        nap(10);
    }
    int lines = 0, stale = 0; e = {};
    while (b.poll(e)) { CHECK(e.kind == NetEventKind::Data); if (e.channel == ChanControl) { CHECK(e.data == "line " + std::to_string(lines)); lines++; } else stale++; }
    CHECK(lines == 400); CHECK(stale < 100);
    // the host stands still, the others go on
    for (int i = 0; i < 1900; i++)
    {
        while (b.poll(e)) CHECK(e.kind != NetEventKind::Disconnect);
        while (c.poll(e)) CHECK(e.kind != NetEventKind::Disconnect);
        if (i == 900) b.send(bs, ChanControl, true, "still here");
        nap(10);
    }
    bool heard = false; while (a.poll(e)) { CHECK(e.kind != NetEventKind::Disconnect); heard |= e.data == "still here"; } CHECK(heard);
    // leaving is still told at once, and closing and opening again works
    b.close(); bool gone = false; for (int i = 0; i < 100 && !gone; i++) { while (a.poll(e)) gone |= e.kind == NetEventKind::Disconnect; nap(10); } CHECK(gone);
    for (int i = 0; i < 50; i++) { a.close(); CHECK(a.host(7893, 8, err)); }
    puts("net: all fine"); return 0;
}
