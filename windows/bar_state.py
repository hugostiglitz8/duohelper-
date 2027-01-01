"""How much of the taskbar shows, and who is in front."""
import ctypes, time
from ctypes import wintypes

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
