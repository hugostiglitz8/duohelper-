"""The taskbar stays away while a phone has it hidden, and the menus of the icons by
the clock close for certain. On a real Windows desktop."""
import ctypes, os, pathlib, subprocess, sys, time
from ctypes import wintypes

from phone import Phone, check, done, shot

here = pathlib.Path(__file__).parent
u = ctypes.windll.user32
u.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))
u.FindWindowW.restype = wintypes.HWND
u.GetForegroundWindow.restype = wintypes.HWND
u.FindWindowExW.argtypes = [wintypes.HWND, wintypes.HWND, wintypes.LPCWSTR, wintypes.LPCWSTR]
u.FindWindowExW.restype = wintypes.HWND


def front():
    b = ctypes.create_unicode_buffer(100)
    u.GetClassNameW(wintypes.HWND(u.GetForegroundWindow()), b, 100)
    return b.value


def shows():
    """How much of it can be seen."""
    if not u.IsWindowVisible(wintypes.HWND(u.FindWindowW("Shell_TrayWnd", None))):
        return 0
    r = wintypes.RECT()
    u.GetWindowRect(wintypes.HWND(u.FindWindowW("Shell_TrayWnd", None)), ctypes.byref(r))
    return max(0, u.GetSystemMetrics(1) - r.top)


def watch(what, seconds=6):
    seen, last = [], None
    end = time.time() + seconds
    while time.time() < end:
        now = (shows(), front())
        if now != last:
            seen.append((round(seconds - (end - time.time()), 1), *now)); last = now
        time.sleep(.05)
    print("  ", what, seen)
    return last[0]


p = Phone()
p.send(cmd="posture", open=False)
p.ask("dock", hidden=True, **{"while": True})
subprocess.Popen("notepad.exe"); p.app("notepad", front=True); time.sleep(2)
check("away at first", watch("notepad") <= 4, True)
p.send(cmd="desktop")
check("away with the desktop", watch("desktop") <= 4, True)
shot("bar-desktop")
p.send(cmd="desktop")
check("away with the windows back", watch("back") <= 4, True)

flash = subprocess.Popen([sys.executable, str(here / "mixer.py"), "flash"])
watch("one that wants attention is open", 4)
n = p.windows(); other = next(w for w in n if "notepad" in w["app"].lower())
p.send(cmd="window", n=other["n"]); time.sleep(1)
check("away although one wants attention", watch("flashing", 8) <= 4, True)
shot("bar-flash")
p.send(cmd="desktop")
check("away with the desktop then", watch("desktop, flashing") <= 4, True)
flash.kill()
m = p.ask("extras"); print("   after the icons:", front())
check("the icons are there all the same", len(m["items"]) > 3, True)
sound = next(i for i in m["items"] if i["name"] == "Volume")
check("one can be clicked", p.ask("extra", app=sound["app"], n=0)["ok"], True); time.sleep(1)
check("and it opens", front(), "ControlCenterWindow"); shot("bar-volume")
u.keybd_event(27, 0, 0, 0); u.keybd_event(27, 0, 2, 0); time.sleep(8)
check("away after the icons", watch("icons") <= 4, True)


def menus():
    """The real ones that are open, with their top."""
    out, h = [], None
    while h := u.FindWindowExW(None, wintypes.HWND(h), "#32768", None):
        if u.IsWindowVisible(wintypes.HWND(h)):
            r = wintypes.RECT(); u.GetWindowRect(wintypes.HWND(h), ctypes.byref(r)); out.append(r.top)
    return out


for kind in ("rude", "tray"):
    log = pathlib.Path(os.environ["TEMP"], f"{kind}.txt"); log.write_text("")
    told = lambda: log.read_text().strip().split("\n")[-1]
    icon = subprocess.Popen([sys.executable, str(here / "mixer.py"), kind, str(log)]); time.sleep(3)
    b = ctypes.create_unicode_buffer(200); u.GetWindowTextW(wintypes.HWND(u.GetForegroundWindow()), b, 200)
    print("   in front:", front(), b.value); p.send(cmd="window", n=other["n"]); time.sleep(1)
    was = front(); check(f"{kind}: the Notepad is in front", was, "Notepad")
    mixer = next((i for i in p.ask("extras")["items"] if i["name"].startswith("Test mixer")), None)
    check(f"{kind}: its icon", bool(mixer), True)
    if mixer:
        def right():
            m = p.ask("extra", app=mixer["app"], n=0, right=True)
            now = (shows(), menus(), front())
            return {i["t"]: i for i in m.get("menu") or [] if "t" in i}, now
        m, now = right(); print("  ", list(m), now, "was", was, "height", u.GetSystemMetrics(1))
        check(f"{kind}: its menu", list(m), ["Show the mixer", "Volume", "Restart"])
        check(f"{kind}: the taskbar is gone with the answer", now[0] <= 4, True)
        check(f"{kind}: the real menu is open, below the screen", [t >= u.GetSystemMetrics(1) for t in now[1]][:1], [True])
        shot(f"bar-{kind}")
        check(f"{kind}: and stays away", watch(f"{kind} menu", 3) <= 4, True)
        p.send(cmd="extra", app=mixer["app"], n=0, close=True); time.sleep(1.5)
        check(f"{kind}: closed on the computer too", (menus(), told()), ([], "picked 0"))
        if kind == "rude":  # the other one has come to the front itself
            check(f"{kind}: and the window before is in front", front(), was)
        q = Phone(); q.ask("extra", app=mixer["app"], n=0, right=True); q.f.close(); q.s.close(); time.sleep(1)
        check(f"{kind}: another phone is still there", len(menus()) > 0, True)
        p.send(cmd="extra", app=mixer["app"], n=0, close=True); time.sleep(1)
        m, _ = right()
        p.send(cmd="extra", app=mixer["app"], n=0, path=[m["Restart"]["i"]], title="Restart")
        check(f"{kind}: choosing", (p.read("pressed")["ok"], time.sleep(1), told()), (True, None, "picked 2"))
        m, _ = right()
        p.send(cmd="extra", app=mixer["app"], n=0, path=[m["Volume"]["i"], 1], title="Quieter")
        check(f"{kind}: choosing in the menu in it", (p.read("pressed")["ok"], time.sleep(1), told(), menus()), (True, None, "picked 12", []))
        if kind == "rude":
            check(f"{kind}: and the window before is still in front", front(), was)
        check(f"{kind}: the taskbar is away then", watch(f"{kind} chosen", 3) <= 4, True)
    icon.kill()
flash = subprocess.Popen([sys.executable, str(here / "mixer.py"), "flash"]); time.sleep(3)
p.send(cmd="window", n=other["n"]); time.sleep(3)
print("   taken away:", not u.IsWindowVisible(wintypes.HWND(u.FindWindowW("Shell_TrayWnd", None))))
log = pathlib.Path(os.environ["TEMP"], "left.txt"); log.write_text("")
icon = subprocess.Popen([sys.executable, str(here / "mixer.py"), "rude", str(log)]); time.sleep(3)
mixer = next(i for i in p.ask("extras")["items"] if i["name"].startswith("Test mixer"))
p.ask("extra", app=mixer["app"], n=0, right=True)
check("a menu is open as the phone goes", len(menus()) > 0, True)
p.f.close(); p.s.close(); time.sleep(2)
check("it closes", (menus(), log.read_text().strip().split("\n")[-1]), ([], "picked 0"))
icon.kill()
p = Phone(); p.send(cmd="posture", open=False); p.ask("dock", hidden=True, **{"while": True}); time.sleep(2)
if "kill" in sys.argv:
    # Killed in the middle: the next one puts it back.
    subprocess.run(["taskkill", "/f", "/im", "duohelper.exe"], capture_output=True); time.sleep(1)
    subprocess.run(["schtasks", "/run", "/tn", "DuoHelper"], capture_output=True); time.sleep(12)
else:
    p.ask("dock", hidden=False)
flash.kill()
check("and there again", watch("shown", 3) > 20, True)
subprocess.run(["taskkill", "/f", "/im", "notepad.exe"], capture_output=True)
done()
