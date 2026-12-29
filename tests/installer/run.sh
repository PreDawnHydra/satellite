#!/usr/bin/env bash
# Installs, updates and removes the packaged mod in made-up game folders, with both installers, and compares every file.
# usage: tests/installer/run.sh       (after scripts/package.sh; the windows themselves: gui.sh)   Needs wine for the Windows one; touches nothing of the user's.
cd "$(git rev-parse --show-toplevel)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
PKG=build/package; L="$PKG/VotVMP-$(cat $PKG/payload/version.txt)-linux"; P="$PKG/payload"; fails=0; n=0
ok() { n=$((n+1)); if eval "$2"; then :; else fails=$((fails+1)); echo "FAIL [$WHO] $1"; fi; }
export WINEDEBUG=-all WINEPREFIX="$PWD/tools/wineprefix" DISPLAY="${VOTVMP_DISPLAY:-:120}" PULSE_SERVER=unix:/nonexistent
pgrep -f "Xvfb $DISPLAY" >/dev/null || { Xvfb "$DISPLAY" -screen 0 1280x720x24 >/dev/null 2>&1 & sleep 1; }
run() {   # run install|uninstall game|profile <dir>
  if [ $WHO = windows ]; then wine $PKG/VotVMP-Setup.exe /$1 /$2 "Z:${3//\//\\}" /quiet /log "Z:$T/log" >/dev/null 2>&1; local r=$?; cat "$T/log" 2>/dev/null; return $r
  else local a=(); [ $1 = uninstall ] && a=(--uninstall); HOME="$T/home" "$L/VotVMP-Setup" --yes "${a[@]}" --$2 "$3" 2>&1; fi
}
sum() { (cd "$1" && find . -type f | LC_ALL=C sort | xargs -d '\n' sha256sum) 2>/dev/null; }
game() { local d="$T/$WHO $1 ü/WindowsNoEditor"; mkdir -p "$d/VotV/Binaries/Win64" "$d/VotV/Content/Paks"; echo exe > "$d/VotV.exe"; echo exe > "$d/VotV/Binaries/Win64/VotV-Win64-Shipping.exe"; echo pak > "$d/VotV/Content/Paks/a.pak"; echo "$d"; }
mkdir -p "$T/home"

for WHO in linux windows; do
  # a clean game
  G="$(game clean)"; B="$G/VotV/Binaries/Win64"; before="$(sum "$G")"
  run install game "$G" >/dev/null; ok "install ends well" "[ $? = 0 ]"
  for f in dwmapi.dll UE4SS.dll UE4SS-settings.ini; do ok "$f in place" "cmp -s '$P/loader/$f' '$B/$f'"; done
  ok "the mod is complete" "diff -r '$P/mod/Scripts' '$B/Mods/VotVMP/Scripts' >/dev/null && cmp -s $P/mod/dlls/main.dll '$B/Mods/VotVMP/dlls/main.dll'"
  ok "the characters are there, with their notice" "diff -r '$P/mod/characters' '$B/Mods/VotVMP/characters' >/dev/null && grep -q 'upon the owner' '$B/Mods/VotVMP/characters/README.txt'"
  ok "the mod is switched on" "[ -f '$B/Mods/VotVMP/enabled.txt' ]"
  # update: old files go, the player's stay
  echo old > "$B/Mods/VotVMP/Scripts/gone.lua"; echo broken > "$B/Mods/VotVMP/Scripts/main.lua"; echo "player_id=abc" > "$B/Mods/VotVMP/config.txt"; mkdir "$B/Mods/VotVMP/skins"; echo s > "$B/Mods/VotVMP/skins/a.pak"; echo x > "$B/Mods/VotVMP/characters/withdrawn.pak"
  run install game "$B" >/dev/null
  ok "update replaces the scripts" "diff -r '$P/mod/Scripts' '$B/Mods/VotVMP/Scripts' >/dev/null"
  ok "update takes characters away that it no longer brings" "[ ! -e '$B/Mods/VotVMP/characters/withdrawn.pak' ] && [ -f '$B/Mods/VotVMP/characters/scientists.pak' ]"
  ok "update keeps settings and characters" "grep -q abc '$B/Mods/VotVMP/config.txt' && [ -f '$B/Mods/VotVMP/skins/a.pak' ]"
  run uninstall game "$G" >/dev/null; ok "uninstall ends well" "[ $? = 0 ]"
  ok "uninstall keeps settings and characters" "grep -q abc '$B/Mods/VotVMP/config.txt' && [ -f '$B/Mods/VotVMP/skins/a.pak' ]"
  rm -rf "$B/Mods"; ok "uninstall leaves the game as it was" "[ \"\$(sum '$G')\" = '$before' ]"

  # another loader, in other letters, with other mods
  G="$(game modded)"; B="$G/VotV/Binaries/Win64"; mkdir -p "$B/Mods/Other/Scripts"; echo other > "$B/Mods/Other/Scripts/main.lua"; echo "Other : 1" > "$B/Mods/mods.txt"
  echo theirs > "$B/ue4ss.dll"; echo theirproxy > "$B/dwmapi.dll"; echo theirini > "$B/UE4SS-settings.ini"; before="$(sum "$G")"
  run install game "$G" >/dev/null
  ok "one loader only" "[ \$(ls '$B' | grep -ic '^ue4ss.dll$') = 1 ] && cmp -s $P/loader/UE4SS.dll \"\$(ls -d '$B'/* | grep -i '/ue4ss.dll$')\""
  ok "other mods untouched" "grep -q other '$B/Mods/Other/Scripts/main.lua' && grep -q 'Other : 1' '$B/Mods/mods.txt'"
  run install game "$G" >/dev/null; run uninstall game "$G" >/dev/null
  ok "their loader comes back after an update too" "[ \"\$(sum '$G')\" = '$before' ]"
  # they put in a newer loader after us: it is theirs
  run install game "$G" >/dev/null; f="$(ls -d "$B"/* | grep -i '/ue4ss.dll$')"; echo newer > "$f"; run uninstall game "$G" >/dev/null
  ok "a loader changed since is left alone" "grep -q newer '$f' && grep -rq theirs '$B/VotVMP-installer/backup'"

  # the loader in a folder of its own
  G="$(game nested)"; B="$G/VotV/Binaries/Win64"; mkdir -p "$B/ue4ss/Mods"; echo theirs > "$B/ue4ss/UE4SS.dll"; echo theirproxy > "$B/dwmapi.dll"; echo m > "$B/ue4ss/Mods/mods.txt"; before="$(sum "$G")"
  run install game "$G" >/dev/null
  ok "goes into the loader's own folder" "[ -f '$B/ue4ss/Mods/VotVMP/Scripts/main.lua' ] && [ ! -e '$B/UE4SS.dll' ] && [ ! -e '$B/Mods' ]"
  run uninstall game "$G" >/dev/null; ok "and out of it again" "[ \"\$(sum '$G')\" = '$before' ]"

  # mod manager's profile
  M="$T/$WHO profile/shimloader/mod"; mkdir -p "$M/Other"; echo o > "$M/Other/x"; cp $P/loader/UE4SS.dll "$T/$WHO profile/ue4ss.dll"; before="$(sum "$T/$WHO profile")"
  out="$(run install profile "$T/$WHO profile")"; ok "profile: only the mod" "[ -f '$M/VotVMP/Scripts/main.lua' ] && [ ! -e '$M/../../dwmapi.dll' ]"
  ok "profile: fitting loader, no remark" "! grep -q unreal_shimloader <<< \"\$out\""
  echo other > "$T/$WHO profile/ue4ss.dll"; out="$(run install profile "$M")"; ok "profile: other loader is mentioned" "grep -q unreal_shimloader <<< \"\$out\""
  cp $P/loader/UE4SS.dll "$T/$WHO profile/ue4ss.dll"; run uninstall profile "$T/$WHO profile" >/dev/null; ok "profile: as it was" "[ \"\$(sum '$T/$WHO profile')\" = '$before' ]"

  # refusals
  mkdir -p "$T/empty"; run install game "$T/empty" >/dev/null; ok "no game: refused" "[ $? != 0 ] && [ -z \"\$(ls -A '$T/empty')\" ]"
  G="$(game locked)"; B="$G/VotV/Binaries/Win64"; before="$(sum "$G")"; chmod a-w "$B"; run install game "$G" >/dev/null; r=$?; chmod u+w "$B"
  ok "protected folder: says so, changes nothing" "[ $r != 0 ] && [ \"\$(sum '$G')\" = '$before' ]"
done

# either removes what the other installed
WHO=windows; G="$(game cross)"; before="$(sum "$G")"; echo theirs > "$G/VotV/Binaries/Win64/ue4ss.dll"; before="$(sum "$G")"
run install game "$G" >/dev/null; WHO=linux; run uninstall game "$G" >/dev/null; ok "Linux removes what Windows installed" "[ \"\$(sum '$G')\" = '$before' ]"
run install game "$G" >/dev/null; WHO=windows; run uninstall game "$G" >/dev/null; ok "Windows removes what Linux installed" "[ \"\$(sum '$G')\" = '$before' ]"

WHO=heroic; python3 tests/installer/heroic.py "$L/VotVMP-Setup" "$T" || fails=$((fails+1))

# the game's version: told by the end of its pak file
for WHO in linux windows; do
  G="$(game version)"; out="$(run install game "$G")"; ok "another version of the game is mentioned" "grep -q 'does not appear to be version 0.9.0-n' <<< \"\$out\""
  (head -c 121 /dev/zero; head -c 41 /dev/zero; sed -n 's/^GAME_PAK = "\([0-9a-f]*\)".*/\1/p' src/installer/installer.py | xxd -r -p; head -c 160 /dev/zero) > "$G/VotV/Content/Paks/VotV-WindowsNoEditor.pak"
  out="$(run install game "$G")"; ok "the right version gets no remark" "grep -q installed <<< \"\$out\" && ! grep -q 'does not appear' <<< \"\$out\""
done
echo "$n checks, $fails failed"; [ $fails = 0 ]
