-- Game-specific names for game build a09n (0.9.0). Everything the mod looks up in the game by name lives here,
-- so supporting a new game build is a table update (architecture plan, section 10).
return {
  game_version = "0.9.0",
  player_class = "mainPlayer_C",
  -- Remote player body
  body_mesh = "/Game/meshes/kerfurAnthro/sk/kerfurOmega_KelSkin.kerfurOmega_KelSkin",
  body_anim_class = "/Game/meshes/kerfurAnthro/sk/AnimBlueprint_kerfurOmega_regular.AnimBlueprint_kerfurOmega_regular_C",
  body_offset = { X = 0.0, Y = 0.0, Z = -85.0 },
  body_yaw = -90.0,
  body_scale = 0.9,
  capsule_radius = 20.0,
  capsule_half_height = 85.0, crouched_half_height = 30.0,
  nameplate_height = 105.0,
  walk_pace = 1.1,                    -- how much quicker feet go than in the game, whose steps are too few and short for its speed
  foot_bones = { "foot_R", "foot_L" }, sound_falloff = "/Game/audio/misc/att_default.att_default",
  use_functions = { "player_use", "playerUsedOn", "actionOptionIndex", "playerTryToGrab", "playerTryToHold", "playerGrabbed", "beginHoldingObject",
    "playerHandUse_LMB", "playerHandUse_RMB", "playerHitWith", "thrown" },
  near_falloff = "/Game/audio/misc/att_small.att_small",        -- for clicks and beeps that come without one of their own
  own_bodies = { "mesh_playerVisible", "Mesh" }, own_pivot = "pmPivot",     -- what the player sees of themself, and what mirrors and cameras see
  swim_depth = 20,                    -- how far the water has to reach above the player's middle to swim
  ladder_class = "ladder_C", rung_offset = 25, rung_spacing = 50,          -- the lowest rung above a ladder's foot, and the next ones
  eye_height = 70.0,
  head_share = 0.7,                   -- of looking up and down, what the head does; the eyes do the rest
  head_bone = "head", arm_bones = { "upperarm_L", "upperarm_R" }, hand_bone = "hand_R", finger_bone = "finger_3_1_R", palm = 0.75, bulky = 25, rim = 5,
  game_pack = "Paks/VotV-WindowsNoEditor.pak",        -- below the game's Content folder
  hold_roll = {},                     -- mesh name -> degrees around its length, for long things that lie wrong in the hand
  hold_socket = "held_item",          -- a skin may bring a socket of this name to say exactly where and how things are held
  first_person = { "arms", "weapon", "wSubmesh", "mesh_playerVisible" },       -- parts of the player only they see
  flashlight_component = "light_R",
  typed_on = { passwordLock_C = true },                 -- things that take what is typed while they are looked at
  -- Every death goes through these; each has a switch called "death".
  death_functions = { "/Game/main/mainPlayer.mainPlayer_C:ragdollMode", "/Game/main/mainPlayer.mainPlayer_C:fallen" },
  -- A blow with what is in the hand: the function, how far it reaches, and how hard it is.
  blow = { fn = "/Game/main/mainPlayer.mainPlayer_C:attack", reach = "armLength", with = "weaponData",
    damage = "damage_2_2BBE09C54B6F4950DED4C3A51636F41B", force = "force_12_D9A4F34E4676DD79D5E79C8B28F38D7C" },
  sleep_speed = 20, sleep_enough = 98,      -- how much faster the game runs while sleeping; a little below where it wakes the player
  vital_needs = { "food", "sleep" }, needs_after_death = 50,     -- nobody comes back only to starve at once
  -- Game helpers
  lib_cdo = "/Game/main/lib.Default__lib_C",
  gamemode_class = "mainGamemode_C",
  game_instance_class = "mainGameInstance_C",
  save_slot_class = "/Game/main/saveSlot.saveSlot_C",
  export_slot = "votvmp_export",     -- host: scratch copy of the live world, sent to joiners
  join_slot = "votvmp_join",         -- joiner: the host's world lands here, so the joiner's own saves stay untouched
  load_level_option = "PQXYyeofZ8cr5rJD4YXLVw",   -- the option string the game's own menu passes; loads hang without it
  menu_map = "menu",
  menu_widget_class = "ui_menu_C",
  -- Which top-level properties of the world save belong to one player (everything else is the shared world).
  -- The host keeps these per player and swaps them into the world a returning player receives.
  player_save_properties = {
    "playerTransform", "subLevelPlayerPositions",
    "inventoryData", "equipment", "hold", "beginEquipment",   -- beginEquipment: starter gear not handed out yet
    "health", "p_health", "maxHealth", "food", "sleep", "coffeePower", "Strength", "agility",
    "food_consumed", "food_tolerance", "battery", "flashlightBattery",
  },
  -- Per-level arrays that line up index by index with the world's level list: a player's copy is only used
  -- when it has as many entries as the world's, otherwise the world's is kept.
  player_save_aligned_arrays = { subLevelPlayerPositions = true },
  -- Carried items live in the save's shared list of container contents: the player's inventory is one fixed
  -- entry, and every saved container object (a worn backpack, a held box) names its own entry in its first
  -- integer slot. See player_bundle.lua.
  container_stack_property = "GObjStack",
  container_stack_player_index = 0,
  saved_object_struct = "struct_save",
  container_class = "/Game/objects/prop_container.prop_container_C",
  -- Storage that lies somewhere out of the world, and what in the game mode it is the storage of.
  container_of = { ["/Game/objects/prop_inventoryContainer_drone.prop_inventoryContainer_drone_C"] = "drone" },
  -- Letting go of the use key: makes the player drop what they are dragging.
  use_release_event = "InpActEvt_use_K2Node_InputActionEvent_41",
  -- Fixtures whose record holds where something is along its way rather than a state others can take over.
  fixtures_not_shared = { stepper_C = true, drone_C = true },
  -- Fixture kinds with further fields that belong to each copy (here: how many things it found itself wired to).
  fixture_own_fields = { powerControl_C = { "ints_14_%x+=%b()" } },
  fog_class = "weatherFogController_C",
  lightning_class = "/Game/objects/misc/lightningStrike.lightningStrike_C",
  -- Loose things whose record cannot be given to an existing one (it is made new, or drives or walks by itself).
  object_states_not_shared = { "^dirthole", "^ragdoll", "^ATV_", "^prop_librarian" },
  -- Parts of things that swing on a hinge: shared like loose objects.
  hinges = { "^prop_swinger", "^prop_safeDoor", "^prop_bunkhouseD[oO]or", "^prop_fridgeDoor", "^prop_microwaveDoor", "^prop_cargolift" },
  -- Parts of a record that say where such a door is: left out, the door is shared by itself.
  -- own: the thing cannot be loaded without that part, so this copy's own is put back in. The computer's: where keyboard, mouse and
  -- the like stand.
  record_left_out = { { "^prop_microwave_C", "vectors_46_%x+=%b(),?" }, { "^laptop_C$", "transforms_61_%x+=%b(),?", own = true } },
  cord_pose = "vectors_46_%x+=%b(),?",          -- how the loose end of a power cord lies
  -- Kinds that need more than their record when it is loaded into one that is already in use.
  loading = {
    laptop_C = {
      before = function(G)                    -- its screen adds the saved blocks to those it already shows
        local screen = G.gamemode().laptop
        screen.vbox_floppyBuffer:ClearChildren()
        VotVMPValue_Set(screen:GetAddress(), "bufferSlots", "", 0)
      end,
      after = function(G)                     -- the disc that is seen in the slot
        local l = G.gamemode().laptop.laptop
        local path = l.floppyType >= 0 and G.tables.disc_meshes[l.floppyType + 1]
        local mesh = path and G.asset("/Game/meshes/" .. path)
        if mesh then (l.zip and l.zipMesh or l.floppyMesh):SetStaticMesh(mesh) end      -- without a disc the game leaves the last one
      end,
    },
  },
  disc_meshes = { "floppies/floppys_floppy_R.floppys_floppy_R", "floppies/floppys_floppy_G.floppys_floppy_G", "floppies/floppys_floppy_Y.floppys_floppy_Y",
    "floppies/floppys_floppy_Bl.floppys_floppy_Bl", "zipdrive/zipdrive.zipdrive", "floppies/floppys2_floppys_floppy_B.floppys2_floppys_floppy_B",
    "floppies/floppys2_floppys_floppy_O.floppys2_floppys_floppy_O" },
  -- Machines that take in what comes near: machine, what it takes, within how many cm, the flag that makes it refuse.
  -- Things with a picture of the player's own that only show it when they are made: what makes them show it.
  shown_after = { { "^prop_flag", "setTex" }, { "^prop_poster", "settex" } },
  intakes = { { machine = "laptop_C", takes = "^prop_floppyDisc", near = 120, busy = "floppyProcess" } },
  -- Things that sit in a slot, which has to hear when another player takes them out: what, where it keeps its slot, the slot's
  -- function for it, the flag that keeps the next one out, how many cm away it has left.
  slots = { { takes = "^prop_drive_C", slot = "slot", out = "drivePulledOut", flag = "isRecentlyDetached", far = 25 } },
  -- Lists of pictures in the save. goes_with: its places are those of that kind. textures: the game keeps them loaded in this list.
  -- shown_by: things that show the picture their Index names, and the function that makes them load it (or a piece of its script).
  -- page: this player's changes only count while that page is open, the game writes the picture again whenever it saves.
  pictures = {
    { name = "photos", textures = "photos" },
    { name = "photos_phys", goes_with = 1, shown_by = "prop_photo_C", show = "loadImage" },
    { name = "drawings", shown_by = "prop_paper_drawable_C", run = "ExecuteUbergraph_prop_paper_drawable", from = 506, page = "paperDraw" },
  },
  -- The big window that gets dirty: the function that adds a splash and how often (s), what paints it, and the two functions by which
  -- a sponge's stroke is seen (see pictures.cpp). busy: while that is set the game paints nothing.
  windows = { class = "d_window_C", splash = "dirtify", splash_every = 120, open = "cv", busy = { "analogPanels", "isPlayingSignal" },
    dirt = "/Game/materials/unsorted/mat_cleanBrush_glassDirt.mat_cleanBrush_glassDirt",
    brush = "/Game/objects/prop_sponge.prop_sponge_C:wash", canvas = "/Game/objects/d_window.d_window_C:Canvas" },
  -- What TVs and radios play (see media_core.lua): where the game keeps the list of what this player has, and the page to choose on.
  media = {
    { class = "prop_tv2_C", all = "allTVs", list = "tvVids", page = "offlineTv", channel = "channel", screen = "dynmat", powered = "powered" },
    { class = "prop_radio_internet_C", with = { "^prop_radio", "^ATV_" }, list = "radioLinks", page = "onlineRadio", volume = "MediaSound" },
  },
  media_name = "name_2_AFBEF17B412C528C122223A2DE2E4BF0", media_link = "link_4_B66EE4124079103E5E15E7B765EF9EDE",
  media_is_url = "isUrl_7_1FB3BE1A435CF2A9593612ADD941B949", media_channel = "mediaChannel_(%d+)$",
  -- Switches the game does not save. set + call: write the flag, then call this. on/off: functions that do it, clear: a flag to switch off after that.
  object_extra_flags = {
    { "^prop_cookingPad", "Active", call = "upd" }, { "^prop_bbq", "Active", call = "upd" }, { "^prop_sprinkler", "Active", call = "upd" },
    { "^prop_microwave_C", "opened", on = "openDoor", off = "closeDoor" },
    -- set + line: write the flag and run that little animation of the object
    -- Doors, lids: the lock, then the latch. A door whose latch is shut here pulls itself closed, and then for everybody.
    { "^prop_swinger", "Locked" }, { "^prop_swinger", "opened", on = "open", off = "close", clear = "swinged" },
    { "^prop_safeDoor", "Locked" }, { "^prop_safeDoor", "opened", on = "open", off = "close", clear = "swinged" },
    { "^prop_bunkhouseD[oO]or", "Locked" }, { "^prop_bunkhouseD[oO]or", "opened", on = "open", off = "close", clear = "swinged" },
    { "^prop_fridgeDoor", "Locked" }, { "^prop_fridgeDoor", "opened", on = "open", off = "close", clear = "swinged" },
    { "^prop_microwaveDoor", "Locked" }, { "^prop_microwaveDoor", "opened", on = "open", off = "close", clear = "swinged" },
    { "^growingPlant", "hideDirt", call = "UserConstructionScript" },
    { "^cremator", "isClosed" }, { "^cremator", "isActive", line = "handleLimeline", call = "upd" }, { "^cremator", "pouring", call = "updPour" },
  },
  -- Things of the level that can be used but are never saved (features/fittings.lua).
  -- fields: what counts. show: what to call when a field was set from outside. start: while the flag "unless" is off, a
  -- change is made by calling this instead. vanishes: all that counts is whether it is still there.
  fittings = {
    { class = "locker_C", fields = { "opened", "head", "blockedBy" }, show = { opened = { on = { "a:Play" }, off = { "a:Reverse" } } } },
    { class = "droneConsole_C", fields = { "opened" }, show = { opened = { on = { "a:Play", "setButtonsCollision", "audio_door:Play|StartTime=0" }, off = { "a:Reverse", "setButtonsCollision", "audio_door:Play|StartTime=0" } } } },
    -- the cap over the button that deletes a signal: shut, the button behind it cannot be reached
    { class = "analogDScreenTest_C", fields = { "capOpened" }, show = { capOpened = {
      on = { "Cap:K2_SetRelativeRotation|NewRotation=(Pitch=0,Yaw=0,Roll=-90)", "button_downl_delSig:SetCollisionEnabled|NewType=QueryAndPhysics" },
      off = { "Cap:K2_SetRelativeRotation|NewRotation=(Pitch=0,Yaw=0,Roll=0)", "button_downl_delSig:SetCollisionEnabled|NewType=PhysicsOnly" } } } },
    { class = "signalDriveEraser_C", fields = { "processing" }, show = { processing = { on = { "audio_begin:Play|StartTime=0", "driverwiperDynamic:SetPlayRate|Rate=1" }, off = { "driverwiperDynamic:SetPlayRate|Rate=0" } } } },
    { class = "TheDoor_C", fields = { "moveDir" }, show = { moveDir = { on = { "open" }, off = { "close" } } } },
    { class = "dirthole_rake_C", vanishes = true },
    -- which way the lever points; the lamps are fixtures
    { class = "lightswitch_C", fields = { "a" }, show = { a = {
      on = { "Cube:SetStaticMesh|NewMesh=StaticMesh'/Game/meshes/lightswitch/lswitch_on.lswitch_on'" },
      off = { "Cube:SetStaticMesh|NewMesh=StaticMesh'/Game/meshes/lightswitch/lswitch_off.lswitch_off'" } } } },
  },
  -- Things that turn into another thing when they hit something (object_core.lua, "restless").
  turns_when_hit = { prop_garbageClump_C = true },
  -- Lifts (features/lifts.lua). platform: the part that carries things. press: what pressing the button is to the game.
  -- wide, low, high: how far around the platform's middle something counts as standing on it. behind: this far below or above
  -- its point it is held up for good, whatever the reason.
  lifts = { class = "cargoLift_C", platform = "lift", press = "NewEnumerator4", wide = 210, low = -90, high = 260, behind = 30, after_ms = 700 },
  -- Values that belong to everybody (features/share.lua, kinds in share_core.lua). where: the save, or the game mode.
  shared_values = {
    { name = "Points", kind = "sum" }, { name = "totalCompletedTaskParts", kind = "sum" }, { name = "arirReputation", kind = "sum" }, { name = "upgrades", kind = "sum" },
    { name = "emails", kind = "list" }, { name = "orders", kind = "list", twice = true }, { name = "crafts", kind = "list" },
    { name = "advancements", kind = "list" }, { name = "advancementsCompleted", kind = "list", twice = true }, { name = "advancementsNames", kind = "list" },
    { name = "catchedSignals", kind = "list" }, { name = "soldSignals", kind = "list" }, { name = "specials", kind = "list" },
    { name = "savedSignals_0", kind = "list", where = "mode", twice = true }, { name = "savedSignals_obs", kind = "list" }, { name = "savedSignals_comp_obs", kind = "list" },
    { name = "arirPranks_flirty", kind = "list", twice = true }, { name = "arirPranks_good", kind = "list", twice = true }, { name = "arirPranks_inconv", kind = "list", twice = true },
    { name = "arirPranks_mean", kind = "list", twice = true }, { name = "arirPranks_neutral", kind = "list", twice = true },
    { name = "Task", kind = "value" }, { name = "taskNew", kind = "value" }, { name = "loan", kind = "value" }, { name = "loanTime", kind = "host" },
    { name = "signals", kind = "list", where = "sky", twice = true }, { name = "coords", kind = "value", where = "sky" },
    { name = "desk", kind = "value", where = "desk" },            -- everything set on the main desk, as its own record
    { name = "hasFailedWeek", kind = "host" }, { name = "dailyDelivery", kind = "value" }, { name = "servertimeBest", kind = "value" },
  },
  -- Vehicles (features/ride.lua). step: running numbers are passed on in steps this big. call: shows the new state.
  vehicle_classes = { "/ATV", "/car1_" }, riding_field = "atv",
  sit_place = { 60, 0, -24 },         -- where a driver's body goes on a vehicle
  seated_eyes = -60,                  -- eye height above the player's middle on a chair, compared with standing
  seated_middle = { -82, 125 },
  seat_place = { 82, -150 },          -- where the body goes for somebody on a chair: ahead of and below the player's middle
  handlebar = "cq_handle", grips = { -8, 34, 9 },          -- part of the vehicle that is steered with, and the right grip on it
  vehicle_fields = {
    { "lights", call = "Upd Lights" }, { "Brake" }, { "turbo" }, { "IsDrive" }, { "fuel", step = 1 }, { "battery", step = 1 }, { "health", step = 1, call = "updHealth" },
    { "tires", call = "updTires" }, { "tiresTypes", call = "updTires" }, { "tiresDurability", step = 1 }, { "tiresFixes" }, { "hasSpareTire", call = "updSpareTire" },
    { "hasBigLights", call = "updUpgrades" }, { "hasBumper", call = "updUpgrades" }, { "hasSolar", call = "updUpgrades" }, { "hasBelt", call = "updUpgrades" },
    { "hasContainer", call = "updUpgrades" }, { "hasGuns", call = "updUpgrades" }, { "hasFloaties", call = "updUpgrades" }, { "hasMap", call = "updUpgrades" },
    { "hasRadio", call = "updUpgrades" }, { "hasAircontrol", call = "updUpgrades" }, { "hasFly", call = "updUpgrades" }, { "hasChargedEngine", call = "updUpgrades" },
    { "has_alternator", call = "updUpgrades" }, { "dirt", step = 0.1, call = "updDirt" }, { "input_left" }, { "input_right" },
  },
  vehicle_wear = { "fuel", "battery", "health", "tires", "tiresDurability", "dirt" },
  sky_class = "spaceRenderer_C", desk_get = "gatherData", desk_set = "setData",
  -- The desk while it is used (features/desk.lua).
  dishes_function = "/Game/test/analogDScreenTest.analogDScreenTest_C:dishesStop",
  desk_running = { "^comp_progress", "^DL_resPercent", "^DL_poFilterOffset", "^DL_FrFilterOffset" },
  signal_fields = { object = "object_29_E761FBB84E89C2B5F7FEC98F5EB54F9E", size = "size_4_C0BC00CB4E2BC1C588F54A9817B305BC",
    decoded = "decoded_5_A9CAC26F480C342A406FFFB77DD0AB68", level = "level_8_986E7CB3437BFD9FC9F6DF824C794EA8" },
  -- New signals in the sky are rolled on the host only.
  sky_function = "/Game/objects/spaceRenderer.spaceRenderer_C:spawnSignal",
  -- What the clock sets off by the hour: on the host only (a joined copy would place the daily order a second time).
  hourly_function = "/Game/objects/misc/daynightCycle.daynightCycle_C:func_newHour",
  -- Creatures and events (features/stage.lua).
  event_function = "/Game/objects/triggers/trigger_eventer.trigger_eventer_C:runEvent", event_class = "trigger_eventer_C",
  -- What makes things turn up in the world by chance or by the clock: runs on the host's copy only.
  stage_host_only = {
    "ticker_beehiveSpawner_C", "ticker_bp7Spawner_C", "ticker_bushSpawning_C", "ticker_deerSpawner_C", "ticker_disher_C", "ticker_dishUncalib_C",
    "ticker_egSpawner_C", "ticker_eyers_C", "ticker_flickerer_C", "ticker_fossilhoundSpawner_C", "ticker_gost_C", "ticker_hexahiveSpawner_C",
    "ticker_insomniacSpawner_C", "ticker_mannequinSpawner_C", "ticker_serverBreaker_C", "ticker_susHoleSpawner_C", "ticker_tick_C", "ticker_treeSpawner_C",
    "ticker_wispSpawner_C", "ticker_yellowWispSpawner_C", "ticker_roachSummoner_C", "ticker_surveilanceMaster_C",
    "ABplushSpawner_C", "bs_spawner_C", "bunnySpawner_C", "burgerSpawner_C", "furfurAltarSpawner_C", "greenFireSpawner_C", "impostorPropsMaster_C",
    "jellyfishPath_C", "kerfusPossessor_C", "killerWispSpawner_C", "meatEater_C", "mushroomMaster_C", "mushroomSpawner_C", "pineconeSpawner_C",
    "shroomCircle_C", "undergroundGarbageSpawner_C", "autumnLeafSpawner_C", "birchSpawner_C", "blackballSpawner_C", "ghostcarSpawner_C",
    "goreSlithersSpawner_C", "grayBoarSpawner_C", "sugarcaneGrower_C", "piramidSpawner_C", "oilStainSpawn_C",
  },
  -- Those of them that ask for the player and are shown one of all the living: whoever is nearest to them, or one by lot.
  stage_lookers_near = { "ABplushSpawner_C", "bs_spawner_C", "kerfusPossessor_C" },
  stage_lookers_lot = { "ticker_bp7Spawner_C", "ticker_susHoleSpawner_C", "mushroomMaster_C", "pineconeSpawner_C", "undergroundGarbageSpawner_C",
    "blackballSpawner_C", "grayBoarSpawner_C" },
  -- Saved things that are alive: looked after by the stage instead of the object layer (and anything made from these).
  stage_living = { "grayboar_C", "kerfurOmega_C", "eriePlushLive_C", "npc_goreSlither_C", "firetank_C" },
  stage_loyal = { "^kerfurOmega" },                  -- helpers: stay with a player until another one tells them something
  stage_echo = { "^explosion", "^arirGun_shoot" },                     -- over at once; every copy runs it for its own player
  stage_devices = { "^transformerMGPanel" },          -- puzzles laid out by chance on each copy: run by whoever used them last
  stage_deep = { "transformerMGPanel_C" },
  -- What a player does with them for themself: looking into its inventory (choice 4) and putting something in. Runs on that
  -- player's copy; the inventory itself is shared like any container.
  stage_own_use = "drone_C:actionOptionIndex=4,drone_C:playerUsedOn",
  stage_told = { drone_C = { "leaveAfter5min" } },   -- switches on them that others set directly
  stage_standing = { "drone_C", "stepper_C", "transformerMGPanel_C" },
  nudged = { { class = "windturbine_C", fields = { "rot", "targetRot", "headRotation", "bladesMomentum", "mult" } } },     -- features/nudge.lua       -- not creatures, but they travel by themselves
  -- Belongs to one player's own body or screen, or is synced elsewhere.
  stage_never = { "^playerRagdoll", "^playerSleepingPawn", "^effect_", "^weatherFogController", "^lightningStrike", "^mainPlayer", "^ui_", "Widget", "^NewBlueprint41" },
  objects_never = { "^effect_" },                    -- conditions of a player's body, saved with the player
  -- Kinds whose numbers turn over or restart by chance: only their other fields tell a change.
  -- unless: place of a number in the record = how far it has to go up (or down, if negative) to be somebody's doing
  -- (a plant's fertilizer, water and fruit).
  object_numbers_ignored = { { "^growingPlant", { [2] = 0.01, [3] = 10, [4] = -0.3 } }, { "^windturbine", {} } },
  retell_ms = 150,                       -- how often the host tells how far one running object really is
  personal_slot = "votvmp_me",           -- scratch save file for the player's own part
  -- Generated field names inside the save's structs.
  stack_items_field = "obj_11_89CC26B14C79E8F107FE6E9010A5AFC9",
  saved_object_class_field = "class_3_5267A5ED44C89294283B8CBBEC685F8A",
  saved_object_key_field = "key_64_B7A233344901C6E374869B97AEC5A257",
  saved_object_ints_field = "ints_30_E691B1324599D17904E03BB5084DEBA0",
  ints_field = "ints_5_89CC26B14C79E8F107FE6E9010A5AFC9",
  equipment_data_field = "data_5_C195F69242C9AE793196B582EDDDFC9A",
  -- Player skin packs (Multivoid-compatible layout, see re/model_mods.md)
  skin_mesh_fmt = "/Game/Mods/VOTVCoop/%s.kerfurOmega_KelSkin", skin_texture_fmt = "/Game/Mods/VOTVCoop/tex_%s.tex_%s", skin_folder = "/Game/Mods/VOTVCoop/",
}
