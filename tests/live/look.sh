# look.sh: source lib.sh first.  offscreen <copy> [dev lines] starts a copy that renders without a window; picture <copy> <out.png>
offscreen() { room || return 1; local c="$1"; shift; scripts/deploy.sh "$c" >/dev/null; printf '%s\n' "$@" > "$(bin "$c")/Mods/VotVMP/dev.txt"
  (VOTVMP_PREFIX="$(prefix "$c")" nohup scripts/run-instance.sh "$c" -vulkan -RenderOffScreen -ResX=1280 -ResY=720 >/dev/null 2>&1 &); }
picture() { local d="$(saved $1)/Screenshots/WindowsNoEditor"; find "$d" -name "*.png" -delete 2>/dev/null; echo 'local pc=VotVMP.game.controller() StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):ExecuteConsoleCommand(pc,"HighResShot 1280x720",pc)' | lua $1 3 >/dev/null; mv "$d"/*.png "$2"; }
# picture_ui <copy> <out.png>: the same with menus and text on it
picture_ui() { local d="$(saved $1)/Screenshots/WindowsNoEditor"; find "$d" -name "*.png" -delete 2>/dev/null; echo 'local pc=VotVMP.game.controller() StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):ExecuteConsoleCommand(pc,"Shot showui",pc)' | lua $1 3 >/dev/null; mv "$d"/*.png "$2"; }
