"""Two windows for the tests. "wide": as some mixers have it, no title bar, one size, and
it knows nothing of scaling. "tray": an icon by the clock with a menu, which writes
down what happened to it; "rude": its menu doesn't bring it to the front, as with
Voicemeeter, so no key and no click beside it closes that. "flash": it wants attention once it is behind others."""
import ctypes, ctypes.wintypes as t, sys

u, k, shell, g = ctypes.windll.user32, ctypes.windll.kernel32, ctypes.windll.shell32, ctypes.windll.gdi32
LRESULT = ctypes.c_ssize_t
PROC = ctypes.WINFUNCTYPE(LRESULT, t.HWND, t.UINT, t.WPARAM, t.LPARAM)
u.DefWindowProcW.argtypes = [t.HWND, t.UINT, t.WPARAM, t.LPARAM]
u.DefWindowProcW.restype = LRESULT
u.CreateWindowExW.argtypes = [t.DWORD, t.LPCWSTR, t.LPCWSTR, t.DWORD, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int, t.HWND, t.HMENU, t.HINSTANCE, t.LPVOID]
u.CreateWindowExW.restype = t.HWND
u.LoadIconW.argtypes = [t.HINSTANCE, t.LPVOID]
u.LoadIconW.restype = t.HICON
u.CreatePopupMenu.restype = t.HMENU
u.AppendMenuW.argtypes = [t.HMENU, t.UINT, ctypes.c_size_t, t.LPCWSTR]
u.TrackPopupMenu.argtypes = [t.HMENU, t.UINT, ctypes.c_int, ctypes.c_int, ctypes.c_int, t.HWND, t.LPVOID]
g.CreateSolidBrush.restype = t.HBRUSH


class Class(ctypes.Structure):
    _fields_ = [("style", t.UINT), ("proc", PROC), ("a", ctypes.c_int), ("b", ctypes.c_int), ("inst", t.HINSTANCE), ("icon", t.HICON),
                ("cursor", t.HANDLE), ("back", t.HBRUSH), ("menu", t.LPCWSTR), ("name", t.LPCWSTR)]


class Nid(ctypes.Structure):
    _fields_ = [("size", t.DWORD), ("h", t.HWND), ("id", t.UINT), ("flags", t.UINT), ("msg", t.UINT), ("icon", t.HICON), ("tip", t.WCHAR * 128),
                ("state", t.DWORD), ("mask", t.DWORD), ("info", t.WCHAR * 256), ("version", t.UINT), ("title", t.WCHAR * 64), ("iflags", t.DWORD),
                ("guid", ctypes.c_byte * 16), ("balloon", t.HICON)]


what = sys.argv[1]


def note(text):
    with open(sys.argv[2], "a") as f:
        f.write(text + "\n")


def menu(h):
    sub = u.CreatePopupMenu()
    u.AppendMenuW(sub, 0, 11, "Louder"); u.AppendMenuW(sub, 0, 12, "Quieter")
    m = u.CreatePopupMenu()
    u.AppendMenuW(m, 0, 1, "Show the mixer"); u.AppendMenuW(m, 0x10, sub, "Volume"); u.AppendMenuW(m, 0x800, 0, None); u.AppendMenuW(m, 0, 2, "Restart")
    p = t.POINT(); u.GetCursorPos(ctypes.byref(p))
    if what != "rude":
        u.SetForegroundWindow(h)
    note("picked %d" % u.TrackPopupMenu(m, 0x100, p.x, p.y, 0, h, None))


def proc(h, m, w, l):
    if m == 0x8001:
        if l & 0xffff in (0x202, 0x205, 0x7b, 0x400, 0x401):
            note("event %#x" % (l & 0xffff))
        if l & 0xffff == 0x205:
            menu(h)
        return 0
    if m == 2:
        u.PostQuitMessage(0)
    return u.DefWindowProcW(h, m, w, l)


keep = PROC(proc)
c = Class(proc=keep, inst=k.GetModuleHandleW(None), back=g.CreateSolidBrush(0x806040), name="TestMixer")
u.RegisterClassW(ctypes.byref(c))
if what == "wide":
    h = u.CreateWindowExW(0, "TestMixer", "Test Mixer", 0x96020000, 20, 60, 1425, int((sys.argv + ["", ""])[2] or 620), None, None, None, None)
elif what == "flash":
    class Flash(ctypes.Structure):
        _fields_ = [("size", t.UINT), ("h", t.HWND), ("flags", t.DWORD), ("count", t.UINT), ("time", t.DWORD)]

    h = u.CreateWindowExW(0, "TestMixer", "Test Flash", 0x10CF0000, 40, 60, 500, 400, None, None, None, None)
    tick = ctypes.WINFUNCTYPE(None, t.HWND, t.UINT, ctypes.c_size_t, t.DWORD)
    begun = []

    def look(*_):
        if u.GetForegroundWindow() != h and not begun:
            begun.append(1)
            u.FlashWindowEx(ctypes.byref(Flash(ctypes.sizeof(Flash), h, 3 | 12, 0, 0)))

    look = tick(look)
    u.SetTimer(t.HWND(h), 1, 500, look)
else:
    h = u.CreateWindowExW(0, "TestMixer", "Test Tray", 0, 0, 0, 10, 10, None, None, None, None)
    n = Nid(size=ctypes.sizeof(Nid), h=h, id=5, flags=7, msg=0x8001, icon=u.LoadIconW(None, 32516), tip="Test mixer: 70 %")
    note("added %d" % shell.Shell_NotifyIconW(0, ctypes.byref(n)))
m = t.MSG()
while u.GetMessageW(ctypes.byref(m), None, 0, 0) > 0:
    u.TranslateMessage(ctypes.byref(m)); u.DispatchMessageW(ctypes.byref(m))
