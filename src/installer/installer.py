"""Voices of the Void Multiplayer: installer for Linux. Without arguments it opens its window (window.py).

  VotVMP-Setup --game DIR            the game's folder
  VotVMP-Setup --profile DIR         a mod manager's profile (the folder with "shimloader" in it)
  VotVMP-Setup --uninstall           remove the mod; settings, downloaded characters and saves stay
  VotVMP-Setup --yes                 do not ask, no window
  VotVMP-Setup --text                ask in the terminal
  VotVMP-Setup --start               with the window, but begin at once (how a newer installer goes on for an older one)
  VotVMP-Setup --updates URL         look for newer versions there instead (for tests); "none" does not look

Follows the same rules and the same record file as the Windows installer (core.hpp explains them). scripts/package.sh packs
it with everything it installs into one file: a small starter (start.c) followed by a zip archive, which Python runs.
Needs nothing but Python 3 and, for the window, GTK 3. Without GTK it asks through zenity, kdialog or the terminal.
"""
import argparse, hashlib, io, json, os, re, shutil, subprocess, sys, tarfile, time, urllib.request, zipfile, zlib

HERE = os.path.dirname(os.path.abspath(__file__))              # the packed file, or the folder in a source tree
PACKED = zipfile.ZipFile(HERE) if os.path.isfile(HERE) else None
FOLDER = os.path.dirname(HERE) if PACKED else HERE
EXE = "VotV-Win64-Shipping.exe"
KEPT = ("config.txt", "servers.txt", "skins")
OVERRIDE = "dwmapi=n,b"
HOME = os.path.expanduser("~")
GAME_VERSION = "0.9.0-n"                                      # what the mod is made for (core.hpp has the same two)
GAME_PAK = "56065b874f3bfc685e67b17e96cfcbbad9c55248"         # and how to tell: the checksum at the end of the game's pak file
OTHER_GAME = "This game does not appear to be version %s. The mod is made for that version and may not work." % GAME_VERSION
RELEASES = "https://github.com/PreDawnHydra/satellite/releases"


class Problem(Exception):
    pass


# ---- files -----------------------------------------------------------------------------------------------------
def read(p):
    with open(p, "rb") as f:
        return f.read()


def write(p, data):
    os.makedirs(os.path.dirname(p), exist_ok=True)
    t = p + ".new"
    try:
        with open(t, "wb") as f:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        os.replace(t, p)
    except OSError as e:
        try:
            os.remove(t)
        except OSError:
            pass
        raise Problem("Could not write %s (%s)." % (p, e.strerror))


def asset(name):
    """A file the installer brings along."""
    try:
        return PACKED.read(name) if PACKED else read(os.path.join(HERE, name))
    except (KeyError, OSError, zipfile.BadZipFile, zlib.error):
        raise Problem("The installer is corrupted. Download it again.")


def assets(folder):
    if PACKED:
        return sorted(n for n in PACKED.namelist() if n.startswith(folder + "/") and not n.endswith("/"))
    return sorted(os.path.relpath(os.path.join(b, n), HERE) for b, _, ns in os.walk(os.path.join(HERE, folder)) for n in ns)


def digest(d):
    return "%08x-%d" % (zlib.crc32(d), len(d))


def find_file(d, name):
    try:
        for f in os.listdir(d):
            if f.lower() == name.lower():
                return os.path.join(d, f)
    except OSError:
        pass
    return None


def game_folder(d):
    for sub in ("", "VotV/Binaries/Win64", "Binaries/Win64", "WindowsNoEditor/VotV/Binaries/Win64"):
        p = os.path.join(d, sub) if sub else d
        if os.path.isfile(os.path.join(p, EXE)):
            return os.path.normpath(p)
    try:
        for f in sorted(os.listdir(d)):
            p = os.path.join(d, f, "WindowsNoEditor/VotV/Binaries/Win64")
            if os.path.isfile(os.path.join(p, EXE)):
                return p
    except OSError:
        pass
    return None


def loader_root(win64):
    own = os.path.join(win64, "ue4ss")
    return own if os.path.isdir(own) and find_file(own, "UE4SS.dll") else win64


def has_mod(mods):
    return os.path.isfile(os.path.join(mods, "VotVMP/Scripts/main.lua"))


def installed(mods):
    """The version of the mod in there, "" when it does not say, None without a mod."""
    if not has_mod(mods):
        return None
    try:
        m = re.search(rb'(?m)^S\.MOD_VERSION = "([^"]*)"', read(os.path.join(mods, "VotVMP/Scripts/session.lua")))
    except OSError:
        m = None
    return m.group(1).decode("utf-8", "replace") if m else ""


def newer(a, b):
    """Is version a newer than b?"""
    n = [[int(x) for x in re.findall(r"\d+", v)] for v in (a, b)]
    return n[0] > n[1]


def version():
    return asset("payload/version.txt").decode().strip()


class Record:
    def __init__(self, win64):
        self.dir = os.path.join(win64, "VotVMP-installer")
        self.path = os.path.join(self.dir, "record.txt")
        self.files = {}
        if os.path.isfile(self.path):
            for line in read(self.path).decode("utf-8", "replace").splitlines():
                c = line.split("\t")
                if len(c) >= 3 and c[0] in ("added", "replaced"):
                    self.files[c[2]] = [c[0], c[1], c[3] if len(c) > 3 else ""]

    def save(self):
        out = ["version\t" + version()] + ["%s\t%s\t%s\t%s" % (v[0], v[1], k, v[2]) for k, v in sorted(self.files.items())]
        write(self.path, ("\n".join(out) + "\n").encode())


def put_mod(mods, settings_from=None):
    mod = os.path.join(mods, "VotVMP")
    fresh, old, now = (os.path.join(mod, n) for n in ("Scripts.new", "Scripts.old", "Scripts"))
    for d in (fresh, old):
        shutil.rmtree(d, ignore_errors=True)
    files = [(n[len("payload/mod/"):], asset(n)) for n in assets("payload/mod")]     # all read before anything is changed
    for rel, data in files:
        to = os.path.join(fresh, rel[8:]) if rel.startswith("Scripts/") else os.path.join(mod, rel)
        if not os.path.isfile(to) or read(to) != data:
            write(to, data)
    characters = os.path.join(mod, "characters")                 # what this version no longer brings goes
    for n in os.listdir(characters) if os.path.isdir(characters) else ():
        if "characters/" + n not in dict(files):
            remove(os.path.join(characters, n))
    try:
        if os.path.isdir(now):
            os.rename(now, old)
        os.rename(fresh, now)
    except OSError as e:
        if os.path.isdir(old) and not os.path.isdir(now):
            os.rename(old, now)
        raise Problem("Could not put the mod's files in place (%s)." % e.strerror)
    shutil.rmtree(old, ignore_errors=True)
    # the player's name and permanent id come along: hosts know them by it
    if settings_from and not os.path.exists(os.path.join(mod, "config.txt")):
        for k in ("config.txt", "servers.txt"):
            p = os.path.join(settings_from, "VotVMP", k)
            if os.path.isfile(p):
                write(os.path.join(mod, k), read(p))
    write(os.path.join(mod, "enabled.txt"), b"")


def remove(p):
    try:
        shutil.rmtree(p) if os.path.isdir(p) and not os.path.islink(p) else os.remove(p)
    except OSError as e:
        raise Problem("Could not remove %s (%s)." % (p, e.strerror))


def remove_mod(mods):
    mod = os.path.join(mods, "VotVMP")
    if not os.path.isdir(mod):
        return
    for f in os.listdir(mod):
        if f.lower() not in KEPT:
            remove(os.path.join(mod, f))
    if not os.listdir(mod):
        os.rmdir(mod)


def put_loader_file(rec, win64, d, name):
    data = asset("payload/loader/" + name)
    there, to = find_file(d, name), os.path.join(d, name)
    rel = os.path.relpath(to, win64)
    known = rec.files.get(rel)
    if not there:
        if known and known[0] == "replaced":
            known[1] = digest(data)
        else:
            rec.files[rel] = ["added", digest(data), ""]
        rec.save()
        return write(to, data)
    now = read(there)
    if now == data:
        return
    if known and known[1] == digest(now):
        known[1] = digest(data)
        rec.save()
        return write(to, data)
    kept = os.path.basename(there)
    write(os.path.join(rec.dir, "backup", kept), now)
    rec.files[rel] = ["replaced", digest(data), kept]
    rec.save()
    if kept != name:
        remove(there)
    write(to, data)


def install_game(win64, settings_from=None):
    rec, root = Record(win64), loader_root(win64)
    rec.save()
    put_mod(os.path.join(root, "Mods"), settings_from)
    f = find_file(root, "UE4SS.dll")
    same = f and read(f) == asset("payload/loader/UE4SS.dll")
    if not same or not find_file(root, "UE4SS-settings.ini"):
        put_loader_file(rec, win64, root, "UE4SS-settings.ini")
    put_loader_file(rec, win64, root, "UE4SS.dll")
    if root == win64 or not find_file(win64, "dwmapi.dll"):
        put_loader_file(rec, win64, win64, "dwmapi.dll")


def uninstall_game(win64):
    for root in {loader_root(win64), win64}:
        remove_mod(os.path.join(root, "Mods"))
    rec, left = Record(win64), False
    for rel, (how, h, backup) in rec.files.items():
        at = os.path.join(win64, rel)
        if os.path.exists(at) and digest(read(at)) != h:      # changed since: not ours any more
            left |= how == "replaced"
            continue
        if os.path.exists(at):
            remove(at)
        if how == "replaced":
            write(os.path.join(os.path.dirname(at), backup), read(os.path.join(rec.dir, "backup", backup)))
    if left:
        remove(rec.path)
    elif os.path.isdir(rec.dir):
        remove(rec.dir)
    mods = os.path.join(win64, "Mods")
    if os.path.isdir(mods) and not os.listdir(mods):
        os.rmdir(mods)


def profile_mods(d):
    """The mods folder of a mod manager's profile, from the profile, its shimloader folder or the mods folder itself."""
    for sub in ("shimloader/mod", "mod", ""):
        p = os.path.normpath(os.path.join(d, sub))
        if os.path.isdir(p) and p.endswith("shimloader/mod"):
            return p
    return None


def profile_loader_fits(mods):
    f = find_file(os.path.dirname(os.path.dirname(mods)), "UE4SS.dll")
    return not f or read(f) == asset("payload/loader/UE4SS.dll")


# ---- Wine: the game must be allowed to load the dwmapi.dll next to it ----------------------------------------------
def with_override(value):
    """WINEDLLOVERRIDES with our entry; everything else in it stays. The same text when it is already allowed."""
    keep = []
    for group in filter(None, (g.strip() for g in value.split(";"))):
        names, _, order = group.partition("=")
        names = [n.strip() for n in names.split(",")]
        mine = [n for n in names if n.lower() in ("dwmapi", "dwmapi.dll", "*dwmapi")]
        if mine and order.strip().lower().startswith("n"):
            return value
        rest = [n for n in names if n not in mine]
        if rest:
            keep.append(",".join(rest) + "=" + order if "=" in group else ",".join(rest))
    return ";".join(keep + [OVERRIDE])


def heroic_folders():
    return [d for d in (HOME + "/.config/heroic", HOME + "/.var/app/com.heroicgameslauncher.hgl/config/heroic") if os.path.isdir(d)]


def heroic_games():
    """[{win64, settings (json path), id, prefix, mods (when it starts a mod manager's profile)}]"""
    out = []
    for h in heroic_folders():
        try:
            games = json.loads(read(h + "/sideload_apps/library.json")).get("games", [])
        except (OSError, ValueError):
            continue
        for g in games:
            exe = (g.get("install") or {}).get("executable") or ""
            win64 = os.path.basename(exe).lower() in ("votv.exe", EXE.lower()) and game_folder(os.path.dirname(exe))
            if not win64:
                continue
            e = {"win64": win64, "id": g["app_name"], "settings": "%s/GamesConfig/%s.json" % (h, g["app_name"]), "mods": None, "prefix": None}
            try:
                s = json.loads(read(e["settings"]))[e["id"]]
                e["prefix"] = s.get("winePrefix")
                m = re.search(r'--mod-dir[ =]+(?:"([^"]+)"|(\S+))', s.get("launcherArgs") or "")
                if m:
                    e["mods"] = unix_path(m.group(1) or m.group(2), e["prefix"])
            except (OSError, ValueError, KeyError):
                pass
            out.append(e)
    return out


def unix_path(p, prefix):
    m = re.match(r"^([A-Za-z]):[\\/](.*)$", p)
    if not m:
        return p if os.path.isdir(p) else None
    rest, drive = m.group(2).replace("\\", "/"), m.group(1).lower()
    roots = ["/"] if drive == "z" else []
    for pre in filter(None, (prefix, prefix and prefix + "/pfx")):
        roots.append("%s/dosdevices/%s:" % (pre, drive))
    for r in roots:
        if os.path.isdir(os.path.join(r, rest)):
            return os.path.realpath(os.path.join(r, rest))
    return None


def running(*names):
    for pid in filter(str.isdigit, os.listdir("/proc")):
        try:
            args = read("/proc/%s/cmdline" % pid).split(b"\0")
        except OSError:
            continue
        for a in args[:2]:
            if re.split(r"[\\/]", a.decode("utf-8", "replace"))[-1].lower() in names:
                return True
    return False


def set_heroic(e):
    """Returns True when the setting is there, changed or not; raises Problem when Heroic has to be closed first."""
    try:
        whole = json.loads(read(e["settings"]))
        s = whole[e["id"]]
    except (OSError, ValueError, KeyError):
        return False
    env = s.setdefault("enviromentOptions", [])                  # Heroic's own spelling
    entry = next((x for x in env if x.get("key") == "WINEDLLOVERRIDES"), None)
    before = entry["value"] if entry else ""
    after = with_override(before)
    if entry and before == after:
        return True
    if running("heroic", "heroic.bin"):
        raise Problem("Heroic is running and would overwrite the new settings. Close Heroic completely and run the installer again.")
    if entry:
        entry["value"] = after
    else:
        env.append({"key": "WINEDLLOVERRIDES", "value": after})
    backup = e["settings"] + ".before-votvmp"
    if not os.path.exists(backup):
        write(backup, read(e["settings"]))
    write(e["settings"], json.dumps(whole, indent=2, ensure_ascii=False).encode())
    return True


def prefix_of(win64):
    """The Wine folder the game itself lies in, if it does."""
    p = win64
    while p != "/":
        if os.path.basename(p) == "drive_c" and os.path.isfile(os.path.join(os.path.dirname(p), "user.reg")):
            return os.path.dirname(p)
        p = os.path.dirname(p)
    return None


def set_prefix(prefix):
    """Allows it for this game only, in the registry of a Wine folder. False when that Wine is running."""
    reg = os.path.join(prefix, "user.reg")
    key = r"[Software\\Wine\\AppDefaults\\%s\\DllOverrides]" % EXE
    text = read(reg).decode("utf-8", "surrogateescape")
    if key in text:
        section = text.split(key, 1)[1].split("\n[", 1)[0]
        if re.search(r'"\*?dwmapi"="native', section):
            return True
    if running("wineserver", "wineserver64"):
        return False
    if key in text:
        head, tail = text.split(key, 1)
        line, _, rest = tail.partition("\n")
        parts = rest.split("\n[", 1)
        parts[0] = re.sub(r'(?m)^"\*?dwmapi"=.*\n?', "", parts[0])
        text = head + key + line + '\n"dwmapi"="native,builtin"\n' + "\n[".join(parts)
    else:
        text = text.rstrip("\n") + '\n\n%s %d\n"dwmapi"="native,builtin"\n' % (key, int(time.time()))
    if not os.path.exists(reg + ".before-votvmp"):
        write(reg + ".before-votvmp", read(reg))
    write(reg, text.encode("utf-8", "surrogateescape"))
    return True


BY_HAND = """One manual step is required: Wine must be allowed to load the mod.
Set this environment variable for the game:

    WINEDLLOVERRIDES     dwmapi=n,b

Heroic: the game's Settings, Advanced, Environment Variables.
Lutris: right-click the game, Configure, Runner options, DLL overrides: dwmapi and n,b.
Steam: the game's Properties, Launch Options:  WINEDLLOVERRIDES="dwmapi=n,b" %command%
Bottles: the bottle's Settings, DLL Overrides: dwmapi, native then builtin."""


# ---- finding things ------------------------------------------------------------------------------------------------
class Target:
    def __init__(self, label, kind, folder, heroic=None):
        self.label, self.kind, self.folder, self.heroic = label, kind, folder, heroic      # kind: game, profile

    @property
    def mods(self):
        return self.folder if self.kind == "profile" else os.path.join(loader_root(self.folder), "Mods")

    @property
    def shown(self):
        """The folder as a person knows it: the one with VotV.exe in it."""
        end = "/VotV/Binaries/Win64"
        return self.folder[:-len(end)] if self.kind == "game" and self.folder.endswith(end) else self.folder

    @property
    def has_settings(self):
        return os.path.isfile(os.path.join(self.mods, "VotVMP/config.txt"))


def target_at(folder):
    """The game or mod manager's profile in a folder a person points at, or None."""
    here = os.path.realpath
    g = game_folder(folder)
    if g:
        return Target("Game folder", "game", g, next((x for x in heroic_games() if here(x["win64"]) == here(g)), None))
    m = profile_mods(folder)
    if m:
        return Target("Mod manager profile", "profile", m, next((x for x in heroic_games() if x["mods"] and here(x["mods"]) == here(m)), None))
    return None


def find_targets(found=lambda t: None):
    """The most likely first. Calls found(target) for each as soon as it is known."""
    out, seen = [], set()

    def add(*a):
        t = Target(*a)
        k = os.path.realpath(t.folder)
        if k not in seen:
            seen.add(k)
            out.append(t)
            found(t)

    games = heroic_games()
    for g in games:                                              # started with a mod manager's profile
        if g["mods"] and os.path.isdir(g["mods"]):
            add("Heroic (mod profile)", "profile", g["mods"], g)
    for g in games:
        if not g["mods"]:
            add("Heroic (game folder)", "game", g["win64"], g)
    for m in (HOME + "/.config/r2modmanPlus-local/VotV/profiles", HOME + "/.var/app/com.github.ebkr.r2modman/config/r2modmanPlus-local/VotV/profiles"):
        if os.path.isdir(m):
            for p in sorted(os.listdir(m)):
                mods = profile_mods(os.path.join(m, p))
                if mods:
                    add("Mod manager profile \"%s\"" % p, "profile", mods)
    started = {os.path.realpath(g["win64"]) for g in games}
    user = os.path.basename(HOME)
    roots = [FOLDER, os.path.dirname(FOLDER), HOME + "/.config/itch/apps", HOME + "/.var/app/io.itch.itch/config/itch/apps", HOME + "/Games", HOME + "/Downloads", HOME + "/Desktop",
             HOME + "/Documents", HOME + "/.wine/drive_c", HOME + "/.local/share/bottles/bottles", HOME + "/.var/app/com.usebottles.bottles/data/bottles/bottles",
             "/run/media/" + user, "/media/" + user, "/mnt"]
    deadline = time.time() + 8
    walked = set()
    for r in roots:
        for base, dirs, names in os.walk(r):                     # does not follow links
            if base in walked or time.time() > deadline:
                dirs[:] = []
                continue
            walked.add(base)
            if EXE in names:
                if os.path.realpath(base) not in started:
                    add("Game folder", "game", base)
                dirs[:] = []
            if base[len(r):].count("/") >= 6:
                dirs[:] = []
            dirs[:] = [d for d in dirs if not d.startswith(".") and d.lower() not in ("node_modules", "windows", "engine", "content", "proc", "sys")]
    return out


def other_game(t, others):
    """Is the game known to be another version than the mod is made for? Nothing is said when a profile's game is not known."""
    games = [t.folder] if t.kind == "game" else [t.heroic["win64"]] if t.heroic else [o.folder for o in others if o.kind == "game"]
    if len(games) != 1:
        return False
    try:
        with open(os.path.join(games[0], "../../Content/Paks/VotV-WindowsNoEditor.pak"), "rb") as f:
            f.seek(-221, os.SEEK_END)
            return f.read(61)[41:].hex() != GAME_PAK
    except OSError:
        return True


# ---- doing it ------------------------------------------------------------------------------------------------------
NOT_FOUND = "Voices of the Void was not found in this folder. Select the folder that contains VotV.exe."


def carry_out(t, others, uninstall=False):
    """Installs, updates or removes. Returns (what to tell, whether BY_HAND has to be told too)."""
    if running(EXE.lower()):
        raise Problem("The game is running. Close it and try again.")
    if uninstall:
        remove_mod(t.mods) if t.kind == "profile" else uninstall_game(t.folder)
        return "Mod removed.\nSaves, settings and downloaded characters were kept.", False
    for n in ("dwmapi.dll", "UE4SS.dll", "UE4SS-settings.ini"):
        asset("payload/loader/" + n)                             # a damaged download is noticed before anything is changed
    # Heroic first: if it has to be closed, nothing has been changed yet
    ready = set_heroic(t.heroic) if t.heroic else False
    settings = next((o.mods for o in others if o.folder != t.folder and o.has_settings), None)
    text = "Version %s installed.\nStart the game and select Multiplayer in the main menu." % version()
    if t.kind == "profile":
        put_mod(t.folder, settings)
        ready = ready or not t.heroic
        if not profile_loader_fits(t.folder):
            text += "\n\nThis profile uses a different mod loader version. If Multiplayer does not appear in the main menu, update \"unreal_shimloader\" in your mod manager."
    else:
        install_game(t.folder, settings)
        if not ready:
            p = prefix_of(t.folder)
            ready = bool(p) and set_prefix(p)
    return text, not ready


# ---- newer versions ------------------------------------------------------------------------------------------------
# Each release carries update.txt (scripts/package.sh): the version, then for each system the file, its sha256 and its size.
def fetch(url, limit, timeout, progress=lambda done: None):
    out = bytearray()
    with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "VotVMP-Setup"}), timeout=timeout) as r:
        while True:
            part = r.read(1 << 16)
            if not part:
                return bytes(out)
            out += part
            if len(out) > limit:
                raise ValueError("too large")
            progress(len(out))


class Update:
    def __init__(self, text, base):
        rows = {c[0]: c[1:] for c in (line.split("\t") for line in text.splitlines()) if len(c) > 1}
        self.version, (name, self.sha256, size) = rows["version"][0], rows["linux"]
        self.size = int(size)
        if not re.fullmatch(r"\d+(\.\d+){1,3}", self.version) or not re.fullmatch(r"[\w.-]+", name) or not 0 < self.size < 200 << 20:
            raise ValueError("not an update file")
        self.game = rows.get("game", [GAME_VERSION])[0][:16]
        self.url = "%s/download/v%s/%s" % (base, self.version, name)


def look_for_update(base):
    """The newest release when it is newer than this installer, else None. Raises when it cannot be found out."""
    u = Update(fetch(base + "/latest/download/update.txt", 1 << 16, 6).decode("utf-8", "strict"), base)
    return u if newer(u.version, version()) else None


def download(u, progress):
    """The newer installer, ready to be started. Returns its path."""
    try:
        data = fetch(u.url, u.size, 20, lambda n: progress(n * 100 // u.size))
        if hashlib.sha256(data).hexdigest() != u.sha256:
            raise ValueError("the file arrived damaged")
        with tarfile.open(fileobj=io.BytesIO(data)) as t:
            program = next(t.extractfile(m).read() for m in t if m.isfile() and os.path.basename(m.name) == "VotVMP-Setup")
    except (OSError, ValueError, StopIteration, tarfile.TarError, zlib.error, EOFError) as e:
        raise Problem("Version %s could not be downloaded (%s)." % (u.version, getattr(e, "reason", None) or e or "incomplete"))
    p = os.path.join(os.environ.get("XDG_CACHE_HOME") or HOME + "/.cache", "votvmp", "VotVMP-Setup")
    write(p, program)
    os.chmod(p, 0o755)
    return p


# ---- asking and telling --------------------------------------------------------------------------------------------
class Talk:
    TITLE = "Voices of the Void Multiplayer"

    def __init__(self, yes):
        self.yes, self.tool = yes, None
        if not yes and not sys.stdin.isatty() and (os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY")):
            self.tool = next((t for t in ("zenity", "kdialog") if shutil.which(t)), None)
            if not self.tool:
                raise Problem("Open a terminal in this folder and run ./VotVMP-Setup")

    def run(self, *args):
        r = subprocess.run([self.tool, "--title", self.TITLE] + list(args), stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        return r.returncode == 0, r.stdout.decode().strip()

    def tell(self, text, error=False):
        print(text, file=sys.stderr if error else sys.stdout)
        if self.tool == "zenity":
            self.run("--error" if error else "--info", "--no-markup", "--width=520", "--text", text)
        elif self.tool:
            self.run("--error" if error else "--msgbox", text)

    def choose(self, text, options):
        """The number of the chosen one, or None."""
        if self.yes:
            return 0
        if self.tool == "zenity":
            rows = [x for i, o in enumerate(options) for x in (str(i + 1), o)]
            ok, out = self.run("--list", "--width=820", "--height=420", "--text", text, "--column", "", "--column", "Choice", "--hide-column", "1", "--print-column", "1", *rows)
            return int(out.split("|")[0]) - 1 if ok and out else None
        if self.tool:
            ok, out = self.run("--menu", text, *[x for i, o in enumerate(options) for x in (str(i + 1), o)])
            return int(out) - 1 if ok and out else None
        print("\n" + text)
        for i, o in enumerate(options):
            print("  %d) %s" % (i + 1, o))
        a = input("Number (Enter = 1, q = quit): ").strip().lower()
        if a == "":
            return 0
        return int(a) - 1 if a.isdigit() and 0 < int(a) <= len(options) else None

    def folder(self):
        text = "Select the folder that contains VotV.exe."
        if self.tool == "zenity":
            return self.run("--file-selection", "--directory")[1]
        if self.tool:
            return self.run("--getexistingdirectory", HOME)[1]
        return os.path.expanduser(input(text + "\nFolder: ").strip().strip("'\""))


def main():
    ap = argparse.ArgumentParser(prog="VotVMP-Setup", description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--game")
    ap.add_argument("--profile")
    ap.add_argument("--uninstall", action="store_true")
    ap.add_argument("--yes", action="store_true")
    ap.add_argument("--text", action="store_true")
    ap.add_argument("--start", action="store_true")
    ap.add_argument("--updates", default=RELEASES)
    a = ap.parse_args()
    if not (a.yes or a.text) and (os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY")):
        try:
            import window
            shown = window.load()
        except (ImportError, OSError, AttributeError) as e:      # no GTK 3 here
            print("No window: %s" % e, file=sys.stderr)
            shown = False
        if shown:
            return window.run(a.game or a.profile, a.start, None if a.start or a.updates == "none" else a.updates)
    talk = None
    try:
        talk = Talk(a.yes)
        if running(EXE.lower()):
            raise Problem("The game is running. Close it and try again.")
        targets = find_targets()
        if a.game or a.profile:
            pick = target_at(a.game or a.profile)
            if not pick or pick.kind != ("game" if a.game else "profile"):
                raise Problem("%s is not a mod manager profile (no shimloader folder)." % a.profile if a.profile else "Voices of the Void was not found in %s. Select the folder that contains VotV.exe." % a.game)
        else:
            if a.uninstall:
                targets = [t for t in targets if has_mod(t.mods)]
                if not targets:
                    raise Problem("No installation found. Specify a location with --game or --profile.")
            options = ["%s%s\n%s" % (t.label, " (installed)" if has_mod(t.mods) and not a.uninstall else "", t.shown) for t in targets]
            if not talk.tool:
                options = [o.replace("\n", "\n     ") for o in options]
            if not a.uninstall:
                options.append("Browse...")
            if a.yes and not targets:
                raise Problem("Game not found. Specify a location with --game.")
            i = talk.choose("Select the installation to remove:" if a.uninstall else "Version %s - Select an install location:" % version(), options)
            if i is None:
                print("Canceled. No changes were made.")
                return 1
            if i < len(targets):
                pick = targets[i]
            else:
                d = talk.folder()
                pick = d and target_at(d)
                if not pick:
                    raise Problem(NOT_FOUND)
        text, by_hand = carry_out(pick, targets, a.uninstall)
        if not a.uninstall and other_game(pick, targets):
            text += "\n\n" + OTHER_GAME
        talk.tell(text + ("\n\n" + BY_HAND if by_hand else ""))
        return 0
    except Problem as e:
        text = str(e)
    except (EOFError, KeyboardInterrupt):
        print("\nCanceled.")
        return 1
    except OSError as e:
        text = "Installation failed: %s" % e
    if talk:
        talk.tell(text, True)
    else:
        print(text, file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
