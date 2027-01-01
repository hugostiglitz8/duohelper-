"""A window too big for the phone gets a bigger screen from it, and when another one
is in front the phone's own again: what iPhone 148 asks for, on a real Windows desktop."""
import ctypes, pathlib, subprocess, sys, time
from ctypes import wintypes

from bar_state import front, shows, u
from phone import Phone, check, done, shot

here = pathlib.Path(__file__).parent
POINT = 2  # pixels, as the helper makes the phone's screen


def screen():
    return u.GetSystemMetrics(0), u.GetSystemMetrics(1)


def at(name):
    r = wintypes.RECT()
    u.GetWindowRect(wintypes.HWND(u.FindWindowW(name, None)), ctypes.byref(r))
    return r.left, r.top, r.right - r.left, r.bottom - r.top


def near(a, b, by=8):
    return all(abs(x - y) <= by for x, y in zip(a, b))


def go(app):
    p.send(cmd="window", n=next(w["n"] for w in p.windows() if app in w["app"].lower()))


def frame():
    """The newest one, and its size in points."""
    p.windows(); time.sleep(.3); p.windows()
    f = p.last["front-frame"]
    w, h = screen()
    return f, (f["at"][2] * w / POINT, f["at"][3] * h / POINT) if f["n"] else None


def fit(w, h):
    t = time.time(); r = p.ask("fit", w=round(w), h=round(h))
    print(f"   fit {round(w)}x{round(h)} -> {r.get('w')}x{r.get('h')} {time.time() - t:.1f} s", r.get("error", ""))
    return r


def calm(what, seconds=5):
    """Nothing moves and no taskbar comes; what was seen."""
    seen, last, end, bar = [], None, time.time() + seconds, 0
    while time.time() < end:
        now = (screen(), at("TestMixer"), at("Notepad"), front())
        if now != last:
            seen.append(now); last = now
        bar = max(bar, shows()); time.sleep(.05)
    for s in seen[1:] and seen:
        print("    ", s)
    check(f"{what}: nothing goes back and forth", len(seen), 1)
    check(f"{what}: the taskbar stays away", bar <= 4, True)


home = screen()
for open_, own, tall in ((False, (700, 1018), 620), (False, (700, 1018), 1100), (True, (1002, 1426), 620)):
    name = f"{'open' if open_ else 'folded'}, {tall} high"
    print("---", name, flush=True)
    m = subprocess.Popen([sys.executable, str(here / "mixer.py"), "wide", str(tall)]); time.sleep(1.5)
    n = subprocess.Popen("notepad.exe"); time.sleep(1.5)
    # The phone before may only just have gone, and then it is made to fill the screen.
    u.ShowWindow(wintypes.HWND(u.FindWindowW("Notepad", None)), 9); time.sleep(.5)
    u.SetWindowPos(wintypes.HWND(u.FindWindowW("Notepad", None)), None, 60, 80, 620, 480, 0x14); time.sleep(.5)
    begun = at("TestMixer"), at("Notepad"); print("   at first", begun, flush=True)
    p = Phone(); p.send(cmd="posture", open=open_)
    p.ask("dock", hidden=True, **{"while": True})
    fit(*own); time.sleep(6)
    go("notepad"); time.sleep(1.5); note = at("Notepad")
    print("   on the phone's screen", screen(), "Notepad", note, "mixer", at("TestMixer"))
    mixers = None
    for i in range(3):
        go("python"); time.sleep(2)
        f, size = frame()
        print("   its frame", f, "points", size)
        mixers = mixers or at("TestMixer")[2:]
        check("the mixer still has its size", near(at("TestMixer")[2:], mixers), True)
        check("it is in front, and its size is its own", ("full" in f.get("can", []), size is not None), (False, True))
        want = [o if s <= o else round(s) + 32 for o, s in zip(own, size)]
        r = fit(*want); check("the bigger screen", r.get("ok") and near((r["w"], r["h"]), [2 * x for x in want], 2), True)
        time.sleep(4)
        x, y, w, h = at("TestMixer"); sw, sh = screen()
        print("   on it", (sw, sh), (x, y, w, h), "Notepad", at("Notepad"))
        check("as big as before", near((w, h), mixers), True)
        check("all of it is on the screen", x >= 0 and y >= 0 and x + w <= sw and y + h <= sh, True)
        f, size = frame()
        check("the phone keeps that screen", size[1] > own[1] - 40 or size[0] > own[0], True)
        calm("on the bigger one")
        if i == 0:
            shot(f"stretch-{'open' if open_ else 'folded'}-{tall}")
        go("notepad"); time.sleep(1)
        fit(*own); time.sleep(5)
        check("the phone's own screen again", near(screen(), [2 * x for x in own], 2), True)
        check("the other window as it was", near(at("Notepad"), note, 3), True)
        print("   Notepad", at("Notepad"), "mixer", at("TestMixer"))
        calm("on its own", 3)
    # It closes while the screen is big.
    go("python"); time.sleep(1); fit(*want); time.sleep(3); m.kill(); time.sleep(1); fit(*own); time.sleep(5)
    check("closed there: the other window as it was", near(at("Notepad"), note, 3), True)
    p.ask("dock", hidden=False); p.send(cmd="unfit"); time.sleep(1); p.s.close()
    t, last = time.time(), None
    while time.time() - t < 30 and not (last and last[1] == home and time.time() - since > 4):
        now = at("Notepad"), screen(), u.IsZoomed(wintypes.HWND(u.FindWindowW("Notepad", None)))
        if now != last:
            print("    ", round(time.time() - t, 1), *now); last, since = now, time.time()
        time.sleep(.05)
    print("   at first", begun)
    check("the phone is gone, all as before", (screen(), near(at("Notepad"), begun[1], 3)), (home, True))
    subprocess.run(["taskkill", "/f", "/im", "notepad.exe"], capture_output=True)
done()
