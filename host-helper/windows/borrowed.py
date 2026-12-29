"""Like a computer that has virtual monitors for a purpose of their own, one of them
the main screen. DuoHelper may borrow one for a phone, but afterwards everything has
to be as it was. For GitHub's Windows machines, after selftest.py.
"""
import ctypes, json, os, pathlib, re, socket, subprocess, sys, time

u = ctypes.windll.user32
u.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))
app = pathlib.Path(os.environ["ProgramFiles"]) / "DuoHelper"
settings = pathlib.Path(r"C:\VirtualDisplayDriver\vdd_settings.xml")
failed = []


class DEVMODE(ctypes.Structure):
    _fields_ = [("name", ctypes.c_wchar * 32), ("ver", ctypes.c_ushort * 2), ("size", ctypes.c_ushort),
                ("extra", ctypes.c_ushort), ("fields", ctypes.c_ulong), ("x", ctypes.c_long), ("y", ctypes.c_long),
                ("orientation", ctypes.c_ulong * 2), ("misc", ctypes.c_short * 5), ("form", ctypes.c_wchar * 32),
                ("log", ctypes.c_ushort), ("bits", ctypes.c_ulong), ("w", ctypes.c_ulong), ("h", ctypes.c_ulong),
                ("flags", ctypes.c_ulong), ("hz", ctypes.c_ulong), ("rest", ctypes.c_ulong * 8)]


class DEVICE(ctypes.Structure):
    _fields_ = [("cb", ctypes.c_ulong), ("name", ctypes.c_wchar * 32), ("text", ctypes.c_wchar * 128),
                ("flags", ctypes.c_ulong), ("id", ctypes.c_wchar * 128), ("key", ctypes.c_wchar * 128)]


def check(what, got, want):
    ok = got == want
    print("ok  " if ok else "FAIL", what, "" if ok else f"\n  got    {got}\n  wanted {want}", flush=True)
    if not ok:
        failed.append(what)


def run(*a):
    r = subprocess.run(a, capture_output=True, text=True)
    return (r.stdout + r.stderr).strip()


def screens():
    return run(app / "duohelper.exe", "--screens")


def adapters():
    out, i = [], 0
    while True:
        d = DEVICE(cb=ctypes.sizeof(DEVICE))
        if not u.EnumDisplayDevicesW(None, i, ctypes.byref(d), 0):
            return out
        out.append(d)
        i += 1


def place(name, x, w, h, hz, primary=False):
    """Saved, as Windows' Settings would. No size: off the desktop."""
    m = DEVMODE(size=ctypes.sizeof(DEVMODE), x=x, y=0, w=w, h=h, hz=hz, bits=32,
                fields=0x20 | 0x80000 | 0x100000 | (0x40000 if w else 0) | (0x400000 if hz else 0))
    r = u.ChangeDisplaySettingsExW(name, ctypes.byref(m), None, 0x10000001 | (0x10 if primary else 0), None)
    print("place", name, x, w, h, hz, "->", r)


def phone(*lines, monitor=False):
    s = socket.create_connection(("127.0.0.1", 47653))
    s.settimeout(20)
    f = s.makefile("rw", encoding="utf-8", newline="\n")

    def ask(kind, **k):
        f.write(json.dumps(k) + "\n")
        f.flush()
        while True:
            m = json.loads(f.readline())
            if m["type"] == kind:
                return m
    hello = ask("hello", duo=1, **({"monitor": True} if monitor else {}))
    return s, ask, hello["features"]


def visit(what):
    before = screens()
    print(before)
    s, ask, features = phone()
    check(f"{what}: the phone is offered a screen", "fit" in features, True)
    for w, h in [(698, 1016), (1016, 698), (610, 1030)]:
        r = ask("fit", cmd="fit", w=w, h=h)
        check(f"{what}: {w}x{h}", (r.get("w"), r.get("h")), (w * 2, h * 2))
        print(screens())
    s.shutdown(2)
    s.close()
    time.sleep(27)
    check(f"{what}: all as before", screens(), before)
    return before


def killed(what, before):
    """While the phone was there."""
    s, ask, _ = phone()
    ask("fit", cmd="fit", w=698, h=1016)
    subprocess.run(["taskkill", "/f", "/im", "duohelper.exe"], capture_output=True)
    time.sleep(2)
    subprocess.run(["schtasks", "/run", "/tn", "DuoHelper"], capture_output=True)
    time.sleep(6)
    check(f"{what}, after a crash: all as before", screens(), before)


# From here on the monitors aren't ours.
(app / "our-monitor").unlink()
subprocess.run(["taskkill", "/f", "/im", "duohelper.exe"], capture_output=True)
xml = settings.read_text()
xml = re.sub(r"<count>\d+</count>", "<count>2</count>", xml)
xml = xml.replace("</resolutions>", "<resolution><width>3024</width><height>1890</height><refresh_rate>120</refresh_rate></resolution>\n    </resolutions>")
settings.write_text(xml)
print(run("pnputil", "/restart-device", "/deviceid", r"Root\MttVDD"))
time.sleep(6)
subprocess.run(["schtasks", "/run", "/tn", "DuoHelper"], capture_output=True)
time.sleep(4)
mine = [d for d in adapters() if "MttVDD" in d.id or "Virtual Display" in d.text]
print([(d.name, d.text, d.id, d.flags) for d in adapters()])
one, two = mine[0].name, mine[1].name
real = [d.name for d in adapters() if d.flags & 1 and d.name not in (one, two)]
place(one, 0, 3024, 1890, 120, primary=True)
for i, n in enumerate(real):
    place(n, -1024 * (i + 1), 1024, 768, 0)
place(two, 0, 0, 0, 0)
u.ChangeDisplaySettingsExW(None, None, None, 0, None)
time.sleep(4)

s, ask, features = phone(monitor=True)
check("a computer isn't offered one", "fit" in features, False)
check("and gets none", ask("fit", cmd="fit", w=1512, h=944)["ok"], False)
s.close()

free = visit("one is free")
check("that was with a virtual main screen", "at: (0, 0), size: (3024, 1890), hz: 120" in free and free.count("#MTT") == 2, True)

killed("one is free", free)

# The driver has started anew for the phone's sizes, so the names have changed.
two = next(d.name for d in adapters() if "Virtual Display" in d.text and not d.flags & 1)
place(two, 3024, 1920, 1080, 60)
u.ChangeDisplaySettingsExW(None, None, None, 0, None)
time.sleep(4)
both = visit("both in use")
check("that was with both in use", both.count("#MTT"), 3)
killed("both in use", both)

# Off while nobody is connected: then a Mac may have one as well.
ours = [d.name for d in adapters() if "Virtual Display" in d.text]
for i, n in enumerate(real):
    place(n, -1024 * i, 1024, 768, 0, primary=i == 0)
for n in ours:
    place(n, 0, 0, 0, 0)
u.ChangeDisplaySettingsExW(None, None, None, 0, None)
time.sleep(4)
off = visit("both off")
check("that was with none in use", off.count("#MTT"), 1)  # the phone's line
killed("both off", off)
s, ask, features = phone(monitor=True)
check("now a computer is offered one", "fit" in features, True)
for w, h in [(1512, 944), (1728, 1080)]:
    r = ask("fit", cmd="fit", w=w, h=h)
    check(f"a computer: {w}x{h}", (r.get("w"), r.get("h")), (w * 2, h * 2))
    now = screens()
    check("the only one, 120 Hz, twice as big", (now.count("Screen {"), "hz: 120" in now, "Some(200)" in now), (1, True, True))
s.sendall(b'{"cmd":"unfit"}\n'); time.sleep(6)
check("a computer: its button brings the real ones back", screens(), off)
check("and again", ask("fit", cmd="fit", w=1512, h=944).get("w"), 3024)
s.shutdown(2); s.close()
time.sleep(27)
check("a computer: all as before", screens(), off)

check("the settings from before are kept", settings.with_name("vdd_settings.before-duohelper.xml").exists(), True)
print("FAILED: " + ", ".join(failed) if failed else "ALL OK")
sys.exit(bool(failed))
