#!/usr/bin/env python3
"""cursor-guard.py <display> <stop command...>: watches while copies of the game are on somebody's screen and runs the stop command when
the pointer over one of them is held by a program for 6 seconds, or at once on Ctrl+Alt+Q. Ends with the last copy. (scripts/play-two.sh)"""
import ctypes as c, subprocess, sys, time
X = c.CDLL("libX11.so.6"); X.XOpenDisplay.restype = c.c_void_p; X.XDefaultRootWindow.restype = c.c_ulong; X.XKeysymToKeycode.restype = c.c_ubyte
HANDLER = c.CFUNCTYPE(c.c_int, c.c_void_p, c.c_void_p); ignore = HANDLER(lambda d, e: 0); X.XSetErrorHandler(ignore)       # windows vanish between two questions
d = c.c_void_p(X.XOpenDisplay(sys.argv[1].encode())); root = c.c_ulong(X.XDefaultRootWindow(d)); none = c.c_ulong(0)
code = {k: X.XKeysymToKeycode(d, c.c_ulong(v)) for k, v in dict(q=0x71, ctrl=0xffe3, ctrl2=0xffe4, alt=0xffe9, alt2=0xffea).items()}
def held():
    keys = (c.c_ubyte * 32)(); X.XQueryKeymap(d, keys); return {k for k, n in code.items() if keys[n >> 3] >> (n & 7) & 1}
def over_copy():
    out = subprocess.run(["xdotool", "getmouselocation", "getwindowname", "%@"], env={"DISPLAY": sys.argv[1], "PATH": "/usr/bin:/bin"}, capture_output=True, text=True, timeout=5)
    front = subprocess.run(["xdotool", "getactivewindow", "getwindowname"], env={"DISPLAY": sys.argv[1], "PATH": "/usr/bin:/bin"}, capture_output=True, text=True, timeout=5)
    return any(line.strip() == "Voices of the Void" for line in (out.stdout + front.stdout).splitlines())
def grabbed():
    r = X.XGrabPointer(d, root, 0, 0, 1, 1, none, none, none)
    if r == 0: X.XUngrabPointer(d, none)
    X.XSync(d, 0); return r == 1
def stop(why): print(time.strftime("%T"), why, flush=True); subprocess.run(sys.argv[2:]); sys.exit(0)
since, n = None, 0
while True:
    time.sleep(0.05); n += 1
    k = held()
    if "q" in k and k & {"ctrl", "ctrl2"} and k & {"alt", "alt2"}: stop("Ctrl+Alt+Q: copies closed")
    if n % 20: continue
    if not grabbed() or not over_copy(): since = None
    elif since is None: since = time.time()
    elif time.time() - since > 6: stop("the pointer was held: copies closed")
    if n % 100 == 0 and n > 1200 and subprocess.run(["pgrep", "-f", "VotV-Win64-Shipping.exe -windowed"], capture_output=True).returncode: sys.exit(0)
