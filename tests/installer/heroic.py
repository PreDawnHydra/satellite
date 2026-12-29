"""Heroic's settings and Wine's registry, in a made-up home. usage: heroic.py <VotVMP-Setup> <empty folder>"""
import json, os, sys
home = os.path.join(sys.argv[2], "heroic home"); os.makedirs(home); os.environ["HOME"] = home
sys.path.insert(0, os.path.abspath(sys.argv[1])); import installer as I      # it is a zip archive too
bad = 0
def ok(what, cond):
    global bad
    if not cond: bad += 1; print("FAIL [heroic]", what)
for before, after in (("", "dwmapi=n,b"), ("winhttp=n,b", "winhttp=n,b;dwmapi=n,b"), ("winhttp,version,dwmapi=n,b;cabinet=n,b", None), ("dwmapi=n", None),
                      ("dwmapi=b", "dwmapi=n,b"), ("a,dwmapi=b;c=d", "a=b;c=d;dwmapi=n,b"), ("dwmapi=", "dwmapi=n,b")):
    ok("override %r -> %r" % (before, I.with_override(before)), I.with_override(before) == (before if after is None else after))

H = home + "/.config/heroic"; g = home + "/Spiele & co/VotV/WindowsNoEditor"; w = g + "/VotV/Binaries/Win64"; prefix = home + "/prefix"
for d in (H + "/GamesConfig", H + "/sideload_apps", w, prefix + "/dosdevices", home + "/prof/shimloader/mod"): os.makedirs(d)
open(w + "/" + I.EXE, "w").close(); os.symlink(home, prefix + "/dosdevices/x:")
json.dump({"games": [{"app_name": "other", "install": {"executable": "/x/Other.exe"}}, {"app_name": "abc", "title": "V", "install": {"executable": g + "/VotV.exe"}}]}, open(H + "/sideload_apps/library.json", "w"))
S = H + "/GamesConfig/abc.json"
def settings(**k):
    json.dump({"abc": dict({"winePrefix": prefix, "useGameMode": True, "language": "ü"}, **k), "version": "v0", "explicit": True}, open(S, "w"))
def main(*a):
    sys.argv = ["VotVMP-Setup", *a]; return I.main()
I.running = lambda *n: False
settings()
ok("found in Heroic without being told where", main("--yes") == 0 and I.has_mod(w + "/Mods"))
s = json.load(open(S)); ok("override set, the rest kept", s["abc"].pop("enviromentOptions") == [{"key": "WINEDLLOVERRIDES", "value": "dwmapi=n,b"}] and s == {"abc": {"winePrefix": prefix, "useGameMode": True, "language": "ü"}, "version": "v0", "explicit": True})
t = os.stat(S).st_mtime_ns; main("--yes"); ok("second time: settings not written again", os.stat(S).st_mtime_ns == t)
ok("removed without being told where", main("--yes", "--uninstall") == 0 and not os.path.exists(w + "/Mods") and not os.path.exists(w + "/dwmapi.dll"))
ok("nothing to remove is said", main("--yes", "--uninstall") == 1)
settings(); I.running = lambda *n: "heroic" in n
ok("open Heroic: refused before anything is changed", main("--yes") == 1 and not os.path.exists(w + "/dwmapi.dll") and "enviromentOptions" not in json.load(open(S))["abc"])
I.running = lambda *n: I.EXE.lower() in n
ok("running game: refused", main("--yes") == 1 and not os.path.exists(w + "/dwmapi.dll"))
I.running = lambda *n: False
for mods in ('--mod-dir "X:\\prof\\shimloader\\mod" --pak-dir "X:\\y"', '--mod-dir "Z:%s"' % (home + "/prof/shimloader/mod").replace("/", "\\")):
    settings(launcherArgs=mods, enviromentOptions=[{"key": "A", "value": "1"}, {"key": "WINEDLLOVERRIDES", "value": "winhttp,dwmapi=n,b"}])
    ok("started with a profile: goes there", main("--yes") == 0 and I.has_mod(home + "/prof/shimloader/mod") and not os.path.exists(w + "/dwmapi.dll"))
    main("--yes", "--uninstall"); ok("and out of it", not os.path.exists(home + "/prof/shimloader/mod/VotVMP"))
open(S, "w").write("{broken"); ok("broken settings do not stop it", main("--yes") == 0 and open(S).read() == "{broken")

reg = prefix + "/user.reg"; other = 'WINE REGISTRY Version 2\n\n[Software\\\\Wine] 1\n"x"="y"\n'
open(reg, "w").write(other); ok("registry: set", I.set_prefix(prefix)); one = open(reg).read()
ok("registry: for this game only, the rest kept", one.startswith(other.rstrip("\n")) and '\n[Software\\\\Wine\\\\AppDefaults\\\\VotV-Win64-Shipping.exe\\\\DllOverrides] ' in one and one.count('"dwmapi"="native,builtin"') == 1)
I.set_prefix(prefix); ok("registry: once", open(reg).read() == one)
open(reg, "w").write(one.replace("native,builtin", "builtin") + '"z"="n"\n\n[Next] 2\n"q"="1"\n'); I.set_prefix(prefix); two = open(reg).read()
ok("registry: corrected", '"dwmapi"="native,builtin"' in two and '"dwmapi"="builtin"' not in two and '"z"="n"\n\n[Next] 2\n"q"="1"' in two)
print("heroic: %d failed" % bad); sys.exit(bad > 0)
