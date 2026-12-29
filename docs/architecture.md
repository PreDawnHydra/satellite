# Voices of the Void Multiplayer: Architecture Plan (draft 3)

Target game build: a09n (UE 4.27, CL-18319896). Spoiler-free: engine systems only.

## 0. Decisions from PreDawnHydra (2026-10-24)
- Platforms: universal. Windows and Linux (Wine/Proton) are both first-class.
- Connecting: direct IP with port forwarding, plus LAN/VPN (Tailscale, ZeroTier, etc.). Join codes optional later.
- Game updates: survive updates where possible; otherwise the mod must be easy to extend and upgrade (see section 10).
- Saved items belong to the host's world (sidecar per world, keyed by player ID).
- Host leaves: the session ends. Every client is disconnected with a clear message ("The host left the game" / "The server was closed") and returned to the main menu.
- Death: dead players spectate living players until respawn, and drop their items where they died.
- Voice: proximity voice chat.

### Added 2026-12-17
- Saves: multiplayer uses its own save slots so a vanilla world is never touched. A host can start a new MP world or import a copy of a solo save; the original solo save is never written to.
- Install: Thunderstore package plus a convenient standalone installer, with written Linux directions. The user runs the game through Heroic Games Launcher on Linux, so the installer must detect Heroic's game path and Wine/Proton prefix and set the dwmapi override in Heroic's per-game settings.
- Sync quality bar: existing MP attempts for this game sync poorly. Our bar is exact: anything the host sees (creatures included) is seen by every player in the same spot, doing the same thing, at the same time. Every event is synced from start to finish.

## 1. Findings (see re/findings.md)
- Game logic is ~all Blueprint (2,705 BPs) in one unencrypted, uncompressed pak (v11, no IoStore). Native /Script/VotV module is tiny.
- Zero replicated variables, zero RPCs. All sync comes from the mod.
- Engine networking compiled in (IpNetDriver, OnlineSubsystemNull, MaxPlayers 16). No Steam.
- ~870 direct player-0 lookups plus ~900 calls to the game's own lookup helpers (main choke points to redirect).
- GameMode references the day/night clock actor and the delivery drone actor.
- One per-world SaveGame mixes per-player data (position, inventory, equipment, vitals) with world state. Saves in %LOCALAPPDATA%/VotV/Saved/SaveGames.
- Community stack: UE4SS (dwmapi.dll), LogicMods paks, Binaries/Win64/Mods, Thunderstore.

## 2. Core decision: host-authoritative state sync on our own transport
A. Engine-native replication (listen server) rejected: GameMode exists only on the server and the game reaches clock/drone through it, so much client Blueprint logic would break; every BP would also need runtime-patched replication flags.
B. Chosen: every player runs the full game locally. Each client boots from a mirror of the host's world (sent on join, separate save slot so the client's own saves are untouched). On clients, world simulation (clock, events, AI decisions, spawners, delivery) is suppressed and driven by host messages. Players own their own pawn movement; the host decides everything else. Transport: UDP (ENet or GameNetworkingSockets, decided in M1) inside our C++ mod, default port 7777.

## 3. Components
- UE4SS 3.x: loader, reflection, hooks.
- VotVMP C++ mod (Mods/VotVMP/dlls/main.dll): transport, sessions, entity registry, hooks, save sidecar, player-lookup redirection.
- VotVMP LogicMod pak (stock UE 4.27 editor): multiplayer menu, player list, chat, nameplates, remote-player puppet.
- Installer (Windows + Linux): finds the game, installs/updates/uninstalls UE4SS + mod, sets the Wine/Proton dwmapi override.

## 4. Sync model
- Entity registry: map-placed actors by stable path name; runtime spawns get host-assigned net IDs (class path + transform + key props).
- Players: each client sends pawn transform, anim state, held item at ~30 Hz; others see interpolated puppets. Host keeps authoritative vitals and inventory.
- Interactions: client hooks its own interaction calls, sends "player P did X on entity E"; host runs it and broadcasts resulting state.
- Physics objects: holder owns while held, then ownership returns to host; resting objects synced at low rate with distance relevance.
- Generic property sync: per-class allow-list of BP variables read/written via reflection, diffed and sent on change.
- Clock and world events: host only; clients replay.
- Fair targeting: host's player-lookup helpers redirected to choose among all living players (nearest/random/round-robin, tunable). Host gets no priority. Targeted client plays personal effects.
- Proximity voice chat: mic capture/playback inside our C++ mod (Opus, push-to-talk or voice activation). Voice packets go over the same connection, relayed by the host. Each listener plays a speaker's voice at the speaker's puppet with distance falloff. Volume, per-player mute and input device settings in the multiplayer menu.
  Built: see "Voice chat" in docs/development.md. Each listener works out walls, ways round corners and echoes on their own PC.
- Scale: designed for 8, headroom to 16; distance relevance + delta compression.

### 4a. Rules that keep live sync smooth and recoverable
- One authority. Exactly one copy simulates the world (physics, clock, events, AI). Every other copy only displays
  it: synced objects are kinematic there and follow interpolated snapshots, so two simulations can never fight
  over a prop. The authority's own player goes through the same client path as everyone else, which is what makes
  "no host priority" true and lets the same code run as a player host or as a headless dedicated host (the game
  started with `-nullrhi` and a parked, untargetable local pawn).
- Borrowed authority for what a player touches. The player holding, pushing or driving an object simulates it and
  streams it; on release it goes back to the authority with its velocity, so handling feels instant and the
  hand-back does not pop.
- Two channels. Continuous state (transforms) is unreliable, newest-wins, sent by priority (moving and near first,
  sleeping objects not at all) and shown about 100 ms in the past. Discrete facts (spawn, destroy, pick up, put in
  a container, a door, a purchase) are reliable ordered events that the authority validates and numbers.
- Inventory and container changes are such events. A player's inventory entry lives on the authority, so a crash
  can no longer roll a player back to items they already dropped (the save-based bundle of section 5 stays as the
  storage format).
- Drift is detected, not assumed away. The authority sends periodic digests per group of objects; a copy that
  disagrees asks for those objects again. Corrections blend over a few frames unless the error is large.
- Bad connections degrade in steps: short gap, keep interpolating then hold; long gap, freeze synced objects with a
  "connection problems" notice (never run local physics on stale state); reconnect within a grace period resumes
  from the last acknowledged event number, otherwise a fresh snapshot is loaded.

## 5. Persistence
- Permanent random player ID (GUID) + display name per player, in mod config.
- Host world save is the source of truth. Per player the host keeps a bundle in
  `<Saved>/VotVMP/worlds/<world>/players/<playerID>.sav`: the personal save properties plus that player's entries
  of the save's container list (inventory, worn and carried containers), see `player_bundle.lua`.
- Sent by the player after every game save, at least every five minutes, and before leaving; collected by the host
  before it stops; put into the world a returning player receives. A new player gets a world with no personal part.

## 6. Death and respawn
- Game-over path hooked; a dying player (host included) becomes dead while the world continues.
- At the next sunrise delivery (host hooks drone arrival / clock day event) all dead players respawn at the spawn point.
- On death the player's carried items drop into the world at the death spot as normal synced objects (anyone can pick them up); the sidecar inventory is cleared accordingly.
- While dead, the player spectates: a camera following living players, cycled with a key, with a "Respawning at sunrise" banner.
- If all players are dead, host triggers normal game over for everyone; reload from last save.

## 7. Install and join
- One installer finds VotV.exe, installs UE4SS + mod, sets Linux DLL override; also updates/uninstalls. Thunderstore as a second channel.
- Main menu Multiplayer button. Host: picks or creates an MP world (or imports a copy of a solo save), optional password, max players (default 8). Join: IP or recent server, "Downloading world..." bar, drop-in/out anytime.
- Version handshake with plain-language errors.
- Phase 1 direct IP/LAN/VPN; phase 2 optional join codes via relay.
- Host leaving ends the session: clients get a notice and return to the main menu. Their mirrored world copy is discarded; their own solo saves were never touched.

## 8. Milestones
M0 tooling (UE4SS dump, SDK, cross-build, two instances on one PC under Wine). M1 see each other (connect, puppets, nameplates, chat). M2 shared world (snapshot on join, clock, suppressed client sim). M3 shared things (items, physics, interactions, inventory sidecar). M4 world events and NPCs targeting any player, death with item drop, spectating, sunrise respawn, all-dead game over. M5 voice and polish (proximity voice chat, installer, menus, 8-player soak). M6 join codes via relay (optional).

## 9. Risks
- Game updates move BPs; target one game version at a time.
- Game scans its folder for DLLs; check reaction to ours.
- Systems without clean hooks need per-system work.
- Wine/Proton performance and DLL override setup.

## 10. Surviving game updates
- Data, not code, for game specifics: every hook target, synced class and synced variable lives in a versioned data file (sync_tables/<game-version>.json), not hard-coded C++. Supporting a new game version is usually a table update.
- Look things up by name at runtime via UE reflection, so a moved/renamed Blueprint shows up as a clear "not found" in the log instead of a crash.
- Self-check on startup: the mod checks every table entry against the running game and prints a compatibility report; missing entries disable only that feature.
- Re-runnable discovery: re/tools scanner and the UE4SS dump can be re-run on a new build to diff classes and produce a draft table.
- Version handshake blocks mismatched game/mod versions with a plain-language message.
- The installer updates the mod the same way it installs it.

## 11. Exact sync for creatures and events
- One brain: AI, spawners and event logic run only on the host. On clients those actors are puppets; their own AI controllers and event timers are suppressed so they can never drift.
- Full state stream: per creature the host sends transform, velocity, animation state (montage, section, play position, blend values) and the variables that drive visuals (allow-listed per class). Clients snap with short interpolation.
- Events as state machines: each event's Blueprint state (stage, timers, targets, spawned actors) is mirrored. Clients get every stage change and spawn, so an event plays out identically from trigger to end, including for players joining mid-event (current stage in the join snapshot).
- Deterministic effects: random values the host rolls are sent as results, never re-rolled on clients.
- Relevance without gaps: distance relevance only lowers update rate; anything any player can see stays fully synced.
- Verification tool: debug overlay plus a two-instance test that compares host and client positions/states and logs drift.

## 12. Player model compatibility
- Goal: player model packs made for Multivoid and its forks (for example the Halo CE Spartans pack and the bundled scientist skins) work with our mod unchanged, so players keep their existing packs.
- Format (details in re/model_mods.md): one pak per skin, with `/Game/Mods/VOTVCoop/<name>` (a SkeletalMesh named `kerfurOmega_KelSkin` on the game's shared player skeleton, using three game material instances) plus `/Game/Mods/VOTVCoop/tex_<name>`. `<name>.png` and `<name>.txt` give the preview and title.
- Discovery: on startup, scan the r2modman/Thunderstore pak folders, `multimodel/`, `%LOCALAPPDATA%\MultiModel\Models` and our own models folder, then build a list of model names from the pak indexes.
- Selection: pick a skin in our multiplayer menu. The choice is saved in the player's persistent profile and sent at join, as the model name plus a content hash.
- Remote players: each puppet loads the mesh, then applies `tex_<name>` through dynamic material instances (same as Multivoid; confirm at runtime). It animates with the anim blueprint for that skeleton.
- Missing pack: fall back to the default body and show "missing model <name>" in the player list. Packs are never downloaded silently; the joining player is offered a download from the host (section 12a).
- Version handshake: a mismatched hash is allowed. It only produces a warning.
- Our Thunderstore package will not depend on Multivoid. Packs that list Multivoid as a dependency still install; the README will say to skip or remove the dependency.

## 12a. Skin pack download from host
- On join, the host sends the list of skin packs in use (name, file size, SHA-256 hash).
- The joining client compares the list with its own packs. For any it lacks, it shows a prompt: "The host uses N skin packs you don't have (X MB). Download them?" The choices are Download all, Choose and Skip.
- Downloads go over the existing connection, in chunks, on a low-priority channel, so they never stall sync. Each file is hash-checked before it is kept.
- Downloaded packs go to a separate folder, VotVMP/DownloadedSkins/<host>/, never into the player's own mod folders.
  - Only .pak skin packs and their .png/.txt sidecars are accepted. No DLLs, no scripts.
  - There is a size cap per pack and per session.
- Paks mount at runtime, so no restart is needed. Until a pack finishes, that player shows the default body.
- Skip means those players show the default body. A "remember my choice for this host" option avoids repeated prompts.
