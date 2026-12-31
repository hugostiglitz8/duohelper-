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
    for below in (False, True):
        for way in ("keys", "select", "cancel"):
            for sub in (False, True):
                log.write_text("")
                icon = subprocess.Popen([sys.executable, str(here / "mixer.py"), kind, str(log)]); time.sleep(1)
                h = u.FindWindowW("TestMixer", "Test Tray")
                u.SetCursorPos(300, 300)
                u.PostMessageW(h, 0x8001, 0, 0x205); time.sleep(.6)
                open_ = menus()
                if not open_:
                    print(kind, below, way, sub, "NO MENU"); icon.kill(); continue
                m = open_[0][0]
                if below:
                    u.SetWindowPos(m, None, 300, u.GetSystemMetrics(1) + 40, 0, 0, 0x1 | 0x4 | 0x10)
                    time.sleep(.2)
                after = []
                if way == "cancel":
                    u.SendMessageW(h, 0x1f, 0, 0)
                elif way == "keys":
                    if sub:
                        for k in (40, 40, 39): key(m, k)
                        after = menus()
                        key(m, 40); key(m, 13)
                    else:
                        for k in (40, 40, 40, 13): key(m, k)
                else:
                    if sub:
                        u.SendMessageW(m, 0x1e5, 1, 0); time.sleep(.1); u.SendMessageW(m, 0x1e3, 0, 0); time.sleep(.4)
                        after = menus()
                        n = next((x[0] for x in after if x[0] != m), m)
                        u.SendMessageW(n, 0x1e5, 1, 0); time.sleep(.1); key(n, 13)
                    else:
                        u.SendMessageW(m, 0x1e5, 3, 0); time.sleep(.1); key(m, 13)
                time.sleep(.4)
                print(kind, "below" if below else "seen ", way, "sub" if sub else "top", "->", log.read_text().split()[-1:], "left", len(menus()), "was", open_, "then", after, flush=True)
                icon.kill(); time.sleep(.3)
