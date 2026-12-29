#pragma once
// Thin ENet wrapper: one host (server or client), integer peer ids, polled from the game thread.
// The game stands still for up to a minute while it loads a world. A thread of its own answers the network meanwhile, so nobody
// is taken for gone; what must not be lost waits in line until the game polls again.
#include <atomic>
#include <chrono>
#include <cstdint>
#include <deque>
#include <mutex>
#include <string>
#include <string_view>
#include <thread>
#include <unordered_map>

struct _ENetHost;
struct _ENetPeer;
struct _ENetEvent;

namespace votvmp
{
    enum class NetEventKind : int { None = 0, Connect = 1, Disconnect = 2, Data = 3 };

    // Channel layout shared by host and clients (see docs/protocol.md).
    enum : uint8_t { ChanControl = 0, ChanState = 1, ChanFile = 2, ChanVoice = 3, ChanCount = 4 };

    struct NetEvent
    {
        NetEventKind kind{NetEventKind::None};
        int peer{0};
        int channel{0};
        std::string data;
    };

    class Net
    {
      public:
        ~Net();
        bool host(uint16_t port, int max_peers, std::string& err);
        bool connect(const std::string& address, uint16_t port, std::string& err);
        void close();
        bool poll(NetEvent& out);
        bool send(int peer, int channel, bool reliable, std::string_view data); // peer < 0: everyone
        void kick(int peer);
        bool peer_info(int peer, std::string& ip, int& rtt_ms) const;
        bool active() const { return m_host != nullptr; }   // m_host changes on the game thread only
        bool is_server() const { return m_server; }

      private:
        using Clock = std::chrono::steady_clock;
        bool ensure_init(std::string& err);
        bool translate(const _ENetEvent& ev, NetEvent& out);
        void begin();                               // starts the thread for the host just made
        void stand_in();                            // the thread
        void shut();                                // close() without the lock
        _ENetHost* m_host{};
        bool m_server{};
        bool m_inited{};
        int m_next_id{1};
        std::unordered_map<int, _ENetPeer*> m_peers;
        mutable std::mutex m_lock;            // over everything above and below
        std::deque<NetEvent> m_waiting;
        Clock::time_point m_polled{};
        std::atomic<bool> m_stop{};
        std::thread m_thread;
    };
    void net_quit();                                // the game is closing: ends the connection of this copy (dllmain.cpp)
}
