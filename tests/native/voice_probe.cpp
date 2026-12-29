// The device part alone, run under Wine against a sound server of its own (voice_wine.sh). voice_probe list | voice_probe echo <seconds>
#include "../../src/native/votvmp/voice_device.hpp"
#include <cstdio>
#include <cstdlib>
#include <windows.h>
using namespace votvmp::voice;
int main(int n, char** v)
{
    Engine e; Devices d(e);
    std::string what = n > 1 ? v[1] : "list";
    if (what == "list") { for (bool mic : {true, false}) for (auto& x : d.list(mic)) printf("%s|%s|%s\n", mic ? "microphone" : "speakers", x.id.c_str(), x.name.c_str()); return 0; }
    // what the microphone hears comes out of the speakers
    e.hear_myself(true); d.start();
    int seconds = n > 2 ? atoi(v[2]) : 5; int mic = 0, out = 0; float loudest = -90;
    for (int i = 0; i < seconds * 50; ++i) { Sleep(20); mic += d.open(true); out += d.open(false); loudest = std::max(loudest, e.level()); }
    e.hear_myself(false); Sleep(300); bool shut = !d.open(true) && !d.open(false);
    printf("microphone open %d %%, speakers %d %%, loudest %.0f dB, shut afterwards %d, problems '%s' '%s', mouth to ear %.0f ms\n", mic * 2 / seconds, out * 2 / seconds, loudest, shut, d.problem(true).c_str(), d.problem(false).c_str(), e.late() * 1000);
    d.stop(); return 0;
}
