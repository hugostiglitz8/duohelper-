"""The taskbar stays away while a phone has it hidden. On a real Windows desktop."""
import ctypes, os, pathlib, subprocess, sys, time
from ctypes import wintypes

from phone import Phone, check, done, shot

here = pathlib.Path(__file__).parent
u = ctypes.windll.user32
u.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))
u.FindWindowW.restype = wintypes.HWND
u.GetForegroundWindow.restype = wintypes.HWND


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
flash = subprocess.Popen([sys.executable, str(here / "mixer.py"), "flash"]); time.sleep(3)
p.send(cmd="window", n=other["n"]); time.sleep(3)
print("   taken away:", not u.IsWindowVisible(wintypes.HWND(u.FindWindowW("Shell_TrayWnd", None))))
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
