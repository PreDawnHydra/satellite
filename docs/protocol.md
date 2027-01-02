# Wire protocol (version 1)

Transport: ENet over UDP, default port 7777. The host is peer-authoritative relay: clients talk only to the host.
All integers are little-endian; strings are a u16 length followed by bytes. The first byte of every packet is the
message type. Source of truth: `src/lua/VotVMP/Scripts/proto.lua`.

| Channel | Use | Delivery |
|---|---|---|
| 0 | control (handshake, chat, join/leave, map) | reliable |
| 1 | player state | unreliable |
| 2 | files (skin pack download, architecture section 12a) | reliable, not used yet |
| 3 | voice | unreliable, in any order (the listener sorts) |

| Type | Name | Direction | Body |
|---|---|---|---|
| 1 | HELLO | client to host | proto u16, mod version, game version, player id (GUID), name, skin, map |
| 2 | WELCOME | host to client | your id u8, max players u8, seconds the host's game has been running f64, count u8, then {id u8, name, skin, map} per player |
| 3 | REJECT | host to client | reason text (shown to the player as is) |
| 4 | PLAYER_JOIN | host to all | id u8, name, skin, map |
| 5 | PLAYER_LEAVE | host to all | id u8, reason |
| 6 | CHAT | client to host: text. host to all: from id u8, text |
| 7 | MAP | client to host: map. host to all: id u8, map |
| 8 | SKIN_LIST | host to client | reserved for skin pack download: count u16, {name, size u32, sha256} |
| 9 | QUERY | client to host | proto u16, mod version, game version. Asks about the game without joining |
| 10 | INFO | host to client | host map, players u8, max players u8, host name. Answer to QUERY (or REJECT) |
| 11 | WORLD_REQUEST | client to host | empty. Allowed after a successful QUERY on the same connection |
| 12 | WORLD_BEGIN | host to client, file channel | size u32, game mode u8 |
| 13 | WORLD_CHUNK | host to client, file channel | up to 16 KiB of the save file |
| 14 | WORLD_END | host to client, file channel | empty; the client checks the total size |
| 16 | STATE | client to host: state. host to client: count u8, {id u8, state} |

State (40 bytes): time ms u32, position xyz f32, yaw f32 and pitch f32 of the look, velocity xyz f32, flags u16, turn of the body i16 in
hundredths of a degree (0.4.0).
Sent 20 times a second; receivers render 100 ms in the past and interpolate.

The host is always player id 1. The host rejects a HELLO when the protocol, mod version or game version differ,
or when the game is full (max_players, default 8). Nothing but HELLO is accepted from a peer before it is welcomed.

Joining from the main menu is two connections: a QUERY to learn the host's map and catch version or capacity
problems while still in the menu, then, after that map has loaded locally, a normal HELLO join. The connection is
not held open across the level load because the game thread stalls for longer than the peer timeout.

World snapshot on join: the host runs the game's own save, waits until the slot file on disk has changed and is
stable (the game writes it in the background), and sends that file. The joiner writes it to the `votvmp_join`
slot, makes it the active slot with object loading on, loads the host's map, then joins. The joiner's own saves
are never touched. After the snapshot the two worlds are not yet kept in step; that is the next part of M2.

## Personal saves (messages 20 to 22)
- `PLAYER_SAVE` (20, client to host, reliable): the sender's personal part of the save as a small save file holding
  only the properties listed in `player_save_properties` of the sync table. Sent after every save the joined game
  makes, at least every five minutes, and before leaving.
- `PLAYER_SAVED` (21, host to client): u8, 1 stored or 0 refused (the host only keeps well-formed bundles). A leaving player waits for this (up to 12 s) before disconnecting.
- `SAVE_REQUEST` (22, host to client): send a personal save now; the host asks everyone before it stops hosting.

A joined player also sends it within 200 ms of every change to their belongings. The host keeps the newest parts in
memory and writes them to disk only together with its world save, so a host crash sends world and players back to the
same moment.

The host keeps one file per player ID in `<Saved>/VotVMP/worlds/<host slot>/players/`. The world a joiner receives
has that player's stored bundle put in (personal properties, their inventory entry of the container list, and the entries of containers they carry or wear, renumbered; see `player_bundle.lua`); a player the host has never seen gets the world with the personal
properties removed, so the game starts them fresh.

## Shared clock (message 17)
- `CLOCK` (17, host to client, state channel): u32 sequence, u32 host time in ms, f32 seconds into the day, f32 total
  seconds, i32 day number, f32 speed, f32 day length. Sent unreliably about once a second; sent reliably at once
  when a player joins, when the speed changes, or when the clock jumps.
- A joined player's own clock is stopped and set every frame from these reports (`clock_follow.lua`): it continues
  at the rate the last two reports imply, holds after 10 s without reports, and refuses old or impossible values.
  On leaving, the local clock runs by itself again.

## Shared objects (messages 24 to 45)
Exact layouts are in `object_proto.lua`, the logic is in `object_core.lua` (no game calls, tested offline), the link to
the game in `features/objects.lua` and `src/native/votvmp/objects.cpp`. Everything except `STATES` is reliable and
ordered on the control channel, together with personal saves, so belongings and world change in the same order on the
host as they did for the player.

- Join: `READY` (24), then the host's list in `MANIFEST` (25) parts and `MANIFEST_END` (26). The joiner pairs it with
  what it loaded (by the game's own key, else same kind in the same place), asks for what is missing (`NEED`, 27),
  removes what is extra, and tells what its player did while loading.
- Appearing: `SPAWN` (28) from the host; `SPAWN_REQ` (29) and `SPAWN_ACK` (30) for things a joined player drops.
- Disappearing: `REMOVE` (31); `REMOVE_REQ` (32) and `REMOVE_ACK` (33) for things a joined player takes. A refused
  player loses their second copy again and answers `UNTAKEN` (42); until then the host refuses that key from them.
- Moving: `CLAIM` (34) and `OWNER` (35) decide who simulates; `STATES` (38, unreliable, 20 a second) carry movement and
  are shown 100 ms late; `RELEASE` (36) and `REST` (37) give the exact resting place.
- Containers: `BOX_OP` (43) what a player took out and put in, `BOX` (44) the contents afterwards, `BOX_REQ` (45).
- Checking: `DIGEST` (39) covers a sixteenth of all objects every 62 ms; a lasting mismatch leads to `BUCKET_REQ`
  (40) and `BUCKET` (41) and only the differing objects are repaired.

Ties: `CLAIM` and `REMOVE_REQ` carry the time the player acted, on their own clock. The host converts it with its
running estimate of that clock (kept fresh by movement messages) and half the round trip, and lets the earlier player
win up to 1.5 s back, taking the item away again with `REVOKE` (52) if necessary. Containers still go by arrival.

## Fixtures: doors, switches, lamps, locks (messages 46 to 51)
Logic in `fixture_core.lua`, link to the game in `features/fixtures.lua`. Fixtures are known by the name the level gives
them. A joiner sends `HELLO` (46), gets a checksum per fixture in `SUMS` (47) and asks for those that differ with `GET`
(48). A player next to a fixture that changes sends `REPORT` (50) and gets `ACK` (51); everyone else gets `SET` (49).
Doors are opened and closed through their own functions so that they really move; everything else loads the state.

## Weather (messages 53 and 54)
`WEATHER` (53, host to client): rain or snow, its strength and current level, fog banks, wind. Once a second
unreliably, at once and reliably when something starts or stops or a player joins. A joined copy stops rolling its own
dice (chances set to 0, given back on leaving) and is moved onto the host's values (`weather_core.lua`,
`features/weather.lua`). `STRIKE` (54): lightning at a place; lightning of a joined copy's own making is removed.
The season comes from the computer's calendar and is not sent.

## State of loose objects (messages 55 to 60)
The same six messages and logic as for fixtures, on the shared objects by number (`features/object_states.lua`). The
state is the game's own save record without identity and place. Numbers that run by themselves (timers, ripening,
cooling) are told from changes by `drift.lua` and not passed around. Switches the game does not save are listed in
`object_extra_flags` of the sync table and travel at the end of the state. Containers' contents keep their own messages.
Dirt and small debris (`int_primitive` actors) are shared objects like all others.

## Dying (messages 61 to 63)
Rules in `life_core.lua` (host), the player's side in `features/life.lua`. The game's own death is turned into an
ordinary fall by gates on its two death functions (`VotVMPGate_Add`). `DIED` (61, client to host); `DEAD_LIST` (62, host
to all, player numbers): a player on the list stays down and watches, one no longer on it comes back beside the morning
delivery. `GAME_OVER` (63): nobody is left alive, every copy lets the game's normal death run. The dead are kept by
player ID in `VotVMP/worlds/<slot>/life.txt`, written with the world save, so leaving does not help.

## Creatures and events (messages 64 to 72)
Everything that acts without being a saved object, plus the saved kinds that are alive (`stage_living` in the sync
table), is "on the stage". One player's game runs it; for everybody else it is a husk: the same actor with its scripts
switched off (`stage.cpp`), dressed and moved by the owner's reports. Ownership rules are in `stage_core.lua`.
`NEW` (64), `GONE` (65), `STATE` (66, changed fields), `POSE` (67, unreliable, 20 a second), `OWNER` (68, host only, with a
counter that marks reports of the owner before as old), `CALL` (69, a player touched a husk: the owner's copy runs it),
`PART` (70, a sound that belongs to something was started or stopped), `CUE` (71, a sound or flash), `READY` (72, asks for everything / marks its end).
- `CALL` names the player who did it: at the owner's, no screen opens and no hint shows for another player's doing. What a player does only
  for themself (`stage_own_use`: looking into an inventory) runs on their own copy instead.
- Chance and the calendar are rolled on the host only: the spawner classes in `stage_host_only` stand still on joined copies.
- What the world starts goes to a living player by lot. A dead or leaving owner's creatures are handed on; a script cannot
  resume elsewhere, so it starts afresh there with the old values.
- Creatures are after their owner, so choosing a target means choosing the owner. Twice a second the host looks around
  (`look_around`): somebody clearly nearer for 2.5 s gets the creature's attention (not within 8 s of the last change, not
  while it has somebody within 4 m), whoever hurts it gets it after 0.7 s and keeps it for 15 s, a dead or absent target is
  dropped at once. Helpers and devices (`stage_loyal`, `stage_devices`) change only when another player uses them.
- What the level itself placed is never destroyed or made anew.
- Scripted endings (going to the menu, closing the game) are reported as this player's death instead of being carried out.
- What a thing makes belongs with it (a body and the mind moving it) and is never handed on by itself.
- Echoes (`stage_echo`, blasts and shots) are run by every copy, each for its own player only.

## What belongs to everybody (messages 73 to 75)
Money, mail, orders, upgrades, tasks, signals, the main desk: listed in `shared_values` of the sync table, logic in
`share_core.lua`. Copies send what changed (`OP` 73: "30 more", "this mail added"), never the new whole. The host puts all
changes in one order and everybody applies them in it; own changes on their way stay on top until confirmed. `ASK` (75)
gets the present state as one `FULL` (74) per value. The same mail written by two copies within 10 s counts once. An
order placed by a joined player sets off the delivery on the host. The desk is read and written as the game's own record
of it; numbers that run by themselves are told from changes by `drift.lua`.

## Turbines (message 76)
`NUDGE` (76, host to clients, unreliable): where something that turns by itself stands (`nudged` in the sync table), each
about every 3 s. Every copy runs its own from the same wind.

## Hands (message 77)
`HANDS` (77): the shape in a player's hand (mesh paths and size) and their flashlight. Sent on change, `features/hands.lua`.

## Seats and vehicles (messages 78 and 79)
A vehicle moves like every other object: whoever is on it holds it. `SEAT` (78): who sits on what. `RIG` (79): lights, fuel,
tires, parts and so on, only what changed, running numbers in whole steps (`vehicle_fields`). The wheels are bodies of their
own; `objects.cpp` remembers their place and takes them along ("limbs") whenever the vehicle is placed or follows.

## Skins (messages 80 to 85)
Logic in `skin_transfer.lua`, packs on disk in `skins.lua`, their contents in `pak_index.lua`, taking a pack into the running
game in `packs.cpp`. `HAVE` (80): who wears what (name, SHA-256, size), sent on joining and on change. `ASK` (85): the same,
asked before joining. `GET` (81), `DATA` (82), `ACK` (83), `STOP` (84) on the file channel, at most 512 KB ahead of what was
confirmed. If the host lacks a pack it passes the pieces on from the player who has it and keeps nothing.
A pack is kept only when size and hash are right and it holds nothing but skin files in the skins' own folder; the engine's
hash table of paths is recomputed, so a pack cannot carry a replacement for a game file unseen. Downloads go to
`Mods/VotVMP/skins/`. What the player said no to is not offered again when joining (`skins_skipped` in config.txt), but can still
be got in Multiplayer > Character.

## Movement states (0.2.0)
Flags: bit 0 = fallen over, bits 1 to 6 = how far crouched (0 to 63), bit 7 = in the air. While seated or driving, yaw is where the
player looks; how the body sits comes with `SEAT` (78: on a chair its yaw is the body's). States are played by the sender's clock,
100 to 250 ms behind the quickest message, depending on how uneven the connection is (`puppets.lua`).

## Level things that are never saved (messages 86 to 91, 0.3.0)

Lockers, consoles, the shredder, raked holes. (The cargo lift has its own message since 0.10.0, see 102.) The same six messages as for fixtures, by the name of the thing in the level.
State text: `field=value,field=value` as listed in the sync table (`fittings`), or `there` / `gone`.

## Changes in 0.3.0

- STATE: flags are u16. Bit 0 lying, 1 to 6 how far crouched, 7 in the air, 8 on a ladder, 9 swimming. Which ladder is not told: it is the one the
  player is at.
- State of loose objects: a record may be followed by `|flag=0,flag=1`, switches the game does not save. A container's own number in its list of
  contents never travels. The host tells how one object after the other with running numbers really is, about seven a second, so that these do not come apart over hours.
- Hinged doors and lids are objects with the key `hinge/<key of what they belong to>/<part>`.
- Creatures bring all values that were set when they were made, texts, lists and records too: some do not start without.
- Food notes in its record when it was written, in seconds since the game started. Lying about it is told as 0 (now), packed away in the host's time.

## Voice chat (message 92)

20 ms of sound each, Opus at 48 kHz mono, about 32 kbit/s while somebody talks, nothing while nobody does. Rules: `voice_core.lua`.

- To the host: u8 92, u16 number, u8 flags, sound (at most 400 bytes). Flags: bit 0 first of a stretch of talking, bit 1 last.
- To a listener: u8 92, u8 player, u16 number, u8 flags, sound. The host only passes on, it never decodes.
- The host decides who gets it: the living within 170 m on the same map; the dead hear everybody; the living never get what the dead say.
- One player may send 60 a second and 60 at once; more is dropped. The host's own player is treated like anybody else.
- Sent "unsequenced": with ENet's usual unreliable delivery every packet that another one overtook is thrown away, 30 % on a line with 40 ms of jitter.

## Keepers (messages 94, 95; since 0.9.0)

Every level has one player whose copy counts, its keeper: whoever has been in it longest. It stays the keeper until it leaves; a host that
comes from the main menu with a loaded save claims the level. The host works it out (`keepers.lua`) and tells everybody.

- 94 `KEEPER`, host to all: u8 player (0 nobody), u16 turn, s2 level.
- 95 `WORLD_OF`, both ways: u16 turn, u8 player, u8 except, then an ordinary message about a level's world. All of it goes through the host.
  A turn that is not the present one is dropped, so that nothing a former keeper sent late changes anything.

Handler tables with `world = true` get such messages: `host` runs on the keeper's copy, `client` on the others in that level.

## Shared values of one level (messages 96 to 98; since 0.9.0)

The same as 73 to 75, for values that belong to a level (`where` in `shared_values`) and are decided by its keeper. 73 to 75 themselves are
shared everywhere, whatever level a player is in, and always ordered by the host.

## Handing a level on (messages 99 to 101; since 0.9.0)

When nobody is left in a level its last keeper sends its save; keepers also send it every 5 minutes and when they leave the game.

- 99 `BEGIN`: u8 last (1 = nobody is there any more), s2 level, u32 packed size, u32 size. 100 `CHUNK`: bytes, 16 KB each.
- 101 `STORED`, host to sender: arrived; a leaving player waits for it (at most 60 s).
- Packed by `lz.hpp` (18 MB become 0.7 MB). `WORLD_BEGIN` (12) has the unpacked size too: the world a joining player gets is packed the same way.

## The cargo lift (message 102; since 0.10.0)

`LIFT`: s1 name in the level, u8 player who runs it, u16 turn (one more with every press), u8 up, u8 moving, f32 how far (0 to 1), f32 height of the
point the platform hangs from. From the player who runs it to the keeper and on to the others there, every 100 ms while it moves (unreliable), and
reliably when it starts, turns or stops. An empty name asks the keeper for the state of all lifts (somebody who just came). The keeper takes the
press with the newer turn; whoever is refused gets the valid state back. Platform and load are ordinary objects of the player who runs it.

## Pictures (messages 103 to 106; since 0.10.3)

Photos, printed photos and drawings are lists in the save; a thing in the world names its picture by its place in the list. They are the same for
everybody in every level, so they go through the host, on `CH_FILE`. Rules in `pictures_core.lua`.

- 103 `BEGIN` and 104 `CHUNK` carry one picture: a new one, a changed one, or what the host says is at a place.
- 105 `PLACED`, host to sender: arrived, and where it is now. Two players may make a picture at the same moment: the later one gets another place,
  and the things that show it are renumbered with it.
- 106 `HELLO`, from a player who joins: sums of what they have. The host sends what differs.

## Dirt on the window (messages 107 and 108; since 0.10.3)

107 `STROKES`: u8 count, then s1 window, s1 brush, 6 x f32 (color, opacity, x, y, size, turn). Wiping goes to the keeper and on to the others; the random
splashes are made by the keeper only. 108 `ASK`: a player who came asks for the strokes of the last two minutes, which the world they got may lack.

## What TVs and radios play (message 109; since 0.10.3)

`STATE`: s1 name of the player inside the game, s1 the thing it was started on, s2 file or link, u8 is a link, u8 plays, u8 what comes next, f32 volume (-1: not
told), f32 second, f32 length. From whoever has the page open to the keeper, from the keeper to all at every change and every 5 s. Files are not sent:
only a file or link in the player's own list is ever opened. Rules in `media_core.lua`.

## Blows (message 110; since 0.10.3)

`HURT`: u8 player, f32 damage, 3 x f32 push. To the host the player is the one who is hit, from the host the one who struck. The copy of whoever strikes decides
who was hit; the host checks that both live, are in the same level and near each other. Shots and blasts need no message: every copy runs them for its own player.

## Power cords and discs (since 0.10.3)

In the state of loose objects (55 to 60) `plug=<kind>:<who>:<which>` after the `|` says where a cord is plugged in, `plug=-` that it hangs loose.

## The signal desk (messages 111 and 112; since 0.10.4)
What goes on at the desk is split into lanes (view, scan, dishes, download, processing, playing, log), see `desk_core.lua`. Whoever did something
to a lane last leads it: their copy runs it, the others show what it says. Lanes nobody touched are led by the keeper of the level.
- `LANE` (111) says how a lane stands, `ASK` (112) asks for all of them. What is set on the desk, the saved signals and the drives go
  through the shared values (messages 96 to 98) and the objects as before; fields in `desk_running` are left to the lanes.

## Changes in 0.10.4
- `SPAWN_REQ` carries `was`, the id of the thing the new one was made from, next to `prev` (the same for one the host has not answered yet). The
  host refuses it when that thing is still there or was already turned into something by somebody else.
- `CLAIM` has a second flag, `load`: the thing lies on something the sender moves. Such a claim takes over what was only bumped.
  `OWNER` says with its second flag that it is the no to a claim of the receiver.
- `CUE` (71) kinds 4 and 5: a sound from a player using something, at its place. 5 = heard so late that the receiver may have made it itself.
- Records as text (values, contents, parameters of events) are written and read against a fresh record of the same kind, so that 0 and
  "no" are part of the text. Before, they were left out, and the reader filled in what a fresh record starts with (a read mail came back unread).
- The cap over the signal desk's delete button is one of the level things that are never saved (messages 86 to 91).
