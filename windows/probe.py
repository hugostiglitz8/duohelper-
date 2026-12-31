"""How a classic menu whose app isn't in front can be operated."""
import ctypes, os, pathlib, subprocess, sys, time
from ctypes import wintypes as t
here = pathlib.Path(__file__).parent
u = ctypes.windll.user32
u.FindWindowW.restype = u.FindWindowExW.restype = t.HWND
u.FindWindowExW.argtypes = [t.HWND, t.HWND, t.LPCWSTR, t.LPCWSTR]
u.SendMessageW.argtypes = u.PostMessageW.argtypes = [t.HWND, t.UINT, t.WPARAM, t.LPARAM]
u.SendMessageW.restype = ctypes.c_ssize_t
u.SetWindowPos.argtypes = [t.HWND, t.HWND] + [ctypes.c_int] * 4 + [t.UINT]


def menus():
    out, h = [], None
    while h := u.FindWindowExW(None, h, "#32768", None):
        if u.IsWindowVisible(t.HWND(h)):
            r = t.RECT(); u.GetWindowRect(t.HWND(h), ctypes.byref(r)); out.append((h, r.left, r.top))
    return out


def key(h, k):
    u.PostMessageW(h, 0x100, k, 1); u.PostMessageW(h, 0x101, k, 1); time.sleep(.15)


log = pathlib.Path(os.environ["TEMP"], "probe.txt")
for kind in ("rude", "tray"):
    for way in ("close-select", "select-close", "left-select", "escape-select", "close-wait-select", "select", "plain"):
        log.write_text("")
        icon = subprocess.Popen([sys.executable, str(here / "mixer.py"), kind, str(log)]); time.sleep(1)
        h = u.FindWindowW("TestMixer", "Test Tray")
        u.SetCursorPos(300, 300)
        u.PostMessageW(h, 0x8001, 0, 0x205); time.sleep(.6)
        m = menus()[0][0]
        u.SetWindowPos(m, None, 300, u.GetSystemMetrics(1) + 40, 0, 0, 0x1 | 0x4 | 0x10); time.sleep(.2)
        if way != "plain":
            u.SendMessageW(m, 0x1e5, 1, 0); time.sleep(.1); u.SendMessageW(m, 0x1e3, 0, 0); time.sleep(.4)
        a = len(menus())
        if way.startswith("close"): u.SendMessageW(m, 0x1e4, 0, 0)
        if way == "left-select": key(m, 37)
        if way == "escape-select": key(m, 27)
        if "wait" in way: time.sleep(.4)
        u.SendMessageW(m, 0x1e5, 3, 0)
        if way == "select-close": u.SendMessageW(m, 0x1e4, 0, 0)
        time.sleep(.06); b = len(menus())
        u.PostMessageW(m, 0x100, 13, 1); time.sleep(.5)
        print(kind, way, "->", log.read_text().split()[-1:], "open", a, b, len(menus()), flush=True)
        icon.kill(); time.sleep(.3)
