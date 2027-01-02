# Development and testing

Everything below is local to this machine; toolchains and game copies live in `tools/` (git-ignored).

## Build and deploy
- `scripts/build-native.sh` cross-builds `build/native/main.dll` (clang 20 in MSVC mode + lld-link + xwin SDK,
  against UE4SS headers at the commit the game's UE4SS build was made from). ENet is vendored in `third_party/enet`.
- `scripts/deploy.sh <instance>` copies the Lua scripts and the dll into a run tree (`main` or e.g. `p2`).
- `scripts/make-instance.sh <name>` makes another run tree (symlinked game data, own UE4SS and Mods folder).

## Hidden test launches (never on the real monitor)
- `scripts/run-instance.sh <instance> -nullrhi` starts a copy on the virtual display `:120` without rendering
  (about 3 GB RAM and one core each). For a rendered check use
  `VK_DRIVER_FILES=/usr/share/vulkan/icd.d/lvp_icd.json scripts/run-instance.sh <instance> -vulkan` (slow software
  rendering) and grab the frame with `xwd -display :120 -root | ffmpeg ...`.
- Stop all copies with `WINEPREFIX=$PWD/tools/wineprefix wineserver -k`. Do not `pkill -f` by the exe name from a
  shell whose own command line contains that name.
- `Mods/VotVMP/dev.txt` in a run tree turns on dev mode: `autoload=<map>` walks from boot into a map with no input,
  `auto=host` or `auto=join:<address>` starts a session, and `scripts/repl.sh <instance> < file.lua` runs Lua in the
  running game (`P(...)` prints back).
- Two-copy smoke test: main with `autoload=flatgrass` + `auto=host`, p2 with `autoload=flatgrass` +
  `auto=join:127.0.0.1`; then watch both `UE4SS.log` files for `[VotVMP]` lines.

## Things that cost time once
- Loading a level from script needs the option string the menu passes to `lib_C:loadLevel`; without it the load
  hangs forever. See `dev.lua`.
- LuaMadeSimple's `get_string` stops at the first NUL byte, so binary packets pass their length separately
  (`VotVMPNet_SendRaw`, wrapped by `VotVMPNet_Send` in `main.lua`).
- Never call `ExecuteInGameThread` from `LoopAsync` or key callbacks in this UE4SS build: it races the Lua registry
  and crashes with "Ref was not function". Use `LoopInGameThreadAfterFrames` and flags.
- `SetAnimClass`, not `SetAnimInstanceClass`. Text render components need the engine's `UnlitText` material to be
  readable in the dark.

- Do not pass whole style structs (FButtonStyle, FSlateBrush) to `SetStyle`/`SetBrush` from Lua: it crashes this
  UE4SS build. Copy the fields one by one (`menu.lua`). Simulated mouse and keyboard for menu tests:
  `DISPLAY=:120 xdotool` (hold the button about a second; the rendered copy runs at a few frames per second).
- `dev.txt` options: `slot=<name>` gives a test world a real save slot (needed for world export),
  `auto=menujoin:<address>` runs the whole main-menu join flow without clicking. Also: `autoload=menu` stops at the main menu, `menu=off` disables the menu integration.

- Never call `LoopInGameThreadAfterFrames` from inside a running loop callback: it corrupts UE4SS's loop list and the
  game crashes shortly after (access violation inside UE4SS). The mod registers exactly one loop, in `main.lua`; test
  snippets use `DEV_LOOP(fn)`. Returning true does not stop such a loop in this build.

## Deviation from the architecture plan
There is no Unreal editor on this machine, so the UI is built at run time from Lua (UMG widgets constructed in code)
instead of shipping a LogicMod pak. Game logic for milestone 1 lives in Lua; the C++ mod only carries the transport.

## Tests
A feature is not reported as working until tests that could have failed have passed (see below for the two kinds).

- Offline: `scripts/test-lua.sh` runs `tests/lua/test_*.lua` in a plain Lua 5.4 built from the UE4SS source tree.
  `test_globals.lua` fails when any file uses a name that does not exist (a local function used above its definition is one: that broke the
  Join button in 0.10.1), `test_menu.lua` builds the whole window from stand-in widgets and presses every button like a mouse. In live tests
  press buttons with `M.press(label)`; calling `M.join_server` directly skips the button.
  It covers the pure data code (`gvas.lua`, `player_bundle.lua`) against saves written by the game
  (`tests/fixtures/`), including damaged and hostile input. Set `VOTVMP_REAL_SAVES="a.sav;b.sav"` to run the generic
  checks on real saves too (read-only). When changing that code, also break it on purpose once and see a test fail.
- Live, with hidden copies. Each joiner copy needs its own Wine prefix so it has its own save folder, like a real
  second PC: `VOTVMP_PREFIX=$PWD/tools/wineprefix2 scripts/run-instance.sh p2 -nullrhi` (prefix 3 for `p3`). Stop one
  copy only with `WINEPREFIX=$PWD/tools/wineprefix2 wineserver -k`; that is also the hard-quit test.
  Rejoin checklist, all read from the live game (inventory container, worn gear, container list), not from files:
  1. a new player has an empty inventory and starter gear while the host holds items;
  2. a player with items and a worn backpack with contents leaves, their local save is deleted, the copy is
     restarted: everything is back, the host is unchanged;
  3. hard quit after a save plus unsaved changes: back at the save;
  4. two joiners restarted at the same moment each get their own character;
  5. garbage, a whole world, a cut-off file and empty data sent as a personal save are refused and the stored file
     is unchanged; a normal save is accepted afterwards;
  6. the host stops while a player has unsaved changes: the stored file has them.

Object sync:
- Offline: `tests/lua/test_objects.lua` simulates several copies with their own crude physics on a bad connection and
  compares them object by object and item by item. `SEED=7 CHAOS=12 ONLY=chaos scripts/test-lua.sh` repeats one long
  random run; the same seed gives the same run. After changing `object_core.lua` run many seeds, not one.
- Live: `source tests/live/lib.sh`, then `up main`, `up p2 ...`, `down p2` (= crash), `lua p2 3 < file.lua`. `SHOW=1`
  opens windows on the main monitor; only with the flat test map and plain items, everything else stays hidden.
  `tests/live/compare.sh main p2` says whether every object is identical, `rampage.sh` has both players swing chairs
  through furniture, `race.lua` has them take the same thing in the same instant, `busy.lua` keeps them taking and
  dropping, `cost_all.lua` and `cost_native.lua` time the mod.
- `dev.txt`: `lag=60`, `jitter=60` (ms) and `loss=10` (percent) make the connection bad.
- `FindFirstOf` walks every object in the game (16 ms in a small map). Never call it per frame; use the cached
  `G.gamemode()`, `G.local_player()` and so on.
- Known: the game itself never removes its scrape dust effect here, so dragging things for minutes slows a test copy
  down, with or without the mod.
- Fixtures: `tests/lua/test_fixtures.lua` offline; live `busy_fixtures.lua` has a player use doors and switches in reach,
  `fixtures.lua` prints all states for a diff. `ties.sh <ms> <ids>` alternates who takes an item slightly earlier.
- Weather: `tests/live/wx.sh main p2` prints it side by side. Object states: `states.lua` writes `states.out` in the mod
  folder of each copy for a diff; the last digit of a few saved vectors differs between copies and means nothing.
- A destroyed actor still passes `IsValid` in Lua until the next garbage collection; `IsActorTickEnabled` is false then.

### Death and events (tests/live)
`life.sh` (kill_player, setclock, gather, life), `pair.sh` (hidden host and joiners in a real world), `stage.sh` and
`events.sh` (start events and compare copies), `trio.sh` (bad connection, late join, dying, quitting). Real worlds and events
only ever on hidden copies. `profile.lua`, `fps.lua`, `cost_features.lua`, `cost_messages.lua` show what a frame is spent on.
- `RC_UNREAL_BUILD_STATIC` must not be defined: engine library variables would be read from the wrong place, and whether
  that breaks anything depends on the layout of each build.
- UE4SS's `RegisterHook` on engine functions called from scripts can re-run the calling script without end. Sounds and
  effects are captured by own stand-ins (`stage.cpp`).
- `StaticFindObject` takes 9 ms, 45 when nothing is found: never per event, always through a cache.
- Script hooks also fire on worker threads (animation): only look at the game thread.
- Test copies have no sound, so things that end when their sound ends pile up there. That is the test rig, not the mod.
- Clock events (new minute, new hour) do fire on joined copies; new day does not.
- `audit.sh <a> <b>` compares every value of everything the level placed on two copies: the way to find what is not shared yet.
  `hunt.sh` puts a creature between two players and moves them. `share.sh` compares money, mail and the like.
- After 10 s without a frame a test copy writes the running scripts to `stuck.txt` (loading a world also counts).
- Some actors take their own destruction as tampering and lock the game up. `VotVMPStage_Destroy` does not tell them.

### What the mod costs
Aim: under 2.5 ms per frame on average and under 4 ms in the worst frame of a hundred, in the big world on an i9-10900K.
Measure with `spikes.lua` (average, p99, worst per feature), `cost_world.lua`, `lines.lua` (where the Lua time goes), `cpu.sh`
(processor time per frame, not hidden by the frame limit). 2026-12-23: 4.2 / 13.3 ms before, 2.0 / 3.7 ms after.
- Nothing may go through thousands of things in one frame: take a slice per frame. Near and moving things often, the rest in turns.
- `FindAllOf` 15 to 30 ms and `StaticFindObject` 9 to 45 ms: never repeatedly.
- `look.sh`: a copy that renders without a window (`offscreen`) and takes pictures (`picture`), without touching the monitor.
- Packs can be mounted while the game runs (`packs.cpp`): the engine's own function is found by its first bytes. If a game
  update changes them, downloaded skins work after a restart instead.
- `packs=own` in dev.txt: only look at packs in the copy's own mod folder (the test copies share one Paks folder);
  `skins=yes|no` answers the question before joining. `VotVMP.menu.press("Label")` clicks a button, `picture_ui` shows the menu.
- **Spoilers:** the game's own characters (`sync_tables/a09n_bundled.lua`) go by neutral numbers (`game_05`) in settings, messages
  and logs. `skins.lua` hands out their names and looks only when `may_show()` is true: agreed to since the start of the game,
  or for good (`bundled_shown=1`). A player who has not agreed sees the default look on others who wear one. Keep it that way in
  anything new, and never put their names or pictures into reports. `preview.lua` draws the turning model in the menu.

### Installer and packages
`scripts/package.sh` makes `dist/VotVMP-<version>-windows.exe` and `-linux.tar.gz` (each one program with everything in it) from the built mod
and the loader in `tools/loader` (the UE4SS that unreal_shimloader 1.1.7 carries: `main.dll` is linked against exactly that one).
`src/installer/core.hpp` (Windows) and `installer.py` (Linux) follow the same rules and share the record in `VotVMP-installer/`.
- `tests/installer/run.sh` runs the same cases through both, in made-up folders, and compares every file; `heroic.py` covers Heroic's
  settings and Wine's registry. After changing one installer, change the other and run it.
- The windows (`setup.cpp`, `window.py`) are drawn like the game's own, with its menu font (Share Tech Mono, free to pass on) and nothing taken
  from the game. `tests/installer/gui.sh` clicks through both on hidden displays; look at its pictures (`build/gui-*.png`) after changes.
- **Updating:** the installer reads `update.txt` of the newest GitHub release, downloads the installer named there, checks its sha256 and lets it go
  on. So every release needs the three files of `dist/` under their own names and the tag `v<version>`: use `scripts/publish.sh`, and never
  change the form of `update.txt`, old installers read it.
- The game's version is told by the checksum at the end of its pak file (`GAME_PAK`, in both installers). Change it with `GAME_VERSION`.
- The Linux installer is a static starter (`start.c`) with a zip archive behind it, run by Python. It must stay position dependent (`-no-pie`), or
  file managers do not start it.
- Characters in `tools/characters` go into the packages, not into the repository: they are other people's work and must be removable at once
  (`src/installer/characters/README.txt`). To withdraw them, empty that folder and publish a new version (updating removes them from the
  players' folders), and delete the files of the older releases.
- `tools/gamerun/fresh` is a run tree with no loader of its own, to start what the installer made (`run-instance.sh fresh -nullrhi`
  with `VOTVMP_PREFIX`).
- Plain Wine loads the `dwmapi.dll` beside a game without being told; Proton does not. To test the registry setting, first set
  dwmapi to `builtin` for all programs, or the test cannot fail.
- `config.txt` holds the player's permanent id. Hosts keep inventories under it, so nothing may delete it or put it in a package.
- **Things in the hand:** a copy that does not render (`-nullrhi`) does not move the player's arms, so what it says about how a thing
  is held is wrong. `grips.sh` renders both copies. Long things point ahead by `Pose.hold_long`; `hold_roll` in the sync table
  turns single ones around their length.

### Bodies of other players
- The game's body animation turns the head to the player of this copy, and only while that player is in front. `VotVMPBody_Place` and
  `VotVMPBody_Look` set `customLookAt`/`lookAt`, and `lookingAtPlayer` again after each script (`body_script_ends`). High above the
  world, as in the character menu, it otherwise looks down at the player far below.
- Bodies are moved without the teleport flag except for jumps over 2 m: with it, hair and cloth do not swing from walking.
- Packs bring hair and body physics as an animation blueprint on their mesh; the engine runs it by itself. To test, measure the hair
  bones against the head while the body is on screen: bones of bodies out of sight are not updated.
- All skins move with identical bones. If one looks bent where another stands straight, it was bound to the skeleton that way.
- The menu picture goes through the brightness curve twice; `ColorGamma` in `preview.lua` undoes that.

### Fitting movements to a model (src/native/votvmp: skinmesh.hpp, fit.hpp, fitting.cpp)
Every pack hangs its model on the joints of the game's own character, wherever the model's real shoulders and hips are. So the mod reads
the surface out of the pack (the engine does not keep it), measures where the limbs bend and how wide each part is, and works out
every pose anew: arms from the real shoulders, two-bone IK for the legs with the model's own lengths and width, hands and forearms
pushed out of the outline of waist, hips and thighs. Nothing has to be set up in a pack. The default character is the measure
(`fit_reference.hpp`, made by `scripts/fit-tool.sh`) and stays as it is.
- It hooks in at the root node of the body's animation: that node gets its own copy of its routine table with the pose routine
  exchanged. Before the pack's own physics, on worker threads. If the routine does not look as expected (another game version)
  nothing is exchanged. `VotVMPFit_Wear` must follow every change of the animation class; `puppets.lua` does that.
- About 10 microseconds for each body in each frame, 40 ms once for reading a large pack.
- `tests/native/run.sh` runs recorded poses (`tests/fixtures/poses.bin`, made with `VotVMPFit_Record`) on all packs in `tools/skins_test` and
  feeds damaged packs to the reader under the address checker.
- Of the game's own characters 29 of 35 can be fitted.
- On a vehicle the body's own animation sits (`isOnAtv`) and the hands are led to the grips of the handlebar (`Puppets.hold_bar`, `T.grips`),
  for the default character too. Only the ATV was tried; other vehicles have no handlebar entry yet.

### Wording of everything a player reads

Short and plain like the game's own settings: sentence case ("Voice chat"), a label is a noun, a button a verb, a value one or
two words, a message one or two short sentences. "Back" leaves a page, "Cancel" drops something, ">" separates menu steps.
One term for one thing: character (never skin), host, player, Input device / Output device, Input volume / Output volume,
Voice activation / Push to talk, Noise suppression, Own voice echo (Off, Low, Medium, High; stored as off, soft, normal,
strong), Third person, Speaking. Device names are never cut in the list to choose from.

### Third person view (thirdperson.lua)
- The own body is a figure like those of the other players, with a camera on an arm. The game picks things up from where the camera is
  and only while the player (or their vehicle) is the view target. So the view is held at the start of an endless blend back to
  them: `GetViewTarget` names the player, the picture is the figure's. Before each frame the camera's remembered place is
  set to the player's eyes; the engine works out the picture's place again afterwards.
- When something else of the game has the view (screens, scenes), it is left alone until the player has it back.
- While the game is paused the engine works no camera out: what it remembers is the picture. `remember()` writes the figure's view there then, the player's eyes otherwise.
- To leave the view, first name the figure as view target, then the player: during an endless blend to the player the engine ignores being asked for the player.
- The arm does not feel for walls itself: `reach()` does, leaving out what the player holds, drags, wears or drives. With no room the camera goes up to the eyes and the
  figure is hidden. `tests/live/camera.sh` checks pausing, switching while paused and standing inside something.
- To test keys, a copy needs a window: `run-instance.sh main -vulkan` on the hidden display, then `xdotool`.
- A thrown item is a new actor; the old one lies hidden at 0,0,0 until garbage collection.

### Checking movement
`tests/live/moves.sh [lag=80 jitter=40 loss=5]` has the joiner walk, jump, crouch and turn, and compares their real path with the body the
host sees, after working out the delay. 2026-12-24: 2 to 4 cm at worst on a good connection, 2.5 on 80+40 ms with 5 % loss (was 12), 8 on
100+120 ms with 10 %. The bad connection acts on what a copy receives: give it to the one that watches.
- The game's player gets shorter when crouching (85 to 30): its middle drops while the feet stay. Figures are kept at full height
  and bent (`Memory.stoop` in `fit.hpp`). The seated figure's hips are far from its own place: `seat_place`, `sit_place`, `seated_middle`.

### Is everything in sync? (tests/live)
- `pair.sh <slot> p2`, then `alive main p2` (`alive.sh`): test players no longer starve during long runs.
- `use <copy> <class> [part]` (`uselib.sh`) aims at a thing and uses it as a player does; `same.sh main p2 <class>` shows what then differs. `sweep.lua` does
  that with one of every kind; `audit.sh` and `audit_objects.sh` compare every value of everything in the world afterwards.
- `re/tools/bpinfo.py <blueprint>` lists what a thing can do and knows; `re/tools/calls.py` in which order. `python3 -I re/tools/kismet.py re/tools <pak> VotV/Content/<path> [functions]` shows a blueprint's code as readable statements.
- A destroyed actor stays valid until the next cleanup, minutes in a quiet world: ask `bActorIsBeingDestroyed`.
- A copy that hangs writes what it is stuck in to `stuck.txt`. One creature went round in circles for ever because a text it is given when made did
  not reach the other copies. Anything that searches for a place for longer than two seconds is now cut short (`stand_in_trace` in `stage.cpp`).
- `climb.lua` puts a player on a ladder at a given height; `pairlook.sh` starts a pair whose host can take pictures.
- Each copy in the big world takes 3.5 GB: `up` starts none when less than 7 GB are free. On 2026-12-27 memory ran out twice
  while two copies were starting beside other work, and the system closed the Claude app. Since then a hidden copy has a cap of 6 GB, is the first the
  system would end, and stops itself below 3 GB free ("STOPPED: memory ran low" in `build/start-<copy>.txt`). Shut copies down (`down`) when done.
- `foods.sh main p2` measures how far ripening and growing have come apart. In the game's key events the crouch key is pressed with 18 and let go with 19.
- `moves.sh`: when standing up the game lifts the player two frames before it makes them tall again, so the feet seem 55 cm off for 30 ms. That is in the
  player's own copy, not in the figure.

- What a player grabs has to be awake, body and wheels alike: pulled at while asleep it hangs where it is, then tears loose and leaves its wheels
  behind. `VotVMPObj_Wake` keeps it awake in the hand, `VotVMPObj_Sleep` puts body and parts to sleep together.
- Never switch the kind of collision (`SetCollisionEnabled`) of a physics body to let it pass through others: the engine makes a new body and
  every joint to the old one is gone. `VotVMPObj_Follow` changes single answers (block, overlap) instead.
- A pile that finds no rest on one copy would be put back for ever. After four times in three seconds it is held still there (`hold_still` in
  `object_core.lua`) until a player comes near. `stats.put_back` must not go on rising in a quiet world.
- The connection outlives a game that stands still (`Net::stand_in`, a thread that answers for up to 4 minutes): entering or leaving a separate area
  loads a whole world. `tests/native/net.sh`. Who counts in which level: next point.
- Every level has one keeper, the player who has been in it longest (`keepers.lua`, protocol "Keepers"). Features ask `S.keeps(map)`, never "am I the
  host". When the last one leaves a level, `features/world_keep.lua` hands its save on, and the others merge it into theirs (about a second, once).
- No UE4SS function and none of our native ones works inside a Lua coroutine ("no instance inside lua_instances"). Spread work over frames by hand.
- The level is in the live save object right after the game's own save, not yet on disk: read it with `G.live_save()`, not from the file.
- Asking the game whether a class is a container is slow the first time (all of them: almost 2 s). `world_keep.lua` asks one now and then beforehand.
- Actors kept by pointer must go when their level does (`stage_end_play`): a trace that started from a player who was gone never ended, and the game stood still.
- Pictures of one's own body: be sure legs are in them and the player stands (`UnCrouch`), or they show nothing and prove nothing. To see that
  they could show the thin arms, unhide `arm_bones` and look again.
- One heap has one owner at a time (`causes`): next to something others move, only our own hands and feet let this copy claim more of it.
- What somebody else moves is solid here (let through, a shared pile sinks into itself and bursts apart), but it pushes and drops things on this
  copy only: `displaced` puts them back instead of
  claiming them. They are held still at once (`braced`, at most `BRACE_MS` at a time): put back over and over, two copies kept each other's half of a pile
  moving for ever, and each scrape makes a dust effect that never ends while nobody looks (11,800 of them, 3 frames per second). Live check: `tests/live/pull.sh <who takes> <n>` in a pile; the other copy must not see more things move than the taker.
- Sitting: the floor told in a seat message is a height in the world, thousands of units, not relative to the chair.
- The first person body still has its arms, a hundredth as thick; the mod hides them (`arm_bones`).

### Sleeping (sleep_core.lua, features/sleep.lua)
The game runs its whole world 20 times faster on the copy of whoever sleeps. Here that happens only while every living player in the world
sleeps. Until then a sleeper rests as quickly as alone, the clock goes on as always, and being rested wakes nobody up. Dead players do not count.

### Chance encounters
What makes things turn up by chance runs on the host's copy and asks the engine where "the player" is. The classes in `stage_lookers_near` and
`stage_lookers_lot` are shown somebody of all the living instead (`shown_to` in `stage.cpp`). `VotVMPStage_Shown()` counts whom they were shown.

### Test copies on somebody's desktop
Only when asked, only with `scripts/play-two.sh`, never through Flatpak or Heroic. A copy that holds the pointer locks the person out of
their PC (2026-12-27, it took a hard stop): these copies run with the soft pointer and a guard that closes them if one takes hold anyway.

### Character menu
- In a world the menu is the pause menu. While the game is paused nothing ticks: the preview's body is made tickable when paused, moves without being
  seen (`VisibilityBasedAnimTickOption = 0`), and each picture is asked for with `CaptureScene`. Test it paused: `pausemenu.sh`.
- The large view gets the wheel through an endless empty scroll box and the right button from Windows, because the engine keeps both to itself in menus.
- `skin_sections.lua` works out which mod a pack belongs to. Folders made by hand can hold several.
- On chairs and vehicles the game turns its camera, not the controls: always ask `G.look`.
- Crouching: the game has no figure for it, `fit.hpp` makes the pose. Hips come down by 0.4 of the leg, behind the feet; still, one foot stands ahead (`AHEAD` in `gait.hpp`);
  an ankle bends 35 degrees at most, then the heel lifts; arms hang from the shoulders and swing against the legs. The player is only 60 cm high then and the figure
  about 115, so `puppets.lua` (`squeezed`) feels for something low above and lets the figure make itself smaller there. `tests/native/crouch.sh` measures it on all
  packs. Until 0.5.0 hips sat on the ankles: knees folded up to 178 degrees and went 24 cm through the floor.
  Every pack seen so far has the 101 joints of the game's character in the same places
  (plus its own for hair and so on); where the limbs of the model really bend is measured from its surface.

### Natural movement
- `body_turn.lua`: which way the body is turned while its owner looks around. Worked out by the owner's copy and sent, so everybody sees the same.
- `gait.hpp`: where the feet go. Walking, the game's own movement leads: place, turning and timing of a foot belong together (heel, whole sole, toes) and are
  never taken apart. Its whole path is turned round to the way and run the other way for backwards; stride is hardly longer than the game's. As in the game
  feet slide about 40 % of the way; that does not show, stretched legs do. 0.4.2 nailed feet to the ground and planned steps of its own: no sliding, but legs
  at full stretch, feet pitched at the wrong moment, steps heard at another time. Do not go back to that. Standing, feet stay put and step after the body.
  Landings are told when the lowest point of the sole comes down, a moment early because sound takes its time. Tested by `tests/native/gait_test.cpp`.
- Each model walks by its own build (`measure` and `make` in `fit.hpp`): the sole (heel, toe, inner edge) is read from its surface, `stride` comes from legs, foot
  length and leg thickness against the game's character, `pace` is its inverse (`VotVMPFit_Pace`, multiplied onto `walk_pace`), the track is as wide as its legs
  need, and the hips are carried as high as its legs reach without stretching. The game's movement is only the beat and the order heel, sole, toes. All known packs
  share the game's skeleton, so leg lengths are equal; what differs is feet, thickness and width. `walk.sh` also tries feet 0.6 and 1.4 times as long.
- The game sinks its stiff toes 7 to 12 cm into the ground at each push-off; ours stay on it, so ankles differ from the game's there on purpose.
- `fit.hpp` turns waist and chest a part of the way to the look (the game's own animation turns the head) and works out sitting from the seat's height and
  front edge and the floor, which `puppets.lua` feels with traces.
- `steps.lua`: the sound of others' feet, from the ground they land on. The own player's steps stay the game's (it counts, others hear): `own_body.lua` holds its
  counter at 0 and fills it up when a foot lands.
- `own_body.lua` also puts the chosen character on the two bodies the game has for the player: the one seen when looking down, and the one mirrors see. Hidden
  joints (arms, head) are missing from a pose: `fitting.cpp` maps them through the bone container.
- Bodies only move while they are seen unless `VisibilityBasedAnimTickOption` is 0: needed within hearing distance.
- `moves.sh` compares the turn of the body and counts steps on both sides.
- How lively it all is: `SWING` in `fit.hpp` (arms, waist, hips; 1 = as in the game), the foot lift in `gait.hpp`, `HIPS`, `FAST` and `STIFF` in `body_turn.lua`.
  PreDawnHydra found the game's own amount (1) with hips turning 68 degrees too snappy and exaggerated.
- `tests/native/walk.sh` measures instead of looking: the game's recorded walk (`tests/fixtures/walk_poses.bin`), somebody changing keys and turning the mouse
  sharply (`walk_ways.lua`, with the real `body_turn.lua`), on several models: legs inside each other, how far legs reach, ankles against the game's own,
  steps told against the sole really coming down, feet sliding, jolts, knees, twist. `SOLE=ahead` writes the height of the soles in each picture.
  `VERBOSE=1` for every way, `MODEL=1 TRACE="left and right"` for each picture. 0.4.1 on the New Jersey pack: 12.7 cm, 10.9 % of the time; 0.4.2: 3.9 cm, 0.5 %.
- `walk.sh` also has somebody hammer on the keys at random on every model (`MASH=n` sequences, `SEED=n` for other ones, `VERBOSE=1` for all numbers) and
  compares with steady walking: how far feet and knees get, how fast they go past the body. Until 0.4.5 a foot leapt 25 to 60 cm in one picture when
  setting off, ending a step or giving way at the wrong moment, and knees flipped to the other side. Now `gait.hpp` always starts from where a foot is
  seen (`seen`, `late`) and `fit.hpp` limits how fast a knee swings round. After changing either, try several seeds. `walk_sim` alone needs the game's
  own character as its first model: the recorded poses belong to its bones. `tests/live/mash.sh` does the same between two running copies.
- Test copies need a display nobody else uses (`VOTVMP_DISPLAY=:97`): on one belonging to another program they die with it. "Driver/library version mismatch" from
  `nvidia-smi` = driver updated, computer not restarted: everything is drawn by the processor, about 5 pictures a second.
- To look at a movement moment by moment: `tests/native/walk_view.cpp` draws every phase from the side and the front without the game; `tests/live/film.sh`
  runs a copy whose time goes by the picture (`film=16` in dev.txt) and takes consecutive ones. Compare with the game's own walk before believing a number.
- Own steps while creeping are counted by the game itself in first person: the own body is below the floor then and hardly lifts its feet.

### Voice chat

- `voice_engine.hpp` (microphone clean-up, when it opens, Opus, late and lost packets, mixing), `voice_dsp.hpp`, `voice_rays.hpp` (how a voice gets from mouth to ear: walls, ways
  round corners, echoes, size of the room) know nothing of the game. `voice_device.cpp` is WASAPI. `voice.cpp` joins them to Lua and does the rays in the level.
  `voice_core.lua` has the rules, `features/voice.lua` runs them, `voice_page.lua` is the settings page. Sound never passes through the engine of the game.
- Offline: `tests/native/voice.sh` (made-up buildings, bad lines, also under the thread and address checkers), `tests/lua/test_voice.lua`, and
  `tests/native/voice_wine.sh` for the devices, on a sound server of its own. **No test touches the real microphone or speakers.**
- Live: `tests/live/voice.sh` (source after `lib.sh`): the microphone and the speakers of a copy are files (`voice_mic=`, `voice_out=` in dev.txt; made-up speech from
  `tests/native/voice_speech.cpp`, which also compares what was said with what was heard). `hears`, `put`, `bad_line`; `voice_cost.lua` measures, `voice_eight.lua` makes seven more talkers.
  It uses port 7790 and display `:98`, because test copies of all checkouts share one network. In the big world at most two copies.
- `tests/live/voice_views.sh`: as loud in third person and on a vehicle as in first person; from the front, left and right follow the picture.
- Measured 2026-12-26 between two copies: likeness of said and heard 0.95 or more, also at 40 ms delay each way, 40 ms jitter and 3 % loss; 0.23 ms per frame for one voice, 0.29 ms
  for eight, 17 rays; a shut door 26 dB quieter than an open one; silence beyond 150 m. Not measured: real microphones, Windows, the internet.
- Steady noise: `voice_clean.hpp` learns what fans and hum sound like and takes 12 to 20 dB out, and the microphone opens for what is left, not for how loud it is. `tests/native/voice_noise.cpp`
  prints the numbers for made-up fans, with real words if given a file; `tests/live/voice_fan.sh` does it between two copies. Until 0.5.1 a fan above about -40 dB held the microphone open for ever.
  It does not take out keyboards, music or other people: that would need a trained network (RNNoise, a download).
- Own echo (`voice_own`: off, soft, normal, strong): only the ringing of the room and echoes from walls far enough away, never the voice itself, and only while the microphone is open.
  Voice chat, the own echo included, runs only in a session (hosting with nobody there counts): the user's decision of 2026-12-27, after 0.6.2 also ran it while playing alone. Outside of one no device is open
  except for the microphone test, and the voice page says "Voice chat is active in multiplayer only." The log says which devices opened and why not ("voice: microphone open, ...").
  From mouth to ears it takes about 90 ms; walls whose echo would have come sooner are left to the ringing. Over loudspeakers "strong" does not howl with up to -6 dB of coupling (the highest tested):
  a tone that goes round becomes steady noise and is taken out. `tests/live/voice_own.sh`,
  `voice_alone.sh` (shut while alone, hosting, the real key), `voice_alone_join.sh`, `voice_own_two.sh` (two in one room).
- Some of the game's walls and floors are hit by rays from one side only (about 4 % of random rays around the base). `voice_rays.hpp` therefore calls a way open only if it is free in both directions,
  and a ray that starts inside of a part of a building goes on 30 cm farther instead of ignoring the building. Before, a voice outside came through the ground into rooms below at -42 dB.
  How thick something is counts from the first surface beside the talker to the last one before the listener, looked for from both ends: a ceiling that rays leave upwards
  made 8 m of rock 20 cm thin (-64 dB from some spots outside). `tests/live/voice_under.sh` goes through such spots.
- Rooms (`voice_hall.hpp`, since 0.7.0): the ringing is noise that dies away, each octave from 125 Hz to 8 kHz at its own speed, laid over the voice by fast convolution. All voices share the
  listener's room; a talker in another room rings that one first and comes through the door or wall with it. Until 0.6.3 eight fixed delays did this for every room: only 0.10 of the echo
  density of noise after 20 ms, 0.29 after 40, 0.6 after 80, always the same pattern. That was the "talking into a can". Now 0.96 and more from the start (`voice_test`, "dense like a real room").
  One's own echo gets there 90 ms late, so the room's answer is joined at 90 ms: small soft rooms hardly answer, as in life.
- Materials (`voice_materials.hpp`): each ray brings the name of the physical material it hit, `kind_of()` sorts the names, `STUFF` holds what they swallow by octaves (measured values
  collected by Vorländer; ground and snow after Egan, from memory), scatter and weigh. Sheet metal, ceiling boards, furniture (`THINGS`) and scattering are estimates. How long a room rings follows from
  its size, its materials and the air (Eyring). In the real world: bare concrete rooms 1.2 to 1.5 s, the carpeted ground floor 0.45 s, outside next to nothing. `tests/live/voice_rooms.sh`.
  Sound goes through fences and grates; snow on the ground swallows nearly all. Not done: standing waves, and flutter between two bare walls.
- Walls weaken by weight (mass law, three fifths of the laboratory value, or concrete would be the end of all talk): a shut metal door 25 dB, plaster and glass about the same, 20 cm of concrete near 40,
  each metre of rock 8 more. Beside an open doorway -26 dB, the same door shut -61 (2026-12-27). The game's doors shut themselves after some seconds: hold them open in tests.
  Basement to outside is silence both ways.
- Linux offers "Monitor of ..." (what the speakers play) as a microphone. It is never used: everybody would hear themselves.

## Test copies and the user's desktop

- `run-instance.sh` refuses to start a hidden copy on the real display or while the user's own game runs, and stops the copy
  when the user starts theirs (`scripts/playing.sh`, `tests/playing.sh`: until 0.4.7 the look of one copy could take the look of another for the game, and copies vanished; `tests/live/gives_way.sh` checks both and stops the copies of every checkout; until 0.4.6 it did not work with the system's Wine). `wall.sh` shuts a hidden copy off with bwrap: no real X display (its socket without a file is
  kept out by a network of its own, shared by the copies), no input devices, no session or system bus.
- **Never start a copy through Flatpak/Heroic.** umu hands the game to `flatpak-portal`, which opens it on the desktop's own
  display whatever `DISPLAY` says. On 2026-12-26 that took the mouse from the user's running game.

## The cargo lift (features/lifts.lua)

- The game hangs the platform on springs and turns the lift round when the platform falls 10 cm behind. With every copy running the lift by itself and the
  load moved by somebody else, it stuck, turned round on the spot and crushed things. Now one copy runs it (where the button was pressed) and owns
  platform and load; elsewhere it does not run at all. An idle platform is held still, on its springs it sinks differently on every copy.
- Knocks only do damage on the copy that moves a thing (`VotVMPObj_Follow` sets `canHit_0`); on the others it is pushed through its neighbours.
- What others show of riders comes about 100 ms late, so it is shifted by how far the platform went since (`shift`).
- `tests/live/lift_run.sh <copy that presses>` measures a loaded trip on both copies, `lift_ride.sh` with a rider who carries something;
  `test_objects.lua` "a lift". `tests/live/really_different.sh <copies>` lists only what is more than 1 cm apart.

## Heaps and tables (object_core.lua)

- What another player moves has no weight here and gives way to nothing: it pressed what lay there into the table top, and that fell out below when
  its own physics came back. So whatever lies within `AROUND` of it is held still until the other player is done (`hold_around`). What still jumps
  when it is let go, touched by nobody here, is put back and stays held until the local player comes near (`quiet`).
- The game lets nobody grab a thing without physics, so what the local player looks at is never held.
- `tests/live/stack.lua` stacks things as a player does, `through.lua` reports what goes through the top instead of over the edge. Shared numbers
  differ from run to run: find the table by its place. Before: about half of the things fell with two copies on a poor connection, none alone.
- `tests/live/drivebox.lua` puts a drive in a box with a left click. The game takes only drives with data on them and says nothing about empty ones.

## Losing the host

- `S.on_host_lost` (menu.lua) shows the notice, pauses, and goes to the main menu on OK, Enter or Escape. A crash is noticed after about 9 to 12 s
  (`enet_peer_timeout`), a normal quit at once: closing the game takes up to 20 s, so the connection is ended at the first EndPlay with reason Quit.
- A host who goes to their own main menu keeps the session, which is needed to load the save again after everybody died.
- A player who crashes while alone in a level costs what happened there since the last hand-over (at most 5 minutes).

## Things the engine will not move

- Some actors have a root marked as fixed (mobility static), the small piles for example. `K2_SetActorLocation...` does nothing for those and still says yes. The game makes
  them at slightly different places on every load. `set_pose` marks them as movable, but only when they have to go somewhere else.

## Keys at a low frame rate

- Measured on two drawn copies side by side (22 fps, 2026-12-27): a held key never dropped out (264 to 547 frames), of 100 taps of 50 to 90 ms 1 to 8 were lost, with and without
  the pointer guard. The mod takes about 2 ms of a 45 ms frame there.

## Pictures, TVs, blows (0.10.3)
- `StaticFindObject` tells upper from lower case in function names: `d_window_C:Canvas`, not `canvas`.
- The game paints only one thing at a time (window, sheet of paper, signal): never paint while `M.page_open()` or `M.painting()`.
- On Linux the game's own video player stands still after a jump, never reports the end of a file, and plays no plain sound file in a copy without
  sound. `media_core.lua` gives up jumping after the first time (`no_seek`). To test radios without sound, give a video file the ending `.mp3`.
- A TV only tunes in when it is made; a changed channel in its record needs `useChannel` (`tune` in `features/media.lua`). Posters and flags show a
  new picture only after `shown_after`.
- `FindAllOf` takes 30 ms in the big world: never on a timer. The game keeps lists of its own (`allTVs`), and `on_add` tells of new things.
- To strike as the game does: `mainPlayer:ExecuteUbergraph_mainPlayer(387)`. Calling `attack` from Lua counts twice.
- Not shared by choice: the files of a player's own videos, songs and pictures. Everybody needs them in their own folder.

## Findings of the first long session (0.10.4)
- **Every copy's game turns things into other things.** A pile of trash that is touched becomes a loose clump, a clump that lands becomes a pile.
  Each copy does that by itself, so a new thing has to say what it was made from (`was` in `object_core.lua`), or there is one from every copy.
  Before, a single pile became 135 pieces beside a cart. `trashfile` style logs of `on_add` and `on_drop` on the host show it best.
- **Restless things.** Three kinds are brought to rest: rocking (`ROCK_*`), tumbling on the spot (`TUMBLE_MS`), turning to and fro between two
  kinds (`TURNS`, by no longer telling the game about hits). All of them make noise without end otherwise.
- **Names of properties.** The mod loader looks names up without the trailing number: `savedSignals_0` gave `savedSignals`. Use `property()`
  in `reflect.hpp`. Values longer than `MAX_TEXT` are not sent, and the log says so.
- **Doors** of cabinets and fridges are physics things of their own, held by a hinge.
- **Carts, crates and shelves fasten what lies still in them.** This is the game's own doing (`prop_openContainer`, the parent of the trash
  cart): every step, what sleeps in its box, has weight and is attached to nothing is marked `frozen`, welded to it and put on its list
  `itemsInside`. When one of them is woken, or the cart tips over, `propAwoken` frees all of them. In the plain game a fastened thing can't be
  taken by hand either: looking at it selects the cart. Tipping the cart over is the way to get things out.
  - A welded thing has no body of its own: putting it to sleep or stopping it stops the cart, and `SetSimulatePhysics(true)` tears it off
    without the game noticing. It then stays marked, is fastened and listed again and again (109 entries for 20 things, a third of the frame
    rate), and falls through the floor of the cart. So `objects.cpp` leaves fastened things alone (`holder_of`) and frees them only through
    `propAwoken` (`let_loose`).
  - Without weight a thing is not fastened. So the mod never holds still what the game would fasten (`freeze` in `object_core.lua`, `settles`).
    Nor does it hold still a loaded cart (`bears`): then its things can be picked out one by one, which the plain game never allows, and its
    list goes wrong. Who still gets hold of one frees them all (`lister_of`, in `VotVMPObj_Wake`).
  - Two players filling one cart: each copy held still what lay beside the other's things, for ever. One copy takes the whole heap (`take_heap`).
- **Testing the cart.** Object numbers change with every session, so look the cart up by its place. The player has to stand 45 cm clear of it:
  placed inside its wall, the cart is thrown about. Towards +x from about x -2700 a step in the floor stops it. Throw things for real (`SetVel`):
  a thing that is let go and then moved by a script is taken over where it was let go. Things under the cart jam it, also in the plain game.
- **Dust that stays.** Every push of a cart leaves about 120 `eff_scrapeDust` effects that never end, also in the plain game; about 2800 of them
  halve the frame rate. The game has a setting for it (`scrapeDustEffect`). Remove them before measuring the frame rate.
- **Measuring a dark room.** Hiding the lamps' light is not enough: the lamps themselves go on glowing, and the first measurements were wrong because
  of that. Run the trigger of every switch and check each lamp. Corridor at noon, average of the picture, lamps really off: clear weather with the
  option for sunlight on 24, off 54; thick fog with the option on 74. The haze alone does that: the game draws it indoors too, in single player as well
  (`ExponentialHeightFog:SetStartDistance(3000)` brings it to 22). Made no difference: the other graphics options, lamps of other rooms, switches used
  by either player, a night slept together, snow, waiting in the dark, version 0.10.3. The game dims daylight by itself only on the lower floors.
  A sleeper with little food is woken by the game: feed test players before they sleep.
- **Light.** How bright it is indoors by day hangs on the option for sunlight: without it the sky shines three times as strong, also through walls.
  `features/weather.lua` writes all numbers that count into the log every three minutes ("light: ...").
  Lamps off, option on, clear weather, noon: 24 in single player and in a session. Decided by PreDawnHydra: lighting stays as the base game has it. The mod
  changes neither the option nor the fog, so two players with different options see the same hall at different brightness.
  Walking in and out of the lower floors dims the light along a curve: after a teleport in a test that can be off until the next door.
- **What can be taken hold of.** The game asks a thing once, when the eye falls on it, and keeps the answer until the eye leaves it. A thing without
  weight (moved by others, held still) says no. `ask again` in `object_core.lua` (`ASK_MS`) has the game ask anew when it can be taken again.
- **Empty lists.** The engine reads `field=()` as a list with one blank item. `contents.lua` writes an empty container as `()` and leaves blanks out.
  Before, every container somebody emptied had a blank item on the other copies, which asked the host for its contents with every answer, 80 times a
  second. `callers(ms)` style counting of what a copy sends, by line, shows such loops at once.
- **Comparing everything.** Writing `W.data(h)` of all objects to a file on both copies and comparing those finds what positions alone do not show.
  A comparison of two empty lists is no success: `compare.sh` says NO ANSWER (slow copies need `WAIT=8`).
- **Dead players in tests.** Who is dead is kept per save name (`worlds/<save>/life.txt`), also when the save is replaced by a fresh copy.
- **Using things in tests.** Event 41 is the press and 42 the release of the use key. A tap of both takes hold of a thing, the next one lets go.
