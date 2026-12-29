#!/usr/bin/env python3
"""cursor.py <display> [out]    who can get at pointer and keyboard on that display: 0 = nobody holds it, 1 = somebody does.
out: also push the pointer far to the left, as a hand does, and say whether it leaves the window in front."""
import ctypes as c, subprocess as s, sys, time, os
D = sys.argv[1]; x = c.CDLL("libX11.so.6"); x.XOpenDisplay.restype = c.c_void_p; x.XDefaultRootWindow.restype = c.c_ulong
d = c.c_void_p(x.XOpenDisplay(D.encode())); r = c.c_ulong(x.XDefaultRootWindow(d)); n = c.c_ulong(0)
p = x.XGrabPointer(d, r, 0, 0, 1, 1, n, n, n); p == 0 and x.XUngrabPointer(d, n)
k = x.XGrabKeyboard(d, r, 0, 1, 1, n); k == 0 and x.XUngrabKeyboard(d, n); x.XSync(d, 0)
print("pointer", p, "keyboard", k, end="")
def xdo(*a): return s.run(["xdotool", *a], env={**os.environ, "DISPLAY": D}, capture_output=True, text=True, timeout=5).stdout
if len(sys.argv) > 2:
    before = xdo("getactivewindow").strip()
    for _ in range(40): xdo("mousemove_relative", "--", "-60", "0"); time.sleep(0.01)
    at = xdo("getmouselocation").split()[0]
    xdo("keydown", "alt"); time.sleep(0.15); xdo("key", "Tab"); time.sleep(0.25); xdo("keyup", "alt"); time.sleep(0.7)
    after = xdo("getactivewindow").strip()
    print("  pushed left:", at, " Alt+Tab:", "WORKS" if after and after != before else "STUCK", end="")
    held = x.XGrabPointer(d, r, 0, 0, 1, 1, n, n, n); held == 0 and x.XUngrabPointer(d, n); x.XSync(d, 0)
    xdo("mousemove", "2000", "20"); time.sleep(0.3); print("  after it: pointer", held, "goes to", *xdo("getmouselocation").split()[:2], end="")
print()
