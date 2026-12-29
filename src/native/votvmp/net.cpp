#include "net.hpp"

#include <enet/enet.h>

namespace votvmp
{
    using namespace std::chrono_literals;
    using Lock = std::lock_guard<std::mutex>;
    static constexpr auto AWAY = 1s;             // the game has not polled for this long: it is busy
    static constexpr auto GONE = 4min;           // and after this long it hangs for good; the others are told by their timeout

    Net::~Net()
    {
        close();
        if (m_inited) enet_deinitialize();
    }

    bool Net::ensure_init(std::string& err)
    {
        if (m_inited) return true;
        if (enet_initialize() != 0)
        {
            err = "network unavailable";
            return false;
        }
        m_inited = true;
        return true;
    }

    bool Net::host(uint16_t port, int max_peers, std::string& err)
    {
        if (!ensure_init(err)) return false;
        close();
        ENetAddress addr{};
        addr.host = ENET_HOST_ANY;
        addr.port = port;
        m_host = enet_host_create(&addr, static_cast<size_t>(max_peers), ChanCount, 0, 0);
        if (!m_host)
        {
            err = "UDP port " + std::to_string(port) + " is unavailable or already in use";
            return false;
        }
        m_server = true;
        begin();
        return true;
    }

    bool Net::connect(const std::string& address, uint16_t port, std::string& err)
    {
        if (!ensure_init(err)) return false;
        close();
        m_host = enet_host_create(nullptr, 1, ChanCount, 0, 0);
        if (!m_host)
        {
            err = "could not create a network socket";
            return false;
        }
        ENetAddress addr{};
        if (enet_address_set_host(&addr, address.c_str()) != 0)
        {
            err = "address '" + address + "' not found";
            close();
            return false;
        }
        addr.port = port;
        ENetPeer* peer = enet_host_connect(m_host, &addr, ChanCount, 0);
        if (!peer)
        {
            err = "connection failed";
            close();
            return false;
        }
        m_server = false;
        begin();
        return true;
    }

    void Net::begin()
    {
        m_waiting.clear(); m_polled = Clock::now(); m_stop = false;
        m_thread = std::thread([this] { stand_in(); });
    }

    void Net::stand_in()
    {
        while (!m_stop)
        {
            std::this_thread::sleep_for(20ms);
            Lock lock(m_lock);
            const auto away = Clock::now() - m_polled;
            if (m_stop || !m_host || away < AWAY || away > GONE) continue;
            ENetEvent ev{};
            NetEvent e;
            while (enet_host_service(m_host, &ev, 0) > 0)
            {
                // where somebody was and what they said a while ago is of no use by the time the game is back
                const bool stale = ev.type == ENET_EVENT_TYPE_RECEIVE && !(ev.packet->flags & ENET_PACKET_FLAG_RELIABLE);
                if (stale) enet_packet_destroy(ev.packet);
                else if (translate(ev, e)) m_waiting.push_back(std::move(e));
            }
        }
    }

    void Net::close()
    {
        m_stop = true;
        if (m_thread.joinable()) m_thread.join();
        // (when the whole program is being ended the thread may have been stopped while it held the lock)
        int tries = 0;
        while (!m_lock.try_lock()) { if (++tries > 50) return; std::this_thread::sleep_for(20ms); }
        shut();
        m_lock.unlock();
    }

    void Net::shut()
    {
        m_waiting.clear();
        if (!m_host) return;
        for (auto& [id, peer] : m_peers) enet_peer_disconnect_now(peer, 0);
        enet_host_flush(m_host);
        enet_host_destroy(m_host);
        m_host = nullptr;
        m_peers.clear();
        m_server = false;
    }

    bool Net::poll(NetEvent& out)
    {
        if (!m_host) return false;
        Lock lock(m_lock);
        m_polled = Clock::now();
        if (!m_waiting.empty())
        {
            out = std::move(m_waiting.front());
            m_waiting.pop_front();
            return true;
        }
        ENetEvent ev{};
        return enet_host_service(m_host, &ev, 0) > 0 && translate(ev, out);
    }

    bool Net::translate(const ENetEvent& ev, NetEvent& out)
    {
        switch (ev.type)
        {
        case ENET_EVENT_TYPE_CONNECT: {
            int id = m_next_id++;
            ev.peer->data = reinterpret_cast<void*>(static_cast<intptr_t>(id));
            m_peers[id] = ev.peer;
            enet_peer_timeout(ev.peer, 0, 5000, 15000);
            // Never throw away movement and voices just because the way there got uneven (wireless networks): that would make it
            // worse for them, and all of it is little. Told to the other side too.
            if (m_server) enet_peer_throttle_configure(ev.peer, 5000, 2, 0);
            out = NetEvent{NetEventKind::Connect, id, 0, {}};
            return true;
        }
        case ENET_EVENT_TYPE_DISCONNECT: {
            int id = static_cast<int>(reinterpret_cast<intptr_t>(ev.peer->data));
            m_peers.erase(id);
            out = NetEvent{NetEventKind::Disconnect, id, 0, std::to_string(ev.data)};
            return true;
        }
        case ENET_EVENT_TYPE_RECEIVE: {
            int id = static_cast<int>(reinterpret_cast<intptr_t>(ev.peer->data));
            out = NetEvent{NetEventKind::Data, id, ev.channelID,
                           std::string(reinterpret_cast<const char*>(ev.packet->data), ev.packet->dataLength)};
            enet_packet_destroy(ev.packet);
            return true;
        }
        default:
            return false;
        }
    }

    bool Net::send(int peer, int channel, bool reliable, std::string_view data)
    {
        if (!m_host || channel < 0 || channel >= ChanCount) return false;
        Lock lock(m_lock);
        // voices put themselves in order again: ENet would throw away every packet that another one overtook
        const enet_uint32 how = reliable ? ENET_PACKET_FLAG_RELIABLE : channel == ChanVoice ? ENET_PACKET_FLAG_UNSEQUENCED : 0;
        ENetPacket* packet = enet_packet_create(data.data(), data.size(), how);
        if (!packet) return false;
        if (peer < 0)
        {
            enet_host_broadcast(m_host, static_cast<enet_uint8>(channel), packet);
            return true;
        }
        auto it = m_peers.find(peer);
        if (it == m_peers.end())
        {
            enet_packet_destroy(packet);
            return false;
        }
        if (enet_peer_send(it->second, static_cast<enet_uint8>(channel), packet) != 0)
        {
            enet_packet_destroy(packet);
            return false;
        }
        return true;
    }

    void Net::kick(int peer)
    {
        Lock lock(m_lock);
        auto it = m_peers.find(peer);
        if (it != m_peers.end()) enet_peer_disconnect_later(it->second, 0);
    }

    bool Net::peer_info(int peer, std::string& ip, int& rtt_ms) const
    {
        Lock lock(m_lock);
        auto it = m_peers.find(peer);
        if (it == m_peers.end()) return false;
        char buf[64]{};
        enet_address_get_host_ip(&it->second->address, buf, sizeof(buf));
        ip = buf;
        rtt_ms = static_cast<int>(it->second->roundTripTime);
        return true;
    }
}
