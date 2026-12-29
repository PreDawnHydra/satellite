#pragma once
// Microphone and loudspeakers, each on a thread of its own. Windows only (voice_device.cpp).
#include <atomic>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "voice_engine.hpp"

namespace votvmp::voice
{
    struct Device { std::string id, name; };                          // id: Windows' own, kept in the settings; empty = the usual one

    class Devices
    {
      public:
        explicit Devices(Engine& e) : m_engine(e) {}
        ~Devices() { stop(); }
        void start();                                                 // threads; a device is only opened while the engine wants it
        void stop();
        void choose(bool microphone, const std::string& id);
        std::vector<Device> list(bool microphone);                    // asks Windows: not every frame
        // What is wrong, in plain words, or empty.
        std::string problem(bool microphone);
        bool open(bool microphone) const { return microphone ? m_mic_open : m_out_open; }
        // For tests: a file (raw, 48 kHz, 32 bit float; microphone 1, loudspeakers 2 channels) instead of each device. No sound device is touched then.
        void files(const std::string& microphone, const std::string& speakers) { m_mic_file = microphone; m_out_file = speakers; m_fake = true; }

      private:
        void run(bool microphone);
        void run_files();
        void tell(bool microphone, const std::string& what);
        Engine& m_engine;
        std::thread m_threads[2];
        std::atomic<bool> m_stop{false}, m_mic_open{false}, m_out_open{false}, m_again[2]{};
        std::mutex m_lock;
        std::string m_choice[2], m_problem[2], m_mic_file, m_out_file;
        bool m_fake{false}, m_running{false};
    };
    double clock_ms();
}
