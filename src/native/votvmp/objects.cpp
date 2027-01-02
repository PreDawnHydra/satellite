#include "objects.hpp"
#include "net.hpp"

#include <algorithm>
#include <cstdio>
#include <cstring>

#include "reflect.hpp"
#include "stage.hpp"
#include "values.hpp"
#include "fitting.hpp"
#include "pictures.hpp"

// Declared here instead of including Unreal/Hooks/Hooks.hpp, which drags in the detour library's headers.
// Both are plain exports of UE4SS.dll.
namespace RC::Unreal::Hook
{
    __declspec(dllimport) void RegisterBeginPlayPostCallback(std::function<void(AActor*)> Callback);
    __declspec(dllimport) void RegisterProcessLocalScriptFunctionPreCallback(std::function<void(UObject*, FFrame&, void*)> Callback);
    __declspec(dllimport) void RegisterProcessInternalPreCallback(std::function<void(UObject*, FFrame&, void*)> Callback);
    __declspec(dllimport) void RegisterProcessLocalScriptFunctionPostCallback(std::function<void(UObject*, FFrame&, void*)> Callback);
    __declspec(dllimport) void RegisterProcessInternalPostCallback(std::function<void(UObject*, FFrame&, void*)> Callback);
    __declspec(dllimport) void RegisterEndPlayPreCallback(std::function<void(AActor*, EEndPlayReason)> Callback);
}

namespace
{
    constexpr const wchar_t* SAVE_INTERFACE = L"/Game/main/interfaces/int_save.int_save_C";

    // Dirt, stains and small debris: saved through an interface of their own, but otherwise objects like the rest.
    constexpr const wchar_t* DIRT_INTERFACE = L"/Game/main/interfaces/int_primitive.int_primitive_C";

    struct Tracked
    {
        UObject* actor;
        FUObjectItem* slot;                   // its slot in the engine's object array, to tell a live actor from a freed one
        Pose seen;                            // pose at the last moved() call
        bool fresh;                           // not yet reported by moved()
        bool followed{false};                 // moved along by the network just now
        bool fastened{false};                 // and fastened to an open container when that began, at this place in it
        Vec place{};
    };
    struct Event { uint8_t kind; uint32_t handle; uint8_t reason; };   // kind 1 = appeared, 2 = gone

    std::unordered_map<uint32_t, Tracked> g_tracked;
    std::unordered_map<UObject*, uint32_t> g_by_actor;
    std::vector<uint32_t> g_open;             // carts, crates, shelves: what lies still in them is fastened by the game (see holder_of)
    struct Limb { UObject* part; float q[4]; Vec at; };
    std::unordered_map<uint32_t, std::vector<Limb>> g_limbs;     // by handle; only for things that have any
    std::unordered_map<UObject*, bool> g_no_limbs;               // classes known to be of one piece

    // The same objects side by side in memory, for the question asked every frame: which of them moved? Those near
    // the player or on the move are looked at every time, the thousands of others in turns.
    struct Watched { uint32_t h; UObject* actor; FUObjectItem* slot; Pose seen; bool fresh; uint8_t awake; };
    std::vector<Watched> g_watched;
    size_t g_turn = 0;
    std::vector<uint32_t> g_dropped;           // handles that went away since the last look
    constexpr size_t TURNS = 16;
    constexpr uint8_t AWAKE = 120;            // frames it is still looked at every time after it moved
    std::unordered_map<UObject*, bool> g_class_ok;
    std::vector<Event> g_events;
    uint32_t g_next = 1;
    bool g_on = false;
    bool g_hooked = false;

    bool class_is_saveable(UObject* actor)
    {
        UObject* cls = reinterpret_cast<UObject*>(actor->GetClassPrivate());
        auto it = g_class_ok.find(cls);
        if (it != g_class_ok.end()) return it->second;
        if (votvmp::stage_owns_class(cls)) return g_class_ok[cls] = false;
        bool ok = false;
        for (const wchar_t* path : {SAVE_INTERFACE, DIRT_INTERFACE})
        {
            UObject* iface = default_object(path);
            if (!iface) return false;                   // interface not loaded yet: do not cache
            Call c(default_object(L"/Script/Engine.Default__KismetSystemLibrary"), L"DoesImplementInterface");
            if (!c) return false;
            c.set(L"TestObject", actor);
            c.set(L"Interface", iface);
            c.run();
            if (auto* p = CastField<FBoolProperty>(c.prop(L"ReturnValue"))) ok = ok || p->GetPropertyValue(p->ContainerPtrToValuePtr<void>(c.data()));
        }
        g_class_ok[cls] = ok;
        return ok;
    }

    void find_limbs(uint32_t h, UObject* actor);
    uint32_t track(UObject* actor)
    {
        auto it = g_by_actor.find(actor);
        if (it != g_by_actor.end()) return it->second;
        if (!class_is_saveable(actor)) return 0;
        uint32_t h = g_next++;
        Tracked t{actor, UObjectArray::IndexToObject(actor->GetInternalIndex()), {}, true};
        g_tracked.emplace(h, t);
        g_watched.push_back({h, actor, t.slot, {}, true, 0});
        find_limbs(h, actor);
        g_by_actor.emplace(actor, h);
        if (actor->GetPropertyByNameInChain(L"itemsInside")) g_open.push_back(h);
        return h;
    }

    // Kinds of actors whose appearance is reported with the place, whatever the tracking is doing.
    std::vector<std::wstring> g_watch;
    struct Seen { uint8_t kind; Vec at; UObject* actor; };
    std::vector<Seen> g_seen;
    void watch(UObject* actor)
    {
        const auto name = reinterpret_cast<UObject*>(actor->GetClassPrivate())->GetName();
        for (size_t i = 0; i < g_watch.size(); ++i)
            if (name == g_watch[i])
            {
                Pose p{}; bool attached = false;
                read_pose(actor, p, attached);
                if (g_seen.size() < 256) g_seen.push_back({static_cast<uint8_t>(i + 1), p.loc, actor});
            }
    }

    void on_begin_play(AActor* actor)
    {
        if (actor) votvmp::stage_begin_play(actor);
        if (!g_watch.empty() && actor) watch(actor);
        if (!g_on || !actor) return;
        if (votvmp::stage_echo_makes() && class_is_saveable(actor)) return votvmp::stage_discard(actor);
        if (uint32_t h = track(actor)) g_events.push_back({1, h, 0});
    }
    void on_end_play(AActor* actor, EEndPlayReason reason)
    {
        // The game is closing, which can take twenty seconds: tell the others now, not when that is done.
        if (reason == EEndPlayReason::Quit) votvmp::net_quit();
        votvmp::stage_end_play(actor);
        std::erase_if(g_seen, [&](const Seen& e) { return e.actor == actor; });
        if (!g_on) return;
        auto it = g_by_actor.find(actor);
        if (it == g_by_actor.end()) return;
        g_events.push_back({2, it->second, static_cast<uint8_t>(reason)});
        g_limbs.erase(it->second);
        g_tracked.erase(it->second);
        g_dropped.push_back(it->second);
        g_by_actor.erase(it);
    }

    // Entries are removed when the actor ends play; this guards the rare actor that goes away without that.
    bool alive(const Tracked& t)
    {
        return t.slot && *reinterpret_cast<UObject* const*>(t.slot) == t.actor;     // the slot starts with the object
    }
    Tracked* find(uint32_t h)
    {
        auto it = g_tracked.find(h);
        if (it == g_tracked.end() || !alive(it->second)) return nullptr;
        return &it->second;
    }
    Tracked* arg(const Lua& l) { return find(static_cast<uint32_t>(l.get_integer())); }

    template <typename T> void put(std::string& s, const T& v) { s.append(reinterpret_cast<const char*>(&v), sizeof(T)); }

    bool physics_root(UObject* actor, UObject*& root)
    {
        root = root_of(actor);
        return root && root->GetFunctionByNameInChain(L"SetSimulatePhysics") != nullptr;
    }
    bool simulating(UObject* root)
    {
        Call c(root, L"IsSimulatingPhysics");
        if (!c) return false;
        c.run();
        auto* p = CastField<FBoolProperty>(c.prop(L"ReturnValue"));
        return p && p->GetPropertyValue(p->ContainerPtrToValuePtr<void>(c.data()));
    }

    // ---- things in an open container --------------------------------------------------------------------------
    // What lies still in a trash cart is marked as frozen by the game and welded to it. When one of them is knocked or the cart
    // tips over, all of it comes loose. Welded, a thing has no body of its own: its speed, its sleep and its weight are those of
    // the cart. Putting it to sleep stops the cart. Giving it weight tears it off without the game noticing: it stays marked, so
    // nobody can take it any more, and is fastened and listed again and again. So none of that is done to what is fastened, and
    // it is let go of the way the game does it.
    UObject* holder_of(UObject* root)
    {
        auto** parent = root ? root->GetValuePtrByPropertyNameInChain<UObject*>(L"AttachParent") : nullptr;
        UObject* box = parent && *parent ? (*parent)->GetOuterPrivate() : nullptr;
        return box && box->GetPropertyByNameInChain(L"itemsInside") && box->GetFunctionByNameInChain(L"propAwoken") ? box : nullptr;
    }
    void set_simulating(UObject* root, bool on) { Call c(root, L"SetSimulatePhysics"); if (c) { c.set_bool(L"bSimulate", on); c.run(); } }
    Vec place_in(UObject* root) { auto* at = root->GetValuePtrByPropertyNameInChain<Vec>(L"RelativeLocation"); return at ? *at : Vec{}; }
    float apart(const Vec& a, const Vec& b) { return std::sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y) + (a.z - b.z) * (a.z - b.z)); }
    // The container that still lists it, fastened or torn off.
    UObject* lister_of(UObject* actor)
    {
        for (uint32_t h : g_open)
        {
            auto it = g_tracked.find(h);
            if (it == g_tracked.end() || *reinterpret_cast<UObject* const*>(it->second.slot) != it->second.actor) continue;
            auto* list = it->second.actor->GetValuePtrByPropertyNameInChain<TArray<UObject*>>(L"itemsInside");
            if (list) for (int i = 0; i < list->Num(); ++i) if ((*list)[i] == actor) return it->second.actor;
        }
        return nullptr;
    }
    // Does the game fasten it, as soon as it sleeps where it is? The same question the game asks: in the box of a container that stands upright.
    bool settles(UObject* actor, UObject* root)
    {
        if (holder_of(root)) return true;
        Pose me; bool attached = false;
        if (!read_pose(actor, me, attached)) return false;
        for (size_t i = 0; i < g_open.size();)
        {
            auto it = g_tracked.find(g_open[i]);
            if (it == g_tracked.end()) { g_open[i] = g_open.back(); g_open.pop_back(); continue; }
            ++i;
            UObject* box = it->second.actor; Pose at;
            if (box == actor || *reinterpret_cast<UObject* const*>(it->second.slot) != box || !read_pose(box, at, attached)) continue;
            if (apart(at.loc, me.loc) > 350 || std::cos(at.rot.x * 0.01745329f) * std::cos(at.rot.z * 0.01745329f) <= 0.5f) continue;
            if (auto* held = CastField<FBoolProperty>(property(box, L"isHolding")); held && held->GetPropertyValue(held->ContainerPtrToValuePtr<void>(box))) continue;
            auto** room = box->GetValuePtrByPropertyNameInChain<UObject*>(L"Box");
            Call c(room ? *room : nullptr, L"IsOverlappingActor");
            if (!c) continue;
            c.set(L"Other", actor); c.run();
            auto* yes = CastField<FBoolProperty>(c.prop(L"ReturnValue"));
            if (yes && yes->GetPropertyValue(yes->ContainerPtrToValuePtr<void>(c.data()))) return true;
        }
        return false;
    }
    void let_loose(UObject* box)
    {
        std::vector<UObject*> in;
        if (auto* list = box->GetValuePtrByPropertyNameInChain<TArray<UObject*>>(L"itemsInside")) for (int i = 0; i < list->Num(); ++i) in.push_back((*list)[i]);
        { Call c(box, L"propAwoken"); if (c) c.run(); }
        for (UObject* a : in)                     // the game gave them their weight back: not to those others are moving
        {
            auto it = g_by_actor.find(a);
            if (it == g_by_actor.end()) continue;
            auto t = g_tracked.find(it->second);
            UObject* root;
            if (t != g_tracked.end() && t->second.followed && *reinterpret_cast<UObject* const*>(t->second.slot) == a && physics_root(a, root) && simulating(root)) set_simulating(root, false);
        }
    }

    // ---- things made of several bodies ------------------------------------------------------------------------
    // The wheels of a vehicle are bodies of their own, held to it by springs. Moving only the vehicle leaves them
    // behind. So their place on it is remembered from when it was made, and they are taken along.

    void turn(const float q[4], const Vec& v, Vec& out)
    {
        const Vec u{q[0], q[1], q[2]};
        const Vec t{2 * (u.y * v.z - u.z * v.y), 2 * (u.z * v.x - u.x * v.z), 2 * (u.x * v.y - u.y * v.x)};
        out = {v.x + q[3] * t.x + u.y * t.z - u.z * t.y, v.y + q[3] * t.y + u.z * t.x - u.x * t.z, v.z + q[3] * t.z + u.x * t.y - u.y * t.x};
    }
    void times(const float a[4], const float b[4], float r[4])
    {
        r[0] = a[3] * b[0] + a[0] * b[3] + a[1] * b[2] - a[2] * b[1];
        r[1] = a[3] * b[1] - a[0] * b[2] + a[1] * b[3] + a[2] * b[0];
        r[2] = a[3] * b[2] + a[0] * b[1] - a[1] * b[0] + a[2] * b[3];
        r[3] = a[3] * b[3] - a[0] * b[0] - a[1] * b[1] - a[2] * b[2];
    }
    bool world_of(UObject* component, FTransform427& out)
    {
        Call c(component, L"K2_GetComponentToWorld");
        if (!c) return false;
        c.run();
        out = c.get<FTransform427>(L"ReturnValue");
        return true;
    }
    void find_limbs(uint32_t h, UObject* actor)
    {
        UObject* cls = reinterpret_cast<UObject*>(actor->GetClassPrivate());
        if (g_no_limbs.count(cls)) return;
        UObject* root = root_of(actor);
        FTransform427 body;
        std::vector<Limb> limbs;
        if (root && actor->GetPropertyByNameInChain(L"AutoPossessAI") && world_of(root, body))
            for (UStruct* s = static_cast<UStruct*>(cls); s; s = s->GetSuperStruct())
                for (FProperty* p : TFieldRange<FProperty>(s, EFieldIterationFlags::None))
                {
                    if (p->GetClass().GetName() != L"ObjectProperty") continue;
                    UObject* c = *p->ContainerPtrToValuePtr<UObject*>(actor);
                    if (!c || c == root || c->GetOuterPrivate() != actor || !c->GetFunctionByNameInChain(L"SetSimulatePhysics")) continue;
                    auto** parent = c->GetValuePtrByPropertyNameInChain<UObject*>(L"AttachParent");
                    FTransform427 w;
                    if ((parent && *parent) || !simulating(c) || !world_of(c, w)) continue;
                    if (std::any_of(limbs.begin(), limbs.end(), [&](const Limb& l) { return l.part == c; })) continue;
                    const float back[4] = {-body.q[0], -body.q[1], -body.q[2], body.q[3]};
                    Limb l{c, {}, {}};
                    turn(back, {w.t[0] - body.t[0], w.t[1] - body.t[1], w.t[2] - body.t[2]}, l.at);
                    times(back, w.q, l.q);
                    limbs.push_back(l);
                }
        if (limbs.empty()) g_no_limbs[cls] = true; else g_limbs[h] = std::move(limbs);
    }
    void place_limbs(uint32_t h, UObject* actor)
    {
        auto it = g_limbs.find(h);
        FTransform427 body;
        if (it == g_limbs.end() || !world_of(root_of(actor), body)) return;
        for (Limb& l : it->second)
        {
            FTransform427 w{};
            Vec at;
            turn(body.q, l.at, at);
            times(body.q, l.q, w.q);
            w.t[0] = body.t[0] + at.x; w.t[1] = body.t[1] + at.y; w.t[2] = body.t[2] + at.z;
            FTransform427 now;
            w.s[0] = w.s[1] = w.s[2] = 1;
            if (world_of(l.part, now)) std::memcpy(w.s, now.s, sizeof w.s);
            Call c(l.part, L"K2_SetWorldTransform");
            if (c) { c.set(L"NewTransform", w); c.set_bool(L"bTeleport", true); c.run(); }
        }
    }
    void hold_limbs(uint32_t h, bool on)            // on = they no longer move by themselves
    {
        auto it = g_limbs.find(h);
        if (it == g_limbs.end()) return;
        for (Limb& l : it->second)
        {
            Call c(l.part, L"SetSimulatePhysics");
            if (c) { c.set_bool(L"bSimulate", !on); c.run(); }
        }
    }
    // Element of the save object's shared contents list, or null.
    void* stack_entry(int32 index, FProperty*& inner)
    {
        inner = nullptr;
        UObject* gm = game_mode();
        auto** slot = gm ? gm->GetValuePtrByPropertyNameInChain<UObject*>(L"saveSlot") : nullptr;
        if (!slot || !*slot || index < 0) return nullptr;
        auto* prop = CastField<FArrayProperty>((*slot)->GetPropertyByNameInChain(L"GObjStack"));
        if (!prop) return nullptr;
        inner = prop->GetInner();
        auto* arr = reinterpret_cast<TArray<uint8_t>*>(prop->ContainerPtrToValuePtr<void>(*slot));
        if (index >= arr->Num()) return nullptr;
        return reinterpret_cast<uint8_t*>(arr->GetData()) + static_cast<size_t>(index) * inner->GetSize();
    }

    // A container keeps its contents in the save object's shared list, at the entry its component names.
    // Finds that entry: the array element holding the saved items. index is -1 while the game has not made one yet.
    void* contents_entry(UObject* actor, FProperty*& inner, int32& index)
    {
        inner = nullptr; index = -2;
        auto** comp = actor->GetValuePtrByPropertyNameInChain<UObject*>(L"propInventory");
        if (!comp || !*comp) return nullptr;
        auto* idx = (*comp)->GetValuePtrByPropertyNameInChain<int32>(L"Index");
        if (!idx) return nullptr;
        index = *idx;
        return stack_entry(index, inner);
    }

}

// Power cords. A thing with a cord has a "cord" part of its own (obj_cord) that is plugged into a socket: one the level placed, or
// one that is part of another thing. A socket is told apart by who it belongs to and by the name of that part.
namespace
{
    template <typename T> T field(UObject* o, const wchar_t* name)
    {
        auto* p = o ? o->GetValuePtrByPropertyNameInChain<T>(name) : nullptr;
        return p ? *p : T{};
    }
    bool usable(UObject* o)
    {
        if (!o) return false;
        FUObjectItem* slot = UObjectArray::IndexToObject(o->GetInternalIndex());
        return slot && *reinterpret_cast<UObject* const*>(slot) == o && !slot->IsUnreachable();
    }
    UObject* cord_of(UObject* actor) { UObject* c = field<UObject*>(actor, L"obj_cord"); return usable(c) ? c : nullptr; }
    struct Socket { std::string kind, who, which; };            // "-" none, "L" the level's own, "O" part of a shared object, "A" part of something else
    Socket describe_socket(UObject* s)
    {
        if (!usable(s)) return {"-", "", ""};
        Call up(s, L"GetParentActor"), part(s, L"GetParentComponent");
        UObject *owner = nullptr, *in = nullptr;
        if (up) { up.run(); owner = up.get<UObject*>(L"ReturnValue"); }
        if (part) { part.run(); in = part.get<UObject*>(L"ReturnValue"); }
        if (!owner || !in) return {"L", "", to_utf8(s->GetName())};
        auto it = g_by_actor.find(owner);
        if (it != g_by_actor.end()) return {"O", std::to_string(it->second), to_utf8(in->GetName())};
        return {"A", to_utf8(owner->GetName()), to_utf8(in->GetName())};
    }
    UObject* find_socket(const Socket& want)
    {
        Call c(default_object(L"/Script/Engine.Default__GameplayStatics"), L"GetAllActorsOfClass");
        UObject *world = game_mode(), *cls = default_object(L"/Game/objects/cordSocket.cordSocket_C");
        if (!c || !world || !cls) return nullptr;
        c.set(L"WorldContextObject", world); c.set(L"ActorClass", cls); c.run();
        FProperty* p = c.prop(L"OutActors");
        auto* all = p ? reinterpret_cast<TArray<UObject*>*>(p->ContainerPtrToValuePtr<void>(c.data())) : nullptr;
        for (int32 i = 0; all && i < all->Num(); ++i)
        {
            const Socket s = describe_socket((*all)[i]);
            if (s.kind == want.kind && s.who == want.who && s.which == want.which) return (*all)[i];
        }
        return nullptr;
    }
    void unplug(UObject* cord) { Call c(cord, L"disconnect"); if (c) c.run(); }
}

namespace
{
    // Gates: change a bool parameter of one of the game's own functions just before it runs, and note that it was
    // called. Used where the game would do something that has to go differently in a shared world.
    struct Gate { UObject* fn; int32 only_if; std::vector<std::pair<int32, bool>> set; uint32_t hits; };
    std::vector<Gate> g_gates;
    void on_script_function(UObject* object, FFrame& stack, void*)
    {
        if (GetCurrentThreadId() != votvmp::stage_game_thread()) return;      // animation scripts also run on worker threads
        votvmp::stage_script_begins(object, stack);
        UObject* fn = reinterpret_cast<UObject*>(stack.Node());
        votvmp::picture_script_begins(object, fn);
        if (g_gates.empty()) return;
        for (Gate& g : g_gates)
        {
            if (g.fn != fn) continue;
            uint8_t* locals = stack.Locals();
            if (!locals || (g.only_if >= 0 && !locals[g.only_if])) continue;
            for (auto& [offset, value] : g.set) locals[offset] = value ? 1 : 0;
            ++g.hits;
        }
    }

    // Fixtures: doors, switches, lamps, locks and the like. They stand where the level put them and only change
    // state, which the game can read and write as one record per actor.
    constexpr const wchar_t* TRIGGER_INTERFACE = L"/Game/main/interfaces/int_ttrigger.int_ttrigger_C";
    struct Fixture { UObject* actor; FUObjectItem* slot; };
    std::vector<Fixture> g_fixtures;
    UObject* fixture(const Lua& l)
    {
        auto i = static_cast<size_t>(l.get_integer());
        if (i < 1 || i > g_fixtures.size()) return nullptr;
        const Fixture& f = g_fixtures[i - 1];
        return f.slot && *reinterpret_cast<UObject* const*>(f.slot) == f.actor && !f.slot->IsUnreachable() ? f.actor : nullptr;
    }
}

namespace votvmp
{
    void objects_unreal_ready()
    {
        if (g_hooked) return;
        g_hooked = true;
        Hook::RegisterBeginPlayPostCallback([](AActor* a) { on_begin_play(a); });
        Hook::RegisterProcessLocalScriptFunctionPreCallback([](UObject* o, FFrame& f, void* r) { on_script_function(o, f, r); });
        Hook::RegisterProcessInternalPreCallback([](UObject* o, FFrame& f, void* r) { on_script_function(o, f, r); });
        Hook::RegisterProcessLocalScriptFunctionPostCallback([](UObject* o, FFrame& f, void* r) { votvmp::stage_script_ends(o, f); votvmp::body_script_ends(o); });
        Hook::RegisterProcessInternalPostCallback([](UObject* o, FFrame& f, void* r) { votvmp::stage_script_ends(o, f); votvmp::body_script_ends(o); });
        Hook::RegisterEndPlayPreCallback([](AActor* a, EEndPlayReason r) { on_end_play(a, r); });
    }
    bool is_saveable(UObject* actor) { return class_is_saveable(actor); }
    void objects_shutdown() { stage_shutdown(); pictures_shutdown(); g_on = false; g_gates.clear(); g_watch.clear(); g_seen.clear(); g_fixtures.clear(); g_tracked.clear(); g_watched.clear(); g_dropped.clear(); g_limbs.clear(); g_no_limbs.clear(); g_by_actor.clear(); g_events.clear(); }

    void register_object_api(const Lua& lua)
    {
        register_stage_api(lua);
        register_value_api(lua);
        register_fit_api(lua);
        register_picture_api(lua);
        register_media_api(lua);
        // VotVMPGate_Add(function path, "param" that has to be true or "", "param=0,param=1") -> number or 0
        lua.register_function("VotVMPGate_Add", [](const Lua& l) -> int {
            stage_note_thread();
            std::wstring path = to_wide(l.get_string()), when = to_wide(l.get_string()), sets = to_wide(l.get_string());
            UObject* fn = default_object(path.c_str());
            int64_t number = 0;
            if (fn)
            {
                auto offset = [&](const std::wstring& name) -> int32 {
                    for (FProperty* p : TFieldRange<FProperty>(static_cast<UFunction*>(fn), EFieldIterationFlags::None))
                        if (p->HasAnyPropertyFlags(CPF_Parm) && CastField<FBoolProperty>(p) && _wcsicmp(p->GetName().c_str(), name.c_str()) == 0) return p->GetOffset_Internal();
                    return -1;
                };
                Gate g{fn, when.empty() ? -1 : offset(when), {}, 0};
                bool ok = when.empty() || g.only_if >= 0;
                for (size_t a = 0; a < sets.size();)
                {
                    size_t b = sets.find(L',', a); if (b == std::wstring::npos) b = sets.size();
                    auto one = sets.substr(a, b - a); auto eq = one.find(L'=');
                    int32 at = eq == std::wstring::npos ? -1 : offset(one.substr(0, eq));
                    if (at < 0) ok = false; else g.set.push_back({at, one[eq + 1] == L'1'});
                    a = b + 1;
                }
                if (ok) { g_gates.push_back(g); number = static_cast<int64_t>(g_gates.size()); }
            }
            l.set_integer(number);
            return 1;
        });
        // VotVMPGate_Hits(number) -> how often since the last question
        lua.register_function("VotVMPGate_Hits", [](const Lua& l) -> int {
            auto i = static_cast<size_t>(l.get_integer());
            uint32_t n = 0;
            if (i >= 1 && i <= g_gates.size()) { n = g_gates[i - 1].hits; g_gates[i - 1].hits = 0; }
            l.set_integer(n);
            return 1;
        });
        // VotVMPGate_Clear()
        lua.register_function("VotVMPGate_Clear", [](const Lua&) -> int { g_gates.clear(); return 0; });
        // VotVMPFix_Track(on) -> count       lists every fixture in the level; they are then numbered 1..count
        lua.register_function("VotVMPFix_Track", [](const Lua& l) -> int {
            bool on = l.get_bool();
            g_fixtures.clear();
            UObject* world = game_mode();
            UObject* iface = default_object(TRIGGER_INTERFACE);
            Call c(default_object(L"/Script/Engine.Default__GameplayStatics"), L"GetAllActorsWithInterface");
            if (on && c && world && iface)
            {
                c.set(L"WorldContextObject", world);
                c.set(L"Interface", iface);
                c.run();
                FProperty* p = c.prop(L"OutActors");
                auto* arr = p ? reinterpret_cast<TArray<UObject*>*>(p->ContainerPtrToValuePtr<void>(c.data())) : nullptr;
                if (arr) for (int32 i = 0; i < arr->Num(); ++i)
                    if (UObject* a = (*arr)[i]) g_fixtures.push_back({a, UObjectArray::IndexToObject(a->GetInternalIndex())});
            }
            l.set_integer(static_cast<int64_t>(g_fixtures.size()));
            return 1;
        });
        // VotVMPFix_Info(i) -> class name, actor name, x, y, z      nothing if it is gone
        lua.register_function("VotVMPFix_Info", [](const Lua& l) -> int {
            UObject* a = fixture(l);
            if (!a) return 0;
            Pose p{}; bool attached = false;
            read_pose(a, p, attached);
            l.set_string(to_utf8(reinterpret_cast<UObject*>(a->GetClassPrivate())->GetName()));
            l.set_string(to_utf8(a->GetName()));
            for (float f : {p.loc.x, p.loc.y, p.loc.z}) l.set_number(f);
            return 5;
        });
        // VotVMPFix_Get(i) -> text             the game's own state record
        lua.register_function("VotVMPFix_Get", [](const Lua& l) -> int {
            UObject* a = fixture(l);
            Call c(a, L"getTriggerData");
            if (!c || !c.param(0)) return 0;
            c.run();
            l.set_string(to_utf8(to_text(c.param(0), c.param(0)->ContainerPtrToValuePtr<void>(c.data()))));
            return 1;
        });
        // VotVMPFix_Load(i, text) -> ok
        lua.register_function("VotVMPFix_Load", [](const Lua& l) -> int {
            UObject* a = fixture(l);
            std::wstring text = to_wide(l.get_string());
            Call c(a, L"loadTriggerData");
            bool ok = c && c.param(0) && from_text(c.param(0), c.param(0)->ContainerPtrToValuePtr<void>(c.data()), text);
            if (ok) c.run();
            l.set_bool(ok);
            return 1;
        });
        // VotVMPFix_Call(i, function, flag) -> ok       calls a function whose parameters are bools (all get flag)
        lua.register_function("VotVMPFix_Call", [](const Lua& l) -> int {
            UObject* a = fixture(l);
            std::wstring fn = to_wide(l.get_string());
            bool flag = l.get_bool();
            Call c(a, fn.c_str());
            if (c)
            {
                for (size_t i = 0; c.param(i); ++i)
                    if (auto* b = CastField<FBoolProperty>(c.param(i))) b->SetPropertyValue(b->ContainerPtrToValuePtr<void>(c.data()), flag);
                c.run();
            }
            l.set_bool(static_cast<bool>(c));
            return 1;
        });
        // VotVMPFix_Flag(i, property) -> bool            nothing if there is no such flag
        lua.register_function("VotVMPFix_Flag", [](const Lua& l) -> int {
            UObject* a = fixture(l);
            std::wstring name = to_wide(l.get_string());
            auto* b = CastField<FBoolProperty>(property(a, name));
            if (!b) return 0;
            l.set_bool(b->GetPropertyValue(b->ContainerPtrToValuePtr<void>(a)));
            return 1;
        });
        // VotVMPObj_Track(on) -> count      start (also takes in everything that already exists) or stop tracking
        lua.register_function("VotVMPObj_Track", [](const Lua& l) -> int {
            bool on = l.get_bool();
            g_tracked.clear(); g_watched.clear(); g_dropped.clear(); g_limbs.clear(); g_no_limbs.clear(); g_by_actor.clear(); g_events.clear(); g_class_ok.clear();
            g_on = on;
            if (on)
            {
                UObject* world = game_mode();
                for (const wchar_t* path : {SAVE_INTERFACE, DIRT_INTERFACE})
                {
                    Call c(default_object(L"/Script/Engine.Default__GameplayStatics"), L"GetAllActorsWithInterface");
                    UObject* iface = default_object(path);
                    if (!c || !world || !iface) continue;
                    c.set(L"WorldContextObject", world);
                    c.set(L"Interface", iface);
                    c.run();
                    FProperty* p = c.prop(L"OutActors");
                    auto* arr = p ? reinterpret_cast<TArray<UObject*>*>(p->ContainerPtrToValuePtr<void>(c.data())) : nullptr;
                    if (arr) for (int32 i = 0; i < arr->Num(); ++i) if ((*arr)[i]) track((*arr)[i]);
                }
            }
            l.set_integer(static_cast<int64_t>(g_tracked.size()));
            return 1;
        });
        // VotVMPWatch_Set("Class_C,Other_C")     report every new actor of these kinds ("" = stop)
        lua.register_function("VotVMPWatch_Set", [](const Lua& l) -> int {
            std::wstring s = to_wide(l.get_string());
            g_watch.clear(); g_seen.clear();
            for (size_t a = 0; a < s.size();) { size_t b = s.find(L',', a); if (b == std::wstring::npos) b = s.size(); if (b > a) g_watch.push_back(s.substr(a, b - a)); a = b + 1; }
            return 0;
        });
        // VotVMPWatch_Take(destroy) -> packed { u8 which (1 = first kind), f32 x y z }...     destroy = also remove them
        lua.register_function("VotVMPWatch_Take", [](const Lua& l) -> int {
            bool destroy = l.get_bool();
            std::string s;
            auto seen = std::move(g_seen);
            g_seen.clear();
            for (auto& e : seen)
            {
                put(s, e.kind); put(s, e.at);
                if (destroy) { Call c(e.actor, L"K2_DestroyActor"); if (c) c.run(); }
            }
            l.set_string(s.data(), s.size());
            return 1;
        });
        // VotVMPObj_List() -> packed u32 handles
        lua.register_function("VotVMPObj_List", [](const Lua& l) -> int {
            std::string s;
            for (auto& [h, t] : g_tracked) put(s, h);
            l.set_string(s.data(), s.size());
            return 1;
        });
        // VotVMPObj_Events() -> packed { u8 kind, u32 handle, u8 reason }...
        lua.register_function("VotVMPObj_Events", [](const Lua& l) -> int {
            std::string s;
            for (auto& e : g_events) { put(s, e.kind); put(s, e.handle); put(s, e.reason); }
            g_events.clear();
            l.set_string(s.data(), s.size());
            return 1;
        });
        // VotVMPObj_Moved(epsilon, player x y z) -> packed { u32 handle, f32 x y z pitch yaw roll, u8 attached }...
        lua.register_function("VotVMPObj_Moved", [](const Lua& l) -> int {
            auto eps = static_cast<float>(l.get_number());
            float me[3]; for (float& f : me) f = static_cast<float>(l.get_number());
            std::string s;
            g_turn = (g_turn + 1) % TURNS;
            if (!g_dropped.empty())
            {
                std::sort(g_dropped.begin(), g_dropped.end());
                std::erase_if(g_watched, [](const Watched& w) { return std::binary_search(g_dropped.begin(), g_dropped.end(), w.h); });
                g_dropped.clear();
            }
            auto far = [&](const Vec& a, const Vec& b) { return std::fabs(a.x - b.x) > eps || std::fabs(a.y - b.y) > eps || std::fabs(a.z - b.z) > eps; };
            for (size_t i = 0; i < g_watched.size();)
            {
                Watched& t = g_watched[i];
                const float dx = t.seen.loc.x - me[0], dy = t.seen.loc.y - me[1];
                const bool close = dx * dx + dy * dy < 1500.0f * 1500.0f;
                if (!t.fresh && t.awake < AWAKE - 10 && i % (close || t.awake ? 2 : TURNS) != g_turn % (close || t.awake ? 2 : TURNS)) { ++i; if (t.awake) --t.awake; continue; }
                if (*reinterpret_cast<UObject* const*>(t.slot) != t.actor) { t = g_watched.back(); g_watched.pop_back(); continue; }
                ++i;
                if (t.awake) --t.awake;
                Pose p; bool attached = false;
                if (!read_pose(t.actor, p, attached)) continue;
                if (!t.fresh && !far(p.loc, t.seen.loc) && !far(p.rot, t.seen.rot)) continue;
                bool first = t.fresh;
                t.fresh = false; t.seen = p;
                if (first) continue;
                t.awake = AWAKE;
                put(s, t.h); put(s, p); put(s, static_cast<uint8_t>(attached));
            }
            l.set_string(s.data(), s.size());
            return 1;
        });
        // VotVMPObj_Info(h) -> class path, ignoreSave, isChildActor, actor name     (nothing if gone)
        lua.register_function("VotVMPObj_Info", [](const Lua& l) -> int {
            Tracked* t = arg(l);
            if (!t) return 0;
            l.set_string(to_utf8(reinterpret_cast<UObject*>(t->actor->GetClassPrivate())->GetPathName()));
            l.set_bool(!is_dirt(t->actor) && call_bool(t->actor, L"ignoreSave"));
            l.set_bool(call_bool(t->actor, L"IsChildActor"));
            l.set_string(to_utf8(t->actor->GetName()));
            return 4;
        });
        // VotVMPObj_Parent(h) -> name of the actor this one is a part of, that one's key or "", name of the part; nothing for others
        lua.register_function("VotVMPObj_Parent", [](const Lua& l) -> int {
            Tracked* t = arg(l); if (!t) return 0;
            Call c(t->actor, L"GetParentActor"), k(t->actor, L"GetParentComponent"); if (!c || !k) return 0;
            c.run(); k.run(); UObject *up = c.get<UObject*>(L"ReturnValue"), *part = k.get<UObject*>(L"ReturnValue"); if (!up || !part) return 0;
            auto* key = up->GetValuePtrByPropertyNameInChain<FName>(L"Key");
            l.set_string(to_utf8(up->GetName())); l.set_string(key ? to_utf8(key->ToString()) : ""); l.set_string(to_utf8(part->GetName()));
            return 3;
        });
        // VotVMPObj_Timeline(h, name, forward)      runs one of an object's own little animations to its end or back to its start
        lua.register_function("VotVMPObj_Timeline", [](const Lua& l) -> int {
            Tracked* t = arg(l); std::wstring name = to_wide(l.get_string()); bool forward = l.get_bool();
            auto** line = t ? t->actor->GetValuePtrByPropertyNameInChain<UObject*>(name.c_str()) : nullptr;
            Call c(line && *line ? *line : nullptr, forward ? L"Play" : L"Reverse"); if (c) c.run();
            l.set_bool(static_cast<bool>(c)); return 1;
        });
        // VotVMPObj_SetKey(h, key) -> ok       the unique name the game saves the object under
        lua.register_function("VotVMPObj_SetKey", [](const Lua& l) -> int {
            Tracked* t = arg(l);
            std::wstring key = to_wide(l.get_string());
            auto* p = t ? t->actor->GetValuePtrByPropertyNameInChain<FName>(L"Key") : nullptr;
            if (p) *p = FName(key.c_str(), FNAME_Add);
            l.set_bool(p != nullptr);
            return 1;
        });
        // VotVMPObj_Pose(h) -> x y z pitch yaw roll attached
        lua.register_function("VotVMPObj_Pose", [](const Lua& l) -> int {
            Tracked* t = arg(l);
            Pose p; bool attached = false;
            if (!t || !read_pose(t->actor, p, attached)) return 0;
            for (float f : {p.loc.x, p.loc.y, p.loc.z, p.rot.x, p.rot.y, p.rot.z}) l.set_number(f);
            l.set_bool(attached);
            return 7;
        });
        // VotVMPObj_Phys(h) -> simulating, awake, vx vy vz, wx wy wz (degrees/s)
        lua.register_function("VotVMPObj_Phys", [](const Lua& l) -> int {
            Tracked* t = arg(l);
            UObject* root;
            if (!t) return 0;
            if (!physics_root(t->actor, root)) { l.set_bool(false); return 1; }
            if (holder_of(root)) { l.set_bool(true); l.set_bool(false); for (int i = 0; i < 6; ++i) l.set_number(0); return 8; }   // it has weight, the cart bears it
            bool sim = simulating(root), awake = false;
            Vec v{}, w{};
            if (sim)
            {
                { Call c(root, L"IsAnyRigidBodyAwake"); if (c) { c.run(); awake = c.get_bool(0); } }
                if (awake)
                {
                    { Call c(root, L"GetPhysicsLinearVelocity"); if (c) { c.run(); v = c.get<Vec>(L"ReturnValue"); } }
                    { Call c(root, L"GetPhysicsAngularVelocityInDegrees"); if (c) { c.run(); w = c.get<Vec>(L"ReturnValue"); } }
                }
            }
            l.set_bool(sim); l.set_bool(awake);
            for (float f : {v.x, v.y, v.z, w.x, w.y, w.z}) l.set_number(f);
            return 8;
        });
        // VotVMPObj_SetPose(h, x y z pitch yaw roll) -> ok       teleport, no sweep
        lua.register_function("VotVMPObj_SetPose", [](const Lua& l) -> int {
            Tracked* t = arg(l);
            Pose p = pose_args(l);
            if (t)
            {
                set_pose(t->actor, p); place_limbs(g_by_actor[t->actor], t->actor); bool a; read_pose(t->actor, t->seen, a);
                // Fastened here while others move it: it goes with the cart, until they have taken it out. (The cart itself may be
                // one step behind or ahead.)
                UObject* root;
                if (t->followed && t->fastened && physics_root(t->actor, root))
                {
                    UObject* box = holder_of(root);
                    if (!box) { t->fastened = false; if (simulating(root)) set_simulating(root, false); }
                    else if (apart(place_in(root), t->place) > 40) { t->fastened = false; let_loose(box); }
                }
            }
            l.set_bool(t != nullptr);
            return 1;
        });
        // VotVMPObj_Limbs(h) -> "x,y,z;x,y,z;..."      where the parts joined to it are just now, seen from its body (wheels on
        // their springs); nothing for things that have none.  VotVMPObj_Limbs(h, text, put)  that is where they belong; put = now
        lua.register_function("VotVMPObj_Limbs", [](const Lua& l) -> int {
            const bool set = l.get_stack_size() > 1; Tracked* t = arg(l);
            auto it = t ? g_limbs.find(g_by_actor[t->actor]) : g_limbs.end();
            if (it == g_limbs.end()) return 0;
            if (!set)
            {
                FTransform427 body; std::string text;
                if (!world_of(root_of(t->actor), body)) return 0;
                const float back[4] = {-body.q[0], -body.q[1], -body.q[2], body.q[3]};
                for (Limb& part : it->second)
                {
                    FTransform427 w; if (!world_of(part.part, w)) return 0;
                    Vec at; turn(back, {w.t[0] - body.t[0], w.t[1] - body.t[1], w.t[2] - body.t[2]}, at);
                    char line[80]; std::snprintf(line, sizeof line, "%s%.1f,%.1f,%.1f", text.empty() ? "" : ";", at.x, at.y, at.z); text += line;
                }
                l.set_string(text); return 1;
            }
            const std::string text(l.get_string()); std::vector<Vec> to; const char* p = text.c_str();
            for (Vec v; std::sscanf(p, "%f,%f,%f", &v.x, &v.y, &v.z) == 3;) { to.push_back(v); p = std::strchr(p, ';'); if (!p) break; ++p; }
            if (to.size() != it->second.size()) return 0;
            for (const Vec& v : to) if (!(std::fabs(v.x) < 1000 && std::fabs(v.y) < 1000 && std::fabs(v.z) < 1000)) return 0;
            for (size_t i = 0; i < to.size(); ++i) it->second[i].at = to[i];
            if (l.get_bool()) place_limbs(it->first, t->actor);
            return 0;
        });
        // VotVMPObj_Size(h) -> middle x y z, half length, width, height of its body, seen from the thing itself; nothing if unknown
        lua.register_function("VotVMPObj_Size", [](const Lua& l) -> int {
            Tracked* t = arg(l);
            UObject* root; FTransform427 w;
            if (!t || !physics_root(t->actor, root) || !world_of(root, w)) return 0;
            auto** mesh = root->GetValuePtrByPropertyNameInChain<UObject*>(L"StaticMesh");
            if (!mesh || !*mesh) return 0;
            Call c(*mesh, L"GetBoundingBox");
            if (!c) return 0;
            c.run();
            struct Box427 { Vec lo, hi; uint8_t valid; };
            const Box427 b = c.get<Box427>(L"ReturnValue");
            const float lo[3] = {b.lo.x, b.lo.y, b.lo.z}, hi[3] = {b.hi.x, b.hi.y, b.hi.z};
            for (int i = 0; i < 3; ++i) l.set_number((lo[i] + hi[i]) / 2 * w.s[i]);
            for (int i = 0; i < 3; ++i) l.set_number(std::fabs((hi[i] - lo[i]) / 2 * w.s[i]));
            return 6;
        });
        // VotVMPObj_SetSim(h, on) -> ok
        lua.register_function("VotVMPObj_SetSim", [](const Lua& l) -> int {
            Tracked* t = arg(l);
            bool on = l.get_bool();
            UObject* root;
            bool ok = t && physics_root(t->actor, root);
            if (ok && !holder_of(root) && simulating(root) != on) { set_simulating(root, on); hold_limbs(g_by_actor[t->actor], !on); }
            l.set_bool(ok);
            return 1;
        });
        // VotVMPObj_Follow(h, on)      on: moved along by the network, without physics of its own; off: the caller restores physics.
        // VotVMPObj_Follow(h, false, true)      off because this copy moves it from now on
        // It stays solid. Let through, whatever leans on it here sinks into it, and a pile shared by two copies bursts apart as
        // soon as it is solid again. What it pushes on this copy is put back by the caller, the real push happens on the other copy.
        // (Never switch its collision to "queries only" either: the engine makes a new body for that, and whatever was joined to
        // the old one, the wheels of a vehicle, is loose from then on.)
        lua.register_function("VotVMPObj_Follow", [](const Lua& l) -> int {
            Tracked* t = arg(l);
            bool on = l.get_bool(), ours = l.is_bool() && l.get_bool();
            UObject* root;
            if (!t || !physics_root(t->actor, root) || on == t->followed) return 0;
            t->followed = on;
            // A door latches by itself when it is back in its frame. Only where it really moves: shown here a moment later it may seem to be.
            if (t->actor->GetPropertyByNameInChain(L"swinged"))
                if (Call c(t->actor, L"SetActorTickEnabled"); c) { c.set_bool(L"bEnabled", !on); c.run(); }
            // Knocks count only where it really moves: here it is pushed through things without giving way, which would break it.
            if (auto** hits = t->actor->GetValuePtrByPropertyNameInChain<UObject*>(L"physicsImpact"); hits && *hits)
                if (auto* can = CastField<FBoolProperty>(property(*hits, L"canHit_0"))) can->SetPropertyValue(can->ContainerPtrToValuePtr<void>(*hits), !on);
            UObject* box = holder_of(root);
            if (!on && box && t->fastened && apart(place_in(root), t->place) > 3)
            {
                if (ours) { Call c(root, L"K2_SetRelativeLocation"); if (c) { c.set(L"NewLocation", t->place); c.run(); } }      // shown late in a cart that rolls: back to its place
                else { let_loose(box); box = nullptr; }                                                                        // it has come to rest somewhere else
            }
            t->fastened = on && box;
            if (box) { t->place = place_in(root); return 0; }
            if (on && simulating(root)) { set_simulating(root, false); hold_limbs(g_by_actor[t->actor], true); }
            return 0;
        });
        // VotVMPObj_Running(seconds the host has been running, 0 = this is the host or nobody is) -> seconds this copy has been running
        lua.register_function("VotVMPObj_Running", [](const Lua& l) -> int {
            double host = l.get_number(), mine = seconds_running();
            g_ahead = host > 0 ? host - mine : 0; l.set_number(mine); return 1;
        });
        // VotVMPObj_GetContents(h) -> list index, text      nothing for objects that are not containers;
        // index -1 (and no text) while the game has not given the container its list entry yet
        lua.register_function("VotVMPObj_GetContents", [](const Lua& l) -> int {
            Tracked* t = arg(l);
            if (!t) return 0;
            FProperty* inner; int32 index;
            void* e = contents_entry(t->actor, inner, index);
            if (index == -2) return 0;
            l.set_integer(index);
            if (!e) return 1;
            std::wstring text = to_text(inner, e); if (g_ahead != 0) restamp(text, [](double t) { return t + g_ahead; });
            l.set_string(to_utf8(text));
            return 2;
        });
        // VotVMPObj_SetContents(h, text) -> ok
        lua.register_function("VotVMPObj_SetContents", [](const Lua& l) -> int {
            Tracked* t = arg(l);
            std::wstring text = to_wide(l.get_string());
            bool ok = false;
            FProperty* inner; int32 index;
            void* e = t ? contents_entry(t->actor, inner, index) : nullptr;
            if (g_ahead != 0) restamp(text, [](double t) { return t - g_ahead; });
            if (e)
            {
                ok = from_text(inner, e, text);
                auto** comp = t->actor->GetValuePtrByPropertyNameInChain<UObject*>(L"propInventory");
                { Call c(*comp, L"recalculateNames"); if (c) c.run(); }
                { Call c(t->actor, L"updateVolumesAndMass"); if (c) c.run(); }
            }
            l.set_bool(ok);
            return 1;
        });
        // VotVMPObj_GetStack(index) -> text      VotVMPObj_SetStack(index, text) -> ok      one contents list entry
        lua.register_function("VotVMPObj_GetStack", [](const Lua& l) -> int {
            FProperty* inner;
            void* e = stack_entry(static_cast<int32>(l.get_integer()), inner);
            if (!e) return 0;
            std::wstring text = to_text(inner, e); if (g_ahead != 0) restamp(text, [](double t) { return t + g_ahead; });
            l.set_string(to_utf8(text));
            return 1;
        });
        lua.register_function("VotVMPObj_SetStack", [](const Lua& l) -> int {
            auto index = static_cast<int32>(l.get_integer());
            std::wstring text = to_wide(l.get_string());
            FProperty* inner;
            void* e = stack_entry(index, inner);
            if (g_ahead != 0) restamp(text, [](double t) { return t - g_ahead; });
            l.set_bool(e && from_text(inner, e, text));
            return 1;
        });
        // VotVMPObj_CopySave(address of an empty save object, "name,name,...", "entry,entry,...") -> ok
        // Fills a save object with just the named properties of the running game's one and the listed entries of the
        // contents list, at their own numbers. Lets the player's own part be saved without the whole world.
        lua.register_function("VotVMPObj_CopySave", [](const Lua& l) -> int {
            auto* to = reinterpret_cast<UObject*>(l.get_integer());
            std::wstring names = to_wide(l.get_string());
            std::wstring wanted = to_wide(l.get_string());                 // "0,12,57"
            UObject* gm = game_mode();
            auto** slot = gm ? gm->GetValuePtrByPropertyNameInChain<UObject*>(L"saveSlot") : nullptr;
            UObject* from = slot ? *slot : nullptr;
            if (!to || !from || to->GetClassPrivate() != from->GetClassPrivate()) { l.set_bool(false); return 1; }
            auto each = [](const std::wstring& list, auto fn) {
                for (size_t a = 0; a < list.size();) { size_t b = list.find(L',', a); if (b == std::wstring::npos) b = list.size(); if (b > a) fn(list.substr(a, b - a)); a = b + 1; }
            };
            each(names, [&](const std::wstring& n) {
                FProperty* p = property(from, n);
                if (p) p->CopyCompleteValue(p->ContainerPtrToValuePtr<void>(to), p->ContainerPtrToValuePtr<void>(from));
            });
            auto* stack = CastField<FArrayProperty>(from->GetPropertyByNameInChain(L"GObjStack"));
            bool ok = stack != nullptr;
            if (ok)
            {
                void* to_list = stack->ContainerPtrToValuePtr<void>(to);
                auto* src = reinterpret_cast<TArray<uint8_t>*>(stack->ContainerPtrToValuePtr<void>(from));
                int32 top = -1;
                each(wanted, [&](const std::wstring& n) { top = std::max<int32>(top, _wtoi(n.c_str())); });
                if (top >= src->Num()) top = src->Num() - 1;
                std::wstring blank = L"(";                       // a list of that many empty entries
                for (int32 i = 0; i <= top; ++i) blank += i ? L",()" : L"()";
                blank += L")";
                ok = stack->ImportText(blank.c_str(), to_list, 0, nullptr, nullptr) != nullptr;
                auto* dst = reinterpret_cast<TArray<uint8_t>*>(to_list);
                const size_t size = stack->GetInner()->GetSize();
                each(wanted, [&](const std::wstring& n) {
                    int32 i = _wtoi(n.c_str());
                    if (ok && i >= 0 && i <= top && i < dst->Num())
                        stack->GetInner()->CopyCompleteValue(reinterpret_cast<uint8_t*>(dst->GetData()) + i * size, reinterpret_cast<uint8_t*>(src->GetData()) + i * size);
                });
            }
            l.set_bool(ok);
            return 1;
        });
        // VotVMPObj_TakeSave(address of a loaded save object, "name,name,...", all but these) -> ok
        // Copies properties of it into the running game's save object: just the named ones, or all but the named ones.
        lua.register_function("VotVMPObj_TakeSave", [](const Lua& l) -> int {
            auto* from = reinterpret_cast<UObject*>(l.get_integer());
            const std::wstring names = L"," + to_wide(l.get_string()) + L",";
            const bool all_but = l.get_bool();
            UObject* gm = game_mode();
            auto** slot = gm ? gm->GetValuePtrByPropertyNameInChain<UObject*>(L"saveSlot") : nullptr;
            UObject* to = slot ? *slot : nullptr;
            if (!from || !to || from == to || to->GetClassPrivate() != from->GetClassPrivate()) { l.set_bool(false); return 1; }
            for (FProperty* p : to->GetClassPrivate()->ForEachProperty())
                if ((names.find(L"," + p->GetName() + L",") != std::wstring::npos) != all_but)
                    p->CopyCompleteValue(p->ContainerPtrToValuePtr<void>(to), p->ContainerPtrToValuePtr<void>(from));
            l.set_bool(true);
            return 1;
        });
        // VotVMPObj_SetVel(h, vx vy vz, wx wy wz)     also wakes the object
        // VotVMPObj_Hits(handle, on): whether the game is told when it hits something
        lua.register_function("VotVMPObj_Hits", [](const Lua& l) -> int {
            Tracked* t = arg(l);
            bool on = l.get_bool();
            UObject* root;
            if (!t || !physics_root(t->actor, root)) return 0;
            Call c(root, L"SetNotifyRigidBodyCollision");
            if (c) { c.set(L"bNewNotifyRigidBodyCollision", on); c.run(); }
            return 0;
        });
        lua.register_function("VotVMPObj_SetVel", [](const Lua& l) -> int {
            Tracked* t = arg(l);
            Pose p = pose_args(l);
            UObject* root;
            if (!t || !physics_root(t->actor, root) || holder_of(root) || !simulating(root)) return 0;
            { Call c(root, L"SetPhysicsLinearVelocity"); if (c) { c.set(L"NewVel", p.loc); c.run(); } }
            { Call c(root, L"SetPhysicsAngularVelocityInDegrees"); if (c) { c.set(L"NewAngVel", p.rot); c.run(); } }
            return 0;
        });
        // VotVMPObj_Sleep(h)       stop dead where it is and stay there until something touches it
        lua.register_function("VotVMPObj_Sleep", [](const Lua& l) -> int {
            Tracked* t = arg(l);
            UObject* root;
            if (!t || !physics_root(t->actor, root) || holder_of(root) || !simulating(root)) return 0;
            // With everything joined to it: a body that sleeps between wheels that are awake stays stuck where it is for
            // seconds while somebody lifts it, and only the wheels come along.
            auto still = [](UObject* part) {
                Vec zero{};
                { Call c(part, L"SetPhysicsLinearVelocity"); if (c) { c.set(L"NewVel", zero); c.run(); } }
                { Call c(part, L"SetPhysicsAngularVelocityInDegrees"); if (c) { c.set(L"NewAngVel", zero); c.run(); } }
            };
            auto limbs = g_limbs.find(g_by_actor[t->actor]);
            still(root); if (limbs != g_limbs.end()) for (Limb& l2 : limbs->second) still(l2.part);
            { Call c(root, L"PutRigidBodyToSleep"); if (c) c.run(); }
            if (limbs != g_limbs.end()) for (Limb& l2 : limbs->second) { Call c(l2.part, L"PutRigidBodyToSleep"); if (c) c.run(); }
            return 0;
        });
        // VotVMPObj_Settles(h) -> does the game itself hold it where it lies, now or as soon as it sleeps
        lua.register_function("VotVMPObj_Settles", [](const Lua& l) -> int {
            Tracked* t = arg(l);
            UObject* root;
            l.set_bool(t && physics_root(t->actor, root) && settles(t->actor, root));
            return 1;
        });
        // VotVMPObj_Bears(h) -> nil: no open container; otherwise whether something is fastened in it
        lua.register_function("VotVMPObj_Bears", [](const Lua& l) -> int {
            Tracked* t = arg(l);
            auto* list = t ? t->actor->GetValuePtrByPropertyNameInChain<TArray<UObject*>>(L"itemsInside") : nullptr;
            if (!list) return 0;
            l.set_bool(list->Num() > 0);
            return 1;
        });
        // VotVMPObj_Wake(h)       somebody has it in their hands: it moves at once, with everything joined to it. (Pulled at while asleep,
        // it would hang where it is until the pull is strong enough to tear it loose, and lose its wheels.)
        lua.register_function("VotVMPObj_Wake", [](const Lua& l) -> int {
            Tracked* t = arg(l);
            UObject* root;
            if (!t || !physics_root(t->actor, root)) return 0;
            if (UObject* box = lister_of(t->actor)) let_loose(box);          // taken out of a cart: all of it comes loose, as when it is knocked
            if (holder_of(root) || !simulating(root)) return 0;
            auto wake = [](UObject* part) { Call c(part, L"WakeRigidBody"); if (c) c.run(); };
            wake(root);
            auto limbs = g_limbs.find(g_by_actor[t->actor]);
            if (limbs != g_limbs.end()) for (Limb& l2 : limbs->second) wake(l2.part);
            return 0;
        });
        // VotVMPObj_GetData(h) -> text      the game's own save record of the object
        lua.register_function("VotVMPObj_GetData", [](const Lua& l) -> int {
            Tracked* t = arg(l);
            std::wstring text;
            if (!t || !read_data(t->actor, text)) return 0;
            l.set_string(to_utf8(text));
            return 1;
        });
        // VotVMPObj_Sum(h) -> number      changes when GetData's text does; cheaper than handing out the text
        lua.register_function("VotVMPObj_Sum", [](const Lua& l) -> int {
            Tracked* t = arg(l);
            std::wstring text;
            if (!t || !read_data(t->actor, text)) return 0;
            uint64_t x = 1469598103934665603ull;
            for (wchar_t c : text) x = (x ^ static_cast<uint16_t>(c)) * 1099511628211ull;
            l.set_integer(static_cast<int64_t>(x));
            return 1;
        });
        // VotVMPObj_Flag(h, property) -> bool      nothing if there is no such flag
        lua.register_function("VotVMPObj_Flag", [](const Lua& l) -> int {
            Tracked* t = arg(l);
            std::wstring name = to_wide(l.get_string());
            auto* b = CastField<FBoolProperty>(property(t ? t->actor : nullptr, name));
            if (!b) return 0;
            l.set_bool(b->GetPropertyValue(b->ContainerPtrToValuePtr<void>(t->actor)));
            return 1;
        });
        // VotVMPObj_SetFlag(h, property, value) -> ok
        lua.register_function("VotVMPObj_SetFlag", [](const Lua& l) -> int {
            Tracked* t = arg(l);
            std::wstring name = to_wide(l.get_string());
            bool value = l.get_bool();
            auto* b = CastField<FBoolProperty>(property(t ? t->actor : nullptr, name));
            if (b) b->SetPropertyValue(b->ContainerPtrToValuePtr<void>(t->actor), value);
            l.set_bool(b != nullptr);
            return 1;
        });
        // VotVMPObj_Call(h, function) -> ok        a function without parameters
        lua.register_function("VotVMPObj_Call", [](const Lua& l) -> int {
            Tracked* t = arg(l);
            std::wstring fn = to_wide(l.get_string());
            Call c(t ? t->actor : nullptr, fn.c_str());
            if (c) c.run();
            l.set_bool(static_cast<bool>(c));
            return 1;
        });
        // VotVMPObj_LeaveSlot(h, slot property, function of the slot, its flag, cm) -> left
        //   Another player took this thing out of the slot it sits in and carried it further than cm away: the slot here is told.
        //   Its flag says that the thing is still right before it, which it never was on this copy, and would keep the next one out.
        lua.register_function("VotVMPObj_LeaveSlot", [](const Lua& l) -> int {
            Tracked* t = arg(l);
            const std::wstring holder = to_wide(l.get_string()), fn = to_wide(l.get_string()), flag = to_wide(l.get_string());
            const double far = l.get_number();
            auto* p = CastField<FObjectProperty>(property(t ? t->actor : nullptr, holder));
            UObject* slot = p ? *p->ContainerPtrToValuePtr<UObject*>(t->actor) : nullptr;
            bool left = false;
            Pose a, b;
            bool held;
            if (slot && !slot->IsUnreachable() && read_pose(t->actor, a, held) && read_pose(slot, b, held))
            {
                const double x = a.loc.x - b.loc.x, y = a.loc.y - b.loc.y, z = a.loc.z - b.loc.z;
                if (x * x + y * y + z * z > far * far)
                    if (Call c(slot, fn.c_str()); c)
                    {
                        c.run();
                        if (auto* f = CastField<FBoolProperty>(property(slot, flag))) f->SetPropertyValue(f->ContainerPtrToValuePtr<void>(slot), false);
                        left = true;
                    }
            }
            l.set_bool(left);
            return 1;
        });
        // VotVMPObj_LoadData(h, text) -> ok       gives an existing object a saved state (its place stays)
        lua.register_function("VotVMPObj_LoadData", [](const Lua& l) -> int {
            Tracked* t = arg(l);
            std::wstring text = to_wide(l.get_string());
            l.set_bool(t && write_data(t->actor, text));
            return 1;
        });
        // VotVMPObj_Spawn(classPath, data, x y z pitch yaw roll) -> handle or 0
        // Creates the object the way the game's own loader does: spawn, then loadData. Produces no event.
        lua.register_function("VotVMPObj_Spawn", [](const Lua& l) -> int {
            std::wstring cls_path = to_wide(l.get_string());
            std::wstring text = to_wide(l.get_string());
            Pose pose = pose_args(l);
            uint32_t h = 0;
            UObject* cls = default_object(cls_path.c_str());
            UObject* world = game_mode();
            UObject* gs = default_object(L"/Script/Engine.Default__GameplayStatics");
            if (cls && world && gs)
            {
                FTransform427 tr{};
                quat_from(pose.rot, tr.q);
                tr.t[0] = pose.loc.x; tr.t[1] = pose.loc.y; tr.t[2] = pose.loc.z;
                tr.s[0] = tr.s[1] = tr.s[2] = 1.0f;
                UObject* actor = nullptr;
                size_t before = g_events.size();
                {
                    Call c(gs, L"BeginDeferredActorSpawnFromClass");
                    c.set(L"WorldContextObject", world); c.set(L"ActorClass", cls); c.set(L"SpawnTransform", tr);
                    c.set(L"CollisionHandlingOverride", static_cast<uint8_t>(1));   // always spawn
                    c.run();
                    actor = c.get<UObject*>(L"ReturnValue");
                }
                if (actor)
                {
                    { Call c(gs, L"FinishSpawningActor"); c.set(L"Actor", actor); c.set(L"SpawnTransform", tr); c.run(); }
                    if (!text.empty()) write_data(actor, text);
                    h = track(actor);
                    std::erase_if(g_events, [&](const Event& e) { return e.kind == 1 && e.handle == h; });
                    if (Tracked* t = find(h)) { bool a; read_pose(actor, t->seen, a); t->fresh = false; }
                }
                (void)before;
            }
            l.set_integer(h);
            return 1;
        });
        // VotVMPObj_Destroy(h) -> ok        removes the object without producing an event
        lua.register_function("VotVMPObj_Destroy", [](const Lua& l) -> int {
            auto h = static_cast<uint32_t>(l.get_integer());
            Tracked* t = find(h);
            bool ok = t != nullptr;
            if (t)
            {
                UObject* actor = t->actor;
                g_by_actor.erase(actor);
                g_tracked.erase(h);
                g_dropped.push_back(h);
                std::erase_if(g_events, [&](const Event& e) { return e.handle == h; });
                Call c(actor, L"K2_DestroyActor");
                if (c) c.run();
            }
            l.set_bool(ok);
            return 1;
        });
        // VotVMPObj_Address(h) -> address or 0       for the VotVMPValue functions
        lua.register_function("VotVMPObj_Address", [](const Lua& l) -> int {
            Tracked* t = arg(l); l.set_integer(t ? reinterpret_cast<int64_t>(t->actor) : 0); return 1;
        });
        // VotVMPObj_Plug(h) -> kind, who, which      the socket its cord is in (see Socket); nothing for things without a cord
        lua.register_function("VotVMPObj_Plug", [](const Lua& l) -> int {
            Tracked* t = arg(l);
            if (!t || !t->actor->GetPropertyByNameInChain(L"obj_cord")) return 0;
            UObject* cord = cord_of(t->actor);
            if (!cord) { l.set_string("?"); l.set_string(""); l.set_string(""); return 3; }      // not made yet
            const Socket s = describe_socket(field<UObject*>(cord, L"socket"));
            l.set_string(s.kind); l.set_string(s.who); l.set_string(s.which); return 3;
        });
        // VotVMPObj_SetPlug(h, kind, who, which) -> ok       plugs it in there, or out ("-")
        lua.register_function("VotVMPObj_SetPlug", [](const Lua& l) -> int {
            Tracked* t = arg(l);
            Socket want; want.kind = std::string(l.get_string()); want.who = std::string(l.get_string()); want.which = std::string(l.get_string());
            UObject* cord = t ? cord_of(t->actor) : nullptr;
            bool ok = cord != nullptr;
            if (ok)
            {
                UObject* in = field<UObject*>(cord, L"socket");
                UObject* to = want.kind == "-" ? nullptr : find_socket(want);
                if (want.kind != "-" && !to) ok = false;
                else if (in != to || (to && field<UObject*>(to, L"cord") != cord))
                {
                    if (usable(in)) unplug(cord);
                    UObject* other = field<UObject*>(to, L"cord");
                    if (usable(other) && other != cord) unplug(other);
                    if (Call c(to ? cord : nullptr, L"connect"); c) { c.set(L"socket", to); c.set_bool(L"load", false); c.run(); }
                }
            }
            l.set_bool(ok); return 1;
        });
        // VotVMPObj_FromAddress(address) -> handle or 0       for objects Lua got from the game itself
        lua.register_function("VotVMPObj_FromAddress", [](const Lua& l) -> int {
            auto it = g_by_actor.find(reinterpret_cast<UObject*>(l.get_integer()));
            l.set_integer(it == g_by_actor.end() ? 0 : it->second);
            return 1;
        });
    }
}
