"""DuoDesk's icon by the clock. For GitHub's Windows machines."""
import ctypes, ctypes.wintypes as t, sys, time

from phone import Phone, check, done, shot

u, shell = ctypes.windll.user32, ctypes.windll.shell32
u.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))
u.FindWindowW.restype = t.HWND


class Icon(ctypes.Structure):
    _fields_ = [("size", t.DWORD), ("h", t.HWND), ("id", t.UINT), ("guid", ctypes.c_byte * 16)]


def words():
    b = ctypes.create_unicode_buffer(200)
    u.GetWindowTextW(t.HWND(h), b, 200)
    return b.value


time.sleep(2)
h = u.FindWindowW("DuoHelperTray", None)
check("its window", bool(h), True)
r = t.RECT()
got = shell.Shell_NotifyIconGetRect(ctypes.byref(Icon(ctypes.sizeof(Icon), h, 1)), ctypes.byref(r))
print("  ", hex(got & 0xffffffff), r.left, r.top, r.right, r.bottom)
check("the taskbar has the icon", got & 0xffffffff in (0, 1), True)  # 1: in the overflow
check("nobody", words(), "DuoDesk: No device connected")
p = Phone(device={"id": "test-1", "name": "iPhone"}, takes=True)
time.sleep(1.5)
check("a phone", words(), "DuoDesk: iPhone is connected")
shot("tray-connected")
u.PostMessageW(t.HWND(h), 0x8001, 1, 0x205)  # a right click, as Explorer tells it
time.sleep(1)
check("a click opens the menu", bool(u.FindWindowW("#32768", None)), True)
shot("tray-menu")
u.PostMessageW(t.HWND(u.FindWindowW("#32768", None)), 0x100, 0x1B, 0)
time.sleep(1)
check("and it closes", bool(u.FindWindowW("#32768", None)), False)
p.s.shutdown(2); p.s.close(); time.sleep(1.5)
check("gone again", words(), "DuoDesk: No device connected")
u.PostMessageW(t.HWND(h), u.RegisterWindowMessageW("TaskbarCreated"), 0, 0); time.sleep(1)
got = shell.Shell_NotifyIconGetRect(ctypes.byref(Icon(ctypes.sizeof(Icon), h, 1)), ctypes.byref(r))
check("still there when the taskbar starts anew", got & 0xffffffff in (0, 1), True)
done()
