"""What scrolls at a place, how far it is and how much of it shows, on a real Windows desktop."""
import ctypes, os, pathlib, subprocess, sys, time
from ctypes import wintypes

from bar_state import u
from phone import Phone, check, done, shot

here = pathlib.Path(__file__).parent
u.GetForegroundWindow.restype = wintypes.HWND


def place(x, y):
    """Part of the front window -> part of the screen; the pointer goes there."""
    r = wintypes.RECT(); u.GetWindowRect(wintypes.HWND(u.GetForegroundWindow()), ctypes.byref(r))
    px, py = r.left + (r.right - r.left) * x, r.top + (r.bottom - r.top) * y
    u.SetCursorPos(int(px), int(py)); time.sleep(.1)
    return px / u.GetSystemMetrics(0), py / u.GetSystemMetrics(1)


def ask(what, x=.6, y=.5):
    sx, sy = place(x, y)
    t = time.time(); a = p.ask("scrolls", x=sx, y=sy)
    print("  ", what, a, f"{time.time() - t:.2f} s", flush=True)
    at = a.get("at")
    if at:
        check(f"{what}: the place is in it", at[0] <= sx <= at[0] + at[2] and at[1] <= sy <= at[1] + at[3], True)
    return a


def wheel(n):
    for _ in range(abs(n)):
        u.mouse_event(0x800, 0, 0, 120 if n > 0 else -120, 0); time.sleep(.02)
    time.sleep(1.5)


def three(name, sure):
    """At the start, somewhere in the middle and at the end."""
    a = ask(f"{name}, start"); v = a.get("v")
    check(f"{name}: it scrolls", isinstance(v, list), True)
    if not isinstance(v, list):
        return shot(f"scrolls-{name.replace(' ', '-')}")
    part = v[1]
    check(f"{name}: at its start", v[0] < .01 and 0 < part < .9, True)
    check(f"{name}: sure", a["sure"], sure)
    wheel(-8); v = ask(f"{name}, in between")["v"]
    check(f"{name}: in between", 0 < v[0] < .99 and abs(v[1] - part) < .1, True)
    wheel(-900); v = ask(f"{name}, end")["v"]
    check(f"{name}: at its end", v[0] > .99, True)
    shot(f"scrolls-{name.replace(' ', '-')}")
    wheel(900); check(f"{name}: and back", ask(f"{name}, start again")["v"][0] < .01, True)


p = Phone()
check("it can", "scrolls" in p.last["hello"]["features"], True)
temp = pathlib.Path(os.environ["TEMP"])
many = temp / "many files"; many.mkdir(exist_ok=True)
for i in range(300):
    (many / f"file {i:03}.txt").write_text("")
subprocess.Popen(["explorer.exe", str(many)]); p.app("explorer", front=True); time.sleep(4)
three("a folder", True)
p.send(cmd="close"); time.sleep(1)

edge = r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"


def website(name, body):
    f = temp / f"{name}.html"; f.write_text("<!doctype html><meta charset=utf-8><title>t</title>" + body)
    subprocess.Popen([edge, "--no-first-run", "--disable-features=msImplicitSignin", f"--user-data-dir={temp}\\edge-scrolls", "--app=" + f.as_uri()])
    p.app("msedge", front=True); time.sleep(6); place(.6, .5); p.ask("scrolls", x=.5, y=.5); time.sleep(2)


def shut():
    subprocess.run(["taskkill", "/f", "/im", "msedge.exe"], capture_output=True); time.sleep(2)


website("long", "<body>" + "".join(f"<p>Line {i} of a long page</p>" for i in range(200)))
three("a website", False); shut()
website("short", "<body><p>All of it shows</p>")
a = ask("a short website")
check("a short website: nothing scrolls", a.get("v") in (None, False), True); shut()

m = subprocess.Popen([sys.executable, str(here / "mixer.py"), "wide", "620"]); time.sleep(2)
check("a window that can't scroll: no answer but that", ask("the mixer"), {"type": "scrolls"})
m.kill()
# Many questions at once: an answer all the same, and nothing hangs.
for i in range(30):
    p.send(cmd="scrolls", x=i / 30, y=.5)
check("still there after many", p.ask("dock")["type"], "dock")
done()
