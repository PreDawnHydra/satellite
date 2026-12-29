#include "fitting.hpp"
#include "reflect.hpp"

#include <atomic>
#include <chrono>
#include <cstdio>
#include <filesystem>
#include <memory>
#include <mutex>

#include "fit.hpp"
#include "fit_reference.hpp"

// The last step of an animation is its root node. Its routine for working out the pose is replaced, for the bodies of
// players only, by one that calls the original and then fits the result. It runs on the engine's worker threads, before
// the pack's own hair and cloth, so these swing from the fitted body. Nothing of the game's shared code is changed: each
// such node gets a copy of its table of routines with one entry exchanged.
namespace
{
    constexpr int EVALUATE = 3, ENTRIES = 40;                                  // place of the routine in the table (engine 4.27)
    constexpr uint8_t EVALUATE_CODE[] = {0x48, 0x8B, 0x49, 0x18, 0x48, 0x85, 0xC9, 0x74};       // how the original begins
    struct FTr { float q[4], p[4], s[4]; };                                    // FTransform
    struct PoseContext { void* proxy; FTr* bones; int32_t count, room; void* container; };       // start of FPoseContext
    struct Container { const uint16_t* bone; int32_t count, room; };            // start of FBoneContainer: which joint of the model each place in the pose is

    UObject* object_arg(const Lua& l) { return reinterpret_cast<UObject*>(l.get_integer()); }

    using Evaluate = void (*)(void*, PoseContext*);
    struct Worn
    {
        std::shared_ptr<const fit::Fit> fit;
        std::atomic<bool> on{true}, grips{false};
        std::atomic<float> grip[6] = {}, stoop{0}, low{0}, air{0}, floor{0};
        std::atomic<bool> chair{false};
        std::atomic<int> way{0}; std::atomic<float> rung{0}, spacing{55}, haste{0}, seat{-1000}, edge{-1000};      // 1 = climbs, 2 = swims
        std::mutex told; fit::Gait gait;                                       // what it was told in this frame
        std::atomic<int> landings{0}, side{0}; std::atomic<float> weight{0};   // what its feet did
        Evaluate original = nullptr;
        std::vector<int> place, bones_seen;                                    // where each joint is in the pose, -1 = left out (hidden ones are)
        fit::Memory memory;                                                    // one body is worked on by one thread at a time
        std::chrono::steady_clock::time_point last{}; int64_t film = 0;
        void* table[ENTRIES + 3] = {};                                         // [0] this, [1] type information, [2..] routines
    };
    std::unordered_map<std::string, std::shared_ptr<const fit::Fit>> g_fits;      // by name of the skin; empty = no fit possible
    std::atomic<FILE*> g_record{nullptr};
    std::atomic<int> g_record_left{0};
    std::atomic<uint64_t> g_time{0}, g_times{0};
    std::atomic<int> g_other{0};
    std::atomic<int64_t> g_film{0};                                           // for tests: the time, when it goes by the picture

    void evaluate(void* node, PoseContext* out)
    {
        Worn* w = static_cast<Worn*>((*static_cast<void***>(node))[-2]);
        w->original(node, out);
        if (!w->on.load(std::memory_order_acquire)) return;
        const fit::Fit& f = *w->fit; FTr* b = out->bones;
        const Container* k = static_cast<const Container*>(out->container);
        if (!b || out->count > f.bones.count || out->count < 20 || out->room < out->count || (out->count != f.bones.count && (!k || !k->bone || k->count != out->count))) { g_other.fetch_add(1, std::memory_order_relaxed); return; }
        const bool whole = out->count == f.bones.count;
        if (!whole)
        {
            bool same = int(w->bones_seen.size()) == out->count; for (int i = 0; same && i < out->count; ++i) same = w->bones_seen[i] == k->bone[i];
            if (!same)
            {
                w->bones_seen.assign(k->bone, k->bone + out->count); w->place.assign(f.bones.count, -1);
                for (int i = 0; i < out->count; ++i) if (w->bones_seen[i] < f.bones.count) w->place[w->bones_seen[i]] = i;
            }
            for (int part : {fit::PELVIS, fit::CHEST, fit::THIGH_R, fit::SHIN_R, fit::FOOT_R, fit::THIGH_L, fit::SHIN_L, fit::FOOT_L}) if (w->place[f.bones.part[part]] < 0) { g_other.fetch_add(1, std::memory_order_relaxed); return; }
        }
        if (int left = g_record_left.load(std::memory_order_relaxed); left > 0 && whole)
            if (FILE* r = g_record.load())
            {
                for (int i = 0; i < out->count; ++i) { float v[10] = {b[i].q[0], b[i].q[1], b[i].q[2], b[i].q[3], b[i].p[0], b[i].p[1], b[i].p[2], b[i].s[0], b[i].s[1], b[i].s[2]}; fwrite(v, 4, 10, r); }
                if (g_record_left.fetch_sub(1) == 1) { g_record = nullptr; fclose(r); }
            }
        auto t0 = std::chrono::steady_clock::now();
        const int64_t film = g_film.load(std::memory_order_relaxed);
        float seconds = film ? float(film - w->film) / 1000 : std::chrono::duration<float>(t0 - w->last).count(); w->last = t0; w->film = film;
        w->memory.grips = w->grips.load(std::memory_order_acquire);
        if (w->memory.grips) for (int i = 0; i < 2; ++i) w->memory.grip[i] = {w->grip[3 * i], w->grip[3 * i + 1], w->grip[3 * i + 2]};
        w->memory.chair = w->chair.load(std::memory_order_relaxed); w->memory.floor = w->floor.load(std::memory_order_relaxed);
        const int way = w->way.load(std::memory_order_acquire);
        w->memory.climb = way == 1; w->memory.rung = w->rung; w->memory.spacing = w->spacing;
        if ((w->memory.swim = way == 2)) w->memory.stroke = std::fmod(w->memory.stroke + std::min(seconds, 0.5f) * w->haste, 1000.f), w->memory.level = w->rung;
        w->memory.stoop = w->stoop.load(std::memory_order_relaxed);
        if (float to = w->low.load(std::memory_order_relaxed); true) w->memory.low += (to - w->memory.low) * (1 - std::exp(-std::min(seconds, 0.5f) / 0.15f));
        if (float to = w->air.load(std::memory_order_relaxed); true) w->memory.air += (to - w->memory.air) * (1 - std::exp(-std::min(seconds, 0.5f) / 0.06f));
        w->memory.seat = w->seat.load(std::memory_order_relaxed); w->memory.edge = w->edge.load(std::memory_order_relaxed);
        {
            std::lock_guard lock(w->told); auto& g = w->memory.gait; const auto& t = w->gait;
            g.on = t.on; g.x = t.x; g.y = t.y; g.turn = t.turn; g.scale = t.scale; g.vx = t.vx; g.vy = t.vy; g.twist = t.twist;
        }
        fit::pose(f, w->memory, seconds, [&](int j)
            {
                const int i = whole ? j : w->place[j]; if (i < 0) return f.bones.usual[j];
                return fit::Tr{{b[i].q[0], b[i].q[1], b[i].q[2], b[i].q[3]}, {b[i].p[0], b[i].p[1], b[i].p[2]}, b[i].s[0]};
            },
            [&](int j, const fit::Tr& t)
            {
                const int i = whole ? j : w->place[j]; if (i < 0 || !std::isfinite(t.p.x + t.p.y + t.p.z + t.q.x + t.q.y + t.q.z + t.q.w)) return;
                b[i].q[0] = t.q.x; b[i].q[1] = t.q.y; b[i].q[2] = t.q.z; b[i].q[3] = t.q.w; b[i].p[0] = t.p.x; b[i].p[1] = t.p.y; b[i].p[2] = t.p.z;
            });
        if (const auto& g = w->memory.gait; g.landings != w->landings) { w->side = g.side; w->weight = g.weight; w->landings = g.landings; }
        g_time += uint64_t(std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now() - t0).count()); ++g_times;
    }
}

namespace votvmp
{
    void register_fit_api(const Lua& lua)
    {
        // VotVMPFit_Load(skin, pack file, asset inside without its ending) -> "" or why this model cannot be fitted
        lua.register_function("VotVMPFit_Load", [](const Lua& l) -> int {
            std::string skin(l.get_string()), path(l.get_string()), asset(l.get_string()), why;
            if (auto it = g_fits.find(skin); it == g_fits.end())
            {
                std::shared_ptr<const fit::Fit> made;
                try
                {
                    skinmesh::Pak pack(std::filesystem::path(to_wide(path)));
                    made = std::make_shared<const fit::Fit>(fit::make(skinmesh::parse(pack.read(asset + ".uasset"), pack.read(asset + ".uexp")), fit::reference()));
                    if (!made->arms && !made->legs) { made = nullptr; why = "its limbs could not be told apart"; }
                }
                catch (const std::exception& e) { why = e.what(); made = nullptr; }
                g_fits[skin] = made;
            }
            else if (!it->second) why = "cannot be fitted";
            l.set_string(why);
            return 1;
        });
        // VotVMPFit_Pace(skin or "") -> how much quicker than the game's character this one has to step, by its build
        lua.register_function("VotVMPFit_Pace", [](const Lua& l) -> int {
            auto it = g_fits.find(std::string(l.get_string())); l.set_number(it != g_fits.end() && it->second ? it->second->shape.pace : 1.0); return 1;
        });
        // VotVMPFit_Wear(address of the mesh component, skin or "") -> worn. To be called again whenever its animation is set anew.
        lua.register_function("VotVMPFit_Wear", [](const Lua& l) -> int {
            UObject* mesh = object_arg(l); std::string skin(l.get_string()); bool ok = false;
            auto** anim = mesh ? mesh->GetValuePtrByPropertyNameInChain<UObject*>(L"AnimScriptInstance") : nullptr;
            void*** node = anim && *anim ? reinterpret_cast<void***>((*anim)->GetValuePtrByPropertyNameInChain<uint8_t>(L"AnimGraphNode_Root")) : nullptr;
            if (node && *node)
            {
                void** table = *node; auto it = g_fits.find(skin); auto fit = it == g_fits.end() ? nullptr : it->second;
                Worn* worn = table[EVALUATE] == reinterpret_cast<void*>(&evaluate) ? static_cast<Worn*>(table[-2]) : nullptr;
                if (worn) { worn->on.store(false, std::memory_order_release); *node = static_cast<void**>(worn->table[ENTRIES + 2]); table = *node; }
                if (fit && std::memcmp(table[EVALUATE], EVALUATE_CODE, sizeof EVALUATE_CODE) == 0)
                {
                    Worn* w = new Worn;                                       // stays: a worker may still be in it, and bodies are few
                    w->fit = fit; w->original = reinterpret_cast<Evaluate>(table[EVALUATE]);
                    w->table[0] = w; w->table[1] = table[-1]; for (int i = 0; i < ENTRIES; ++i) w->table[2 + i] = table[i];
                    w->table[2 + EVALUATE] = reinterpret_cast<void*>(&evaluate); w->table[ENTRIES + 2] = table;
                    *node = w->table + 2; ok = true;
                }
            }
            l.set_bool(ok);
            return 1;
        });
        // VotVMPFit_Grips(address of the mesh component, yes, right x y z, left x y z)      the hands hold something, places in the
        // space of the mesh component
        lua.register_function("VotVMPFit_Grips", [](const Lua& l) -> int {
            UObject* mesh = object_arg(l); bool yes = l.get_bool(); float v[6] = {};
            if (yes) for (float& f : v) f = static_cast<float>(l.get_number());
            auto** anim = mesh ? mesh->GetValuePtrByPropertyNameInChain<UObject*>(L"AnimScriptInstance") : nullptr;
            void*** node = anim && *anim ? reinterpret_cast<void***>((*anim)->GetValuePtrByPropertyNameInChain<uint8_t>(L"AnimGraphNode_Root")) : nullptr;
            if (node && *node && (*node)[EVALUATE] == reinterpret_cast<void*>(&evaluate))
            {
                Worn* w = static_cast<Worn*>((*node)[-2]); for (int i = 0; i < 6; ++i) w->grip[i] = v[i];
                w->grips.store(yes, std::memory_order_release);
            }
            return 0;
        });
        // VotVMPFit_Stance(address of the mesh component, crouched 0..1, in the air 0..1, under something low 0..1)
        lua.register_function("VotVMPFit_Stance", [](const Lua& l) -> int {
            UObject* mesh = object_arg(l); float stoop = static_cast<float>(l.get_number()), air = static_cast<float>(l.get_number()), low = static_cast<float>(l.get_number());
            auto** anim = mesh ? mesh->GetValuePtrByPropertyNameInChain<UObject*>(L"AnimScriptInstance") : nullptr;
            void*** node = anim && *anim ? reinterpret_cast<void***>((*anim)->GetValuePtrByPropertyNameInChain<uint8_t>(L"AnimGraphNode_Root")) : nullptr;
            if (node && *node && (*node)[EVALUATE] == reinterpret_cast<void*>(&evaluate)) { Worn* w = static_cast<Worn*>((*node)[-2]); w->stoop = stoop; w->air = air; w->low = low; }
            return 0;
        });
        // VotVMPFit_Way(address of the mesh component, 0 = on foot, 1 = climbs, 2 = swims, rungs below the soles or strokes a second, height
        // between two rungs or how flat 0..1)
        lua.register_function("VotVMPFit_Way", [](const Lua& l) -> int {
            UObject* mesh = object_arg(l); int way = static_cast<int>(l.get_integer()); float a = static_cast<float>(l.get_number()), b = static_cast<float>(l.get_number());
            auto** anim = mesh ? mesh->GetValuePtrByPropertyNameInChain<UObject*>(L"AnimScriptInstance") : nullptr;
            void*** node = anim && *anim ? reinterpret_cast<void***>((*anim)->GetValuePtrByPropertyNameInChain<uint8_t>(L"AnimGraphNode_Root")) : nullptr;
            if (node && *node && (*node)[EVALUATE] == reinterpret_cast<void*>(&evaluate))
            {
                Worn* w = static_cast<Worn*>((*node)[-2]);
                if (way == 1) { w->rung = a; w->spacing = b; } else { w->haste = a; w->rung = b; }
                w->way.store(way, std::memory_order_release);
            }
            return 0;
        });
        // VotVMPFit_Gait(address of the mesh component, yes, x y of its place, turn of its x axis, size, vx vy, how far it looks to the side) ->
        // how often a foot has landed, which one last (0 = right), how hard (0..1); angles in degrees
        lua.register_function("VotVMPFit_Gait", [](const Lua& l) -> int {
            UObject* mesh = object_arg(l); bool yes = l.get_bool(); float v[7] = {}; for (float& f : v) f = static_cast<float>(l.get_number());
            auto** anim = mesh ? mesh->GetValuePtrByPropertyNameInChain<UObject*>(L"AnimScriptInstance") : nullptr;
            void*** node = anim && *anim ? reinterpret_cast<void***>((*anim)->GetValuePtrByPropertyNameInChain<uint8_t>(L"AnimGraphNode_Root")) : nullptr;
            if (!node || !*node || (*node)[EVALUATE] != reinterpret_cast<void*>(&evaluate)) return 0;
            Worn* w = static_cast<Worn*>((*node)[-2]);
            { std::lock_guard lock(w->told); auto& g = w->gait; g.on = yes; g.x = v[0]; g.y = v[1]; g.turn = v[2] * 0.0174532925f; g.scale = v[3] > 0 ? v[3] : 1; g.vx = v[4]; g.vy = v[5]; g.twist = v[6] * 0.0174532925f; }
            l.set_integer(w->landings); l.set_integer(w->side); l.set_number(w->weight); return 3;
        });
        // VotVMPFit_Chair(address of the mesh component, yes, height of the floor in the space of the component, height of the seat or below
        // -900, how far ahead of the component it ends or below -900)
        lua.register_function("VotVMPFit_Chair", [](const Lua& l) -> int {
            UObject* mesh = object_arg(l); bool yes = l.get_bool(); float floor = static_cast<float>(l.get_number()), seat = static_cast<float>(l.get_number()), edge = static_cast<float>(l.get_number());
            auto** anim = mesh ? mesh->GetValuePtrByPropertyNameInChain<UObject*>(L"AnimScriptInstance") : nullptr;
            void*** node = anim && *anim ? reinterpret_cast<void***>((*anim)->GetValuePtrByPropertyNameInChain<uint8_t>(L"AnimGraphNode_Root")) : nullptr;
            if (node && *node && (*node)[EVALUATE] == reinterpret_cast<void*>(&evaluate)) { Worn* w = static_cast<Worn*>((*node)[-2]); w->floor = floor; w->seat = seat; w->edge = edge; w->chair = yes; }
            return 0;
        });
        // VotVMPFit_Clock(ms)      for tests
        lua.register_function("VotVMPFit_Clock", [](const Lua& l) -> int { g_film = l.get_integer(); return 0; });
        // VotVMPFit_Stats() -> microseconds per pose, poses, poses that had other joints than expected
        lua.register_function("VotVMPFit_Stats", [](const Lua& l) -> int {
            uint64_t n = g_times.exchange(0), t = g_time.exchange(0);
            l.set_number(n ? double(t) / double(n) / 1000 : 0); l.set_integer(int64_t(n)); l.set_integer(g_other.exchange(0));
            return 3;
        });
        // VotVMPFit_Record(file, poses): writes down the next poses as the game makes them, for tests/native/fit_tool.cpp
        lua.register_function("VotVMPFit_Record", [](const Lua& l) -> int {
            std::wstring path = to_wide(l.get_string()); int n = int(l.get_integer());
            if (g_record_left == 0 && n > 0) if (FILE* f = _wfopen(path.c_str(), L"wb")) { int32_t bones = 101; fwrite(&bones, 4, 1, f); g_record = f; g_record_left = n; }
            return 0;
        });
    }
}
