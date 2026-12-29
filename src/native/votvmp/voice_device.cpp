// Sound devices through WASAPI, in shared mode, so that the game and every other program keep theirs. The device's own format is
// taken as it is and brought to 48 kHz here. A device that goes away is opened again, or the new usual one instead.
#include "voice_device.hpp"

#include <windows.h>
#include <audioclient.h>
#include <avrt.h>
#include <ksmedia.h>
#include <mmdeviceapi.h>
#include <propsys.h>
#include <objbase.h>

#include <chrono>
#include <cstdio>
#include <filesystem>

namespace votvmp::voice
{
    double clock_ms() { return std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now().time_since_epoch()).count(); }

    namespace
    {
        const PROPERTYKEY FRIENDLY_NAME = {{0xa45c254e, 0xdf1c, 0x4efd, {0x80, 0x20, 0x67, 0xd1, 0x46, 0xa8, 0x50, 0xe0}}, 14};
        template <typename T> struct Com
        {
            T* p{};
            Com() = default; Com(const Com&) = delete; Com& operator=(const Com&) = delete;
            ~Com() { reset(); }
            void reset() { if (p) p->Release(); p = nullptr; }
            T* operator->() const { return p; }
            explicit operator bool() const { return p != nullptr; }
        };
        struct Apartment { bool ok; Apartment() : ok(SUCCEEDED(CoInitializeEx(nullptr, COINIT_MULTITHREADED))) {} ~Apartment() { if (ok) CoUninitialize(); } };
        std::string narrow(const wchar_t* w)
        {
            int n = w ? WideCharToMultiByte(CP_UTF8, 0, w, -1, nullptr, 0, nullptr, nullptr) : 0; if (n <= 1) return {};
            std::string s(static_cast<size_t>(n - 1), 0); WideCharToMultiByte(CP_UTF8, 0, w, -1, s.data(), n, nullptr, nullptr); return s;
        }
        std::wstring widen(const std::string& s)
        {
            int n = MultiByteToWideChar(CP_UTF8, 0, s.c_str(), -1, nullptr, 0); if (n <= 1) return {};
            std::wstring w(static_cast<size_t>(n - 1), 0); MultiByteToWideChar(CP_UTF8, 0, s.c_str(), -1, w.data(), n); return w;
        }

        enum class Sample { Float, Int16, Int24, Int32, Unknown };
        Sample kind_of(const WAVEFORMATEX* f)
        {
            WORD tag = f->wFormatTag; bool fp = tag == WAVE_FORMAT_IEEE_FLOAT;
            if (tag == WAVE_FORMAT_EXTENSIBLE) fp = reinterpret_cast<const WAVEFORMATEXTENSIBLE*>(f)->SubFormat == KSDATAFORMAT_SUBTYPE_IEEE_FLOAT;
            if (fp) return f->wBitsPerSample == 32 ? Sample::Float : Sample::Unknown;
            return f->wBitsPerSample == 16 ? Sample::Int16 : f->wBitsPerSample == 24 ? Sample::Int24 : f->wBitsPerSample == 32 ? Sample::Int32 : Sample::Unknown;
        }
        float get(const BYTE* p, Sample k)
        {
            switch (k)
            {
            case Sample::Float: { float v; std::memcpy(&v, p, 4); return v; }
            case Sample::Int16: { int16_t v; std::memcpy(&v, p, 2); return v / 32768.0f; }
            case Sample::Int24: return static_cast<float>((static_cast<int32_t>(p[0] << 8 | p[1] << 16 | static_cast<uint32_t>(p[2]) << 24)) / 2147483648.0);
            case Sample::Int32: { int32_t v; std::memcpy(&v, p, 4); return static_cast<float>(v / 2147483648.0); }
            default: return 0;
            }
        }
        void put(BYTE* p, Sample k, float v)
        {
            v = std::clamp(v, -1.0f, 1.0f);
            switch (k)
            {
            case Sample::Float: std::memcpy(p, &v, 4); break;
            case Sample::Int16: { int16_t i = static_cast<int16_t>(v * 32767); std::memcpy(p, &i, 2); break; }
            case Sample::Int24: { int32_t i = static_cast<int32_t>(v * 8388607); p[0] = BYTE(i); p[1] = BYTE(i >> 8); p[2] = BYTE(i >> 16); break; }
            case Sample::Int32: { int32_t i = static_cast<int32_t>(v * 2147483000.0); std::memcpy(p, &i, 4); break; }
            default: break;
            }
        }

        std::string name_of(IMMDevice* d)
        {
            Com<IPropertyStore> p; PROPVARIANT v; PropVariantInit(&v); std::string s;
            if (SUCCEEDED(d->OpenPropertyStore(STGM_READ, &p.p)) && SUCCEEDED(p->GetValue(FRIENDLY_NAME, &v)) && v.vt == VT_LPWSTR) s = narrow(v.pwszVal);
            PropVariantClear(&v); return s;
        }
        // On Linux (Wine, Proton) a computer without a microphone offers what its speakers play as one. Everybody would hear themselves.
        bool listens_to_speakers(const std::string& name) { return name.rfind("Monitor of ", 0) == 0; }

        bool find(IMMDeviceEnumerator* all, bool microphone, const std::string& id, Com<IMMDevice>& d)
        {
            if (!id.empty())
            {
                DWORD state = 0;
                if (SUCCEEDED(all->GetDevice(widen(id).c_str(), &d.p)) && SUCCEEDED(d->GetState(&state)) && state == DEVICE_STATE_ACTIVE) return true;
                d.reset();                                            // not plugged in: the usual one meanwhile
            }
            // the one for talking where Windows has one set, else the one for everything
            EDataFlow flow = microphone ? eCapture : eRender;
            for (ERole role : {microphone ? eCommunications : eConsole, eConsole})
            {
                d.reset();
                if (SUCCEEDED(all->GetDefaultAudioEndpoint(flow, role, &d.p)) && !(microphone && listens_to_speakers(name_of(d.p)))) return true;
            }
            d.reset(); return false;
        }
        std::string id_of(IMMDevice* d) { LPWSTR w = nullptr; if (FAILED(d->GetId(&w))) return {}; std::string s = narrow(w); CoTaskMemFree(w); return s; }
    }

    void Devices::tell(bool microphone, const std::string& what) { std::lock_guard l(m_lock); m_problem[microphone] = what; }
    std::string Devices::problem(bool microphone) { std::lock_guard l(m_lock); return m_problem[microphone]; }
    void Devices::choose(bool microphone, const std::string& id)
    {
        std::lock_guard l(m_lock);
        if (m_choice[microphone] != id) { m_choice[microphone] = id; m_again[microphone] = true; }
    }

    std::vector<Device> Devices::list(bool microphone)
    {
        std::vector<Device> v;
        if (m_fake) return v;
        std::thread([&] {                                             // the game's thread has COM set up its own way
            Apartment com; Com<IMMDeviceEnumerator> all; Com<IMMDeviceCollection> some; UINT n = 0;
            if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, __uuidof(IMMDeviceEnumerator), reinterpret_cast<void**>(&all.p)))) return;
            if (FAILED(all->EnumAudioEndpoints(microphone ? eCapture : eRender, DEVICE_STATE_ACTIVE, &some.p)) || FAILED(some->GetCount(&n))) return;
            for (UINT i = 0; i < n && i < 32; ++i)
            {
                Com<IMMDevice> d; if (FAILED(some->Item(i, &d.p))) continue;
                Device one{id_of(d.p), name_of(d.p)};
                if (microphone && listens_to_speakers(one.name)) continue;
                if (one.name.empty()) one.name = "Unnamed device";
                if (!one.id.empty()) v.push_back(one);
            }
        }).join();
        return v;
    }

    void Devices::start()
    {
        if (m_running) return;
        m_running = true; m_stop = false;
        if (m_fake) { m_threads[0] = std::thread([this] { run_files(); }); return; }
        m_threads[0] = std::thread([this] { run(false); });
        m_threads[1] = std::thread([this] { run(true); });
    }
    void Devices::stop()
    {
        m_stop = true;
        for (auto& t : m_threads) if (t.joinable()) t.join();
        m_running = false;
    }

    void Devices::run(bool microphone)
    {
        Apartment com;
        std::atomic<bool>& is_open = microphone ? m_mic_open : m_out_open;
        auto wanted = [&] { return microphone ? m_engine.wants_microphone() : m_engine.wants_speakers(); };
        const char* none = microphone ? "No input device found." : "No output device found.";
        const char* refused = microphone ? "Input device unavailable. Check the microphone permissions in Windows." : "Output device unavailable.";
        auto rest = [&](int ms) { for (int i = 0; i < ms / 20 && !m_stop && !m_again[microphone]; ++i) Sleep(20); };
        while (!m_stop)
        {
            if (!wanted()) { tell(microphone, ""); Sleep(20); continue; }
            m_again[microphone] = false;
            std::string id; { std::lock_guard l(m_lock); id = m_choice[microphone]; }
            Com<IMMDeviceEnumerator> all; Com<IMMDevice> device; Com<IAudioClient> client;
            if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, __uuidof(IMMDeviceEnumerator), reinterpret_cast<void**>(&all.p))) || !find(all.p, microphone, id, device)) { tell(microphone, none); rest(2000); continue; }
            std::string opened = id_of(device.p);
            WAVEFORMATEX* format = nullptr; HANDLE event = CreateEventW(nullptr, FALSE, FALSE, nullptr);
            Com<IAudioCaptureClient> in; Com<IAudioRenderClient> out; UINT32 size = 0;
            bool ok = SUCCEEDED(device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr, reinterpret_cast<void**>(&client.p))) && SUCCEEDED(client->GetMixFormat(&format)) && kind_of(format) != Sample::Unknown &&
                      SUCCEEDED(client->Initialize(AUDCLNT_SHAREMODE_SHARED, AUDCLNT_STREAMFLAGS_EVENTCALLBACK, 600000, 0, format, nullptr)) && SUCCEEDED(client->SetEventHandle(event)) && SUCCEEDED(client->GetBufferSize(&size)) &&
                      (microphone ? SUCCEEDED(client->GetService(__uuidof(IAudioCaptureClient), reinterpret_cast<void**>(&in.p))) : SUCCEEDED(client->GetService(__uuidof(IAudioRenderClient), reinterpret_cast<void**>(&out.p))));
            if (ok)
            {
                const Sample kind = kind_of(format); const int channels = format->nChannels, step = format->nBlockAlign, width = format->wBitsPerSample / 8;
                Resampler to[2]; for (auto& r : to) microphone ? r.rates(format->nSamplesPerSec, RATE) : r.rates(RATE, format->nSamplesPerSec);
                DWORD task = 0; HANDLE boosted = AvSetMmThreadCharacteristicsW(L"Pro Audio", &task);
                float frame[FRAME]; int have = 0; std::vector<float> mono, ready[2]; float both[FRAME * 2], one[FRAME], some[2048];
                // what is played is made 20 ms at a time and waits here, a little ahead of what the device asks for
                const UINT32 ahead = std::min<UINT32>(size, format->nSamplesPerSec / 25);
                auto fill = [&]() -> HRESULT {
                    UINT32 used = 0; HRESULT h = client->GetCurrentPadding(&used); if (FAILED(h)) return h;
                    if (used >= ahead) return S_OK;
                    UINT32 room = ahead - used;
                    while (ready[0].size() < room)
                    {
                        m_engine.render(both, clock_ms());
                        for (int c = 0; c < 2; ++c) { for (int i = 0; i < FRAME; ++i) one[i] = both[2 * i + c]; to[c].push(one, FRAME); int k; while ((k = to[c].pull(some, 2048)) > 0) ready[c].insert(ready[c].end(), some, some + k); }
                    }
                    BYTE* p = nullptr; if (FAILED(h = out->GetBuffer(room, &p))) return h;
                    std::memset(p, 0, static_cast<size_t>(room) * step);
                    for (UINT32 i = 0; i < room; ++i)
                    {
                        if (channels == 1) put(p + i * step, kind, (ready[0][i] + ready[1][i]) * 0.5f);
                        else for (int c = 0; c < 2; ++c) put(p + i * step + c * width, kind, ready[c][i]);
                    }
                    for (auto& r : ready) r.erase(r.begin(), r.begin() + room);
                    return out->ReleaseBuffer(room, 0);
                };
                HRESULT h = microphone ? S_OK : fill();
                if (REFERENCE_TIME t = 0; !microphone && SUCCEEDED(client->GetStreamLatency(&t))) for (int i = 0; i < 100; ++i) m_engine.late(false, t * 1e-7f + static_cast<float>(ahead) / format->nSamplesPerSec);
                if (SUCCEEDED(h)) h = client->Start();
                if (SUCCEEDED(h)) { is_open = true; tell(microphone, ""); }
                double looked = clock_ms(), heard = looked;
                while (SUCCEEDED(h) && !m_stop && !m_again[microphone] && wanted())
                {
                    WaitForSingleObject(event, 20);                   // some drivers never call: then every 20 ms
                    if (!microphone) h = fill();
                    else
                    {
                        UINT32 next = 0;
                        while (SUCCEEDED(h = in->GetNextPacketSize(&next)) && next > 0)
                        {
                            BYTE* p = nullptr; UINT32 n = 0; DWORD flags = 0;
                            UINT64 when = 0; if (FAILED(h = in->GetBuffer(&p, &n, &flags, nullptr, &when))) break;
                            if (when && !(flags & AUDCLNT_BUFFERFLAGS_TIMESTAMP_ERROR)) { LARGE_INTEGER t, f; QueryPerformanceCounter(&t); QueryPerformanceFrequency(&f); m_engine.late(true, static_cast<float>(static_cast<double>(t.QuadPart) / f.QuadPart - when * 1e-7)); }
                            mono.assign(n, 0.0f);
                            // the first two channels; more are other microphones of the same device
                            if (!(flags & AUDCLNT_BUFFERFLAGS_SILENT)) for (UINT32 i = 0; i < n; ++i) { float v = get(p + i * step, kind); if (channels > 1) { float w = get(p + i * step + width, kind); v = (v + w) * 0.5f; } mono[i] = v; }
                            if (FAILED(h = in->ReleaseBuffer(n))) break;
                            to[0].push(mono.data(), static_cast<int>(n)); int k;
                            while ((k = to[0].pull(frame + have, FRAME - have)) > 0) { have += k; if (have == FRAME) { m_engine.captured(frame); have = 0; heard = clock_ms(); } }
                        }
                    }
                    double now = clock_ms();
                    if (microphone && now - heard > 3000) break;      // a dead device: open it anew
                    if (now - looked > 2000)                          // has the player chosen another one in Windows, or plugged theirs in again
                    {
                        looked = now; Com<IMMDevice> d;
                        if (find(all.p, microphone, id, d) && id_of(d.p) != opened) break;
                    }
                }
                is_open = false; client->Stop();
                if (microphone) m_engine.microphone_gone();
                if (boosted) AvRevertMmThreadCharacteristics(boosted);
                if (FAILED(h)) { tell(microphone, refused); rest(500); }
            }
            else { tell(microphone, refused); rest(2000); }
            in.reset(); out.reset(); client.reset();
            if (format) CoTaskMemFree(format);
            CloseHandle(event);
        }
    }

    // Tests: the microphone reads a file over and over, the loudspeakers write one, at the pace of the clock.
    void Devices::run_files()
    {
        FILE* in = m_mic_file.empty() ? nullptr : _wfopen(std::filesystem::u8path(m_mic_file).c_str(), L"rb");
        FILE* out = m_out_file.empty() ? nullptr : _wfopen(std::filesystem::u8path(m_out_file).c_str(), L"wb");
        if (!m_mic_file.empty() && !in) tell(true, "No input device found.");
        double next = clock_ms();
        while (!m_stop)
        {
            double now = clock_ms();
            if (now < next) { Sleep(static_cast<DWORD>(std::min(10.0, next - now + 1))); continue; }
            if (now - next > 500) next = now;                         // the whole computer stood still
            next += 20;
            m_mic_open = in && m_engine.wants_microphone();
            if (m_mic_open)
            {
                float s[FRAME]; size_t n = fread(s, sizeof(float), FRAME, in);
                if (n < FRAME) { fseek(in, 0, SEEK_SET); if (fread(s + n, sizeof(float), FRAME - n, in) < FRAME - n) std::fill(s + n, s + FRAME, 0.0f); }
                m_engine.captured(s);
            }
            else m_engine.microphone_gone();
            float s[2 * FRAME]{};
            if (m_engine.wants_speakers()) m_engine.render(s, now);
            if (out) { fwrite(s, sizeof(float), 2 * FRAME, out); if (static_cast<long long>(next / 20) % 25 == 0) fflush(out); }
        }
        if (in) fclose(in);
        if (out) fclose(out);
    }
}
