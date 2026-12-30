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
if "try" in sys.argv:
    bar = wintypes.HWND(u.FindWindowW("Shell_TrayWnd", None))
    foot = u.GetSystemMetrics(1)
    time.sleep(6)

    class Bar(ctypes.Structure):
        _fields_ = [("size", wintypes.DWORD), ("h", wintypes.HWND), ("m", wintypes.UINT), ("edge", wintypes.UINT), ("r", wintypes.RECT), ("l", wintypes.LPARAM)]

    def state(n):
        ctypes.windll.shell32.SHAppBarMessage(10, ctypes.byref(Bar(size=ctypes.sizeof(Bar), h=bar, l=n)))

    print("   up:", shows())
    print("   put away:", u.SetWindowPos(bar, None, 0, foot - 2, 0, 0, 0x15), shows()); watch("then", 3)
    state(2); time.sleep(.5); state(1); watch("auto-hide off and on", 4)
    from ctypes import windll
    find = ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HWND, wintypes.LPARAM)

    class Flash(ctypes.Structure):
        _fields_ = [("size", wintypes.UINT), ("h", wintypes.HWND), ("flags", wintypes.DWORD), ("count", wintypes.UINT), ("time", wintypes.DWORD)]

    print("   hidden:", u.ShowWindow(bar, 0), u.IsWindowVisible(bar), shows()); time.sleep(3); print("   later:", u.IsWindowVisible(bar), shows())
    u.ShowWindow(bar, 8); print("   shown:", u.IsWindowVisible(bar), shows()); watch("then", 3)
    h = wintypes.HWND(u.FindWindowW("TestMixer", "Test Flash"))
    u.FlashWindowEx(ctypes.byref(Flash(ctypes.sizeof(Flash), h, 0, 0, 0))); watch("no more flashing", 5)
    sys.exit()
check("away although one wants attention", watch("flashing", 8) <= 4, True)
shot("bar-flash")
p.send(cmd="desktop")
check("away with the desktop then", watch("desktop, flashing") <= 4, True)
flash.kill()
p.ask("extras"); print("   after the icons:", front())
check("away after the icons", watch("icons") <= 4, True)
p.ask("dock", hidden=False)
check("and there again", watch("shown", 3) > 20, True)
subprocess.run(["taskkill", "/f", "/im", "notepad.exe"], capture_output=True)
done()
