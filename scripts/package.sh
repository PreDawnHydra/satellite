#!/usr/bin/env bash
# Makes what players download, in dist/: VotVMP-<version>-windows.exe, VotVMP-<version>-linux.tar.gz (VotVMP-Setup in it) and update.txt.
# Each is one program with everything in it. The characters in tools/characters go in too, with the notice in src/installer/characters;
# they are other people's work, so they are not in the repository, and only the packs named here are taken.
# The mod loader files come from tools/loader (the UE4SS that Thunderstore's unreal_shimloader 1.1.7 carries, which
# main.dll is linked against). usage: scripts/package.sh      (build the mod first: scripts/build-native.sh)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT"
LLVM="${LLVM_BIN:-$ROOT/tools/llvm/root/usr/lib/llvm-20/bin}"; X="$ROOT/tools/xwin/sdk"
VERSION="$(sed -n 's/^S\.MOD_VERSION = "\(.*\)"/\1/p' src/lua/VotVMP/Scripts/session.lua)"
W=build/package; D=dist
if [ -n "${1:-}" ]; then VERSION="$1"; W="$2"; D="$2/dist"; fi       # package.sh <version> <empty folder>: the same under another version, to test updating (tests/installer)
P=$W/payload; rm -rf "$W"; mkdir -p "$P/loader" "$P/mod/dlls" "$D"
cmp -s tools/loader/UE4SS.dll "${UE4SS_DLL:-tools/gamerun/WindowsNoEditor/VotV/Binaries/Win64/UE4SS.dll}" || { echo "tools/loader/UE4SS.dll is not the one main.dll is built against" >&2; exit 1; }
cp tools/loader/{dwmapi.dll,UE4SS.dll,UE4SS-settings.ini} "$P/loader/"
cp -r src/lua/VotVMP/Scripts "$P/mod/Scripts"; cp build/native/main.dll "$P/mod/dlls/"
sed -i 's/^S\.MOD_VERSION = .*/S.MOD_VERSION = "'"$VERSION"'"/' "$P/mod/Scripts/session.lua"
{ echo "UE4SS (https://github.com/UE4SS-RE/RE-UE4SS)"; echo; cat tools/loader/LICENSE; echo; echo; echo "ENet (http://enet.bespin.org)"; echo; cat third_party/enet/LICENSE; echo; echo; echo "Opus (https://opus-codec.org)"; echo; cat third_party/opus/COPYING; echo; echo; echo "Share Tech Mono (the installer's font)"; echo; cat src/installer/font-license.txt; } > "$P/mod/LICENSES.txt"
echo "$VERSION" > "$P/version.txt"
if [ -f tools/characters/scientists.pak ]; then
  echo "34e57ec627f683d77b2d260cb35cfb1022e3d3c08b23aab44520275d853f6ef7  tools/characters/scientists.pak" | sha256sum -c --quiet
  mkdir "$P/mod/characters"; cp tools/characters/{scientists.pak,luther_v1sc.png,rvi_scientist_v1sc.png,sci_v1sc.png,walter_v1sc.png} "$P/mod/characters/"
  cp src/installer/characters/*.txt "$P/mod/characters/"      # the notice and the names shown in the menu
else echo "NOTE: no tools/characters, the packages come without characters"; fi
# nothing personal and nothing from the game may be in here
if find "$P" -name "config.txt" -o -name "servers.txt" -o -name "dev.txt" -o \( -name "*.pak" ! -path "$P/mod/characters/scientists.pak" \) -o -name "*.sav" | grep -q .; then echo "something in the package does not belong there" >&2; exit 1; fi
if grep -rl "$HOME" "$P"; then echo "a path of this PC is in the package" >&2; exit 1; fi
python3 - "$P" "$W/payload.bin" <<'PY'
import os, struct, sys
root, out = sys.argv[1:]
files = sorted(os.path.relpath(os.path.join(b, n), root) for b, _, ns in os.walk(root) for n in ns)
with open(out, "wb") as f:
    f.write(struct.pack("<I", len(files)))
    for n in files:
        d = open(os.path.join(root, n), "rb").read()
        f.write(struct.pack("<I", len(n)) + n.encode() + struct.pack("<I", len(d)) + d)
PY
V="${VERSION//./,},0"
cat > "$W/setup.rc" <<RC
1 24 "setup.manifest"
PAYLOAD 10 "payload.bin"
FONT 10 "font.ttf"
1 ICON "icon.ico"
1 VERSIONINFO FILEVERSION $V PRODUCTVERSION $V BEGIN
 BLOCK "StringFileInfo" BEGIN BLOCK "040904b0" BEGIN
  VALUE "FileDescription", "Voices of the Void Multiplayer Setup"
  VALUE "ProductName", "Voices of the Void Multiplayer"
  VALUE "FileVersion", "$VERSION"
 END END
 BLOCK "VarFileInfo" BEGIN VALUE "Translation", 0x409, 1200 END
END
RC
cp src/installer/{setup.manifest,font.ttf,icon.ico} "$W/"; (cd "$W" && "$LLVM/llvm-rc" /nologo /fo setup.res setup.rc)
"$LLVM/clang" --driver-mode=cl --target=x86_64-pc-windows-msvc /nologo /MT /O2 /EHsc /W3 -Wno-deprecated-declarations -Wno-everything /clang:-std=c++20 -DUNICODE -D_UNICODE -DNOMINMAX -D_WIN32_WINNT=0x0A00 \
  /imsvc "$X/crt/include" /imsvc "$X/sdk/include/ucrt" /imsvc "$X/sdk/include/um" /imsvc "$X/sdk/include/shared" /c src/installer/setup.cpp /Fo"$W/setup.obj"
"$LLVM/lld-link" /nologo /SUBSYSTEM:WINDOWS /OUT:"$W/VotVMP-Setup.exe" "$W/setup.obj" "$W/setup.res" /MANIFEST:NO /OPT:REF \
  /LIBPATH:"$X/crt/lib/x86_64" /LIBPATH:"$X/sdk/lib/um/x86_64" /LIBPATH:"$X/sdk/lib/ucrt/x86_64" kernel32.lib user32.lib gdi32.lib shell32.lib ole32.lib uuid.lib advapi32.lib comctl32.lib uxtheme.lib winhttp.lib bcrypt.lib
rm -f "$D"/VotVMP-"$VERSION"-*
cp "$W/VotVMP-Setup.exe" "$D/VotVMP-$VERSION-windows.exe"
L="$W/VotVMP-$VERSION-linux"; Z="$W/linux"; mkdir "$L" "$Z"; cp src/installer/README.txt "$L/"
cp -r "$P" "$Z/payload"; cp src/installer/{installer.py,window.py,font.ttf,icon.png} "$Z/"; echo 'import sys, installer; sys.exit(installer.main())' > "$Z/__main__.py"
gcc -O2 -static -no-pie -s -Wall -o "$W/start" src/installer/start.c
python3 - "$Z" "$W/start" "$L/VotVMP-Setup" <<'PY'
import os, sys, zipfile
root, start, out = sys.argv[1:]
with open(out, "wb") as f: f.write(open(start, "rb").read())
with zipfile.ZipFile(out, "a", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
    for n in sorted(os.path.relpath(os.path.join(b, n), root) for b, _, ns in os.walk(root) for n in ns): z.write(os.path.join(root, n), n)
PY
chmod 755 "$L/VotVMP-Setup"
tar -C "$W" --owner=0 --group=0 --numeric-owner -czf "$D/VotVMP-$VERSION-linux.tar.gz" "$(basename "$L")"
# What installers look for to know the newest version: goes into every release beside the two files, unchanged names (docs/development.md).
{ printf 'version\t%s\ngame\t%s\n' "$VERSION" "$(sed -n 's/^GAME_VERSION = "\([^"]*\)".*/\1/p' src/installer/installer.py)"
  for s in windows.exe linux.tar.gz; do f="VotVMP-$VERSION-$s"; printf '%s\t%s\t%s\t%s\n' "${s%%.*}" "$f" "$(sha256sum < "$D/$f" | cut -d' ' -f1)" "$(stat -c %s "$D/$f")"; done; } > "$D/update.txt"
ls -la "$D"/VotVMP-"$VERSION"-* "$D/update.txt"; cat "$D/update.txt"
