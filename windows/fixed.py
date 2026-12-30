"""Waking others, and a window with one size only, as Voicemeeter's, while the phone is folded and turned.
On a real Windows desktop."""
import ctypes, pathlib, subprocess, sys, time
from ctypes import wintypes

from phone import Phone, check, done, shot

here = pathlib.Path(__file__).parent
u = ctypes.windll.user32
u.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))
u.FindWindowW.restype = wintypes.HWND


def at():
    r = wintypes.RECT()
    u.GetWindowRect(wintypes.HWND(u.FindWindowW("TestMixer", None)), ctypes.byref(r))
    return r.left, r.top, r.right - r.left, r.bottom - r.top


def screen():
    return u.GetSystemMetrics(0), u.GetSystemMetrics(1)


home = screen()
p = Phone()
hello = p.last["hello"]
check("the network card's own address", bool(hello.get("macs")), True)
print("  ", len(hello.get("macs") or []), "of them")
r = p.ask("wake", macs=["02:00:00:00:00:09"], n=1)
check("waking another computer: it went out", (r["ok"], r["n"]), (True, 1))
check("not to nonsense", p.ask("wake", macs=["nonsense"], n=2)["ok"], False)
p.send(cmd="posture", open=False)
for tall in (620, 720, 1100):
    print("---", tall)
    m = subprocess.Popen([sys.executable, str(here / "mixer.py"), "wide", str(tall)]); time.sleep(2)
    subprocess.Popen("notepad.exe"); time.sleep(1); p.send(cmd="window", n=next(w["n"] for w in p.windows() if "python" in w["app"].lower()))
    time.sleep(1); was = at(); print("   at first", screen(), was)
    first = None
    for w, h in ((700, 1018), (1018, 700), (700, 1018)):
        p.ask("fit", w=w, h=h); time.sleep(4); p.windows(); time.sleep(.5); p.windows()
        x, y, ww, hh = a = at(); s = screen()
        print("  ", s, a, p.last.get("front-frame"))
        first = first or (ww, hh)
        check("keeps its size", abs(ww - first[0]) < 8 and abs(hh - first[1]) < 8, True)
        check("in the middle", (abs(x + ww / 2 - s[0] / 2) < 4, abs(y + hh / 2 - s[1] / 2) < 4), (True, True))
        check("has a frame, with something behind it", (p.last["front-frame"]["n"] != 0, p.last["front-frame"].get("behind")), (True, True))
        r = p.ask("move", begin=True); p.send(cmd="move", end=True)
        check("can be moved", r["ok"], True)
    shot(f"fixed-{tall}")
    p.ask("windows"); p.send(cmd="unfit"); time.sleep(1); p.s.close()
    end = time.time() + 40
    while screen() != home and time.time() < end:
        time.sleep(.5)
    time.sleep(4)
    print("   the phone is gone", screen(), at())
    check("as before", (screen(), at()), (home, was))
    m.kill(); subprocess.run(["taskkill", "/f", "/im", "notepad.exe"], capture_output=True)
    p = Phone(); p.send(cmd="posture", open=False)
done()
