"""Tests duohelper.exe on a real Windows desktop (GitHub's Windows machines).

Expects the installer to have run, so the helper is listening. Opens Notepad and
Edge, clicks around the way the phone would, and checks the answers.
"""
import base64, ctypes, json, os, pathlib, socket, struct, subprocess, sys, time

u = ctypes.windll.user32
u.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))
here = pathlib.Path(__file__).parent
failed = []


class Phone:
    def __init__(self, **first):
        self.s = socket.create_connection(("127.0.0.1", 47653))
        self.s.settimeout(20)
        self.f = self.s.makefile("rw", encoding="utf-8", newline="\n")
        self.last, self.icons = {}, {}
        self.send(duo=1, **first)
        self.read("hello")

    def send(self, **k):
        self.f.write(json.dumps(k) + "\n")
        self.f.flush()

    def read(self, kind):
        while True:
            m = json.loads(self.f.readline())
            self.last[m["type"]] = m
            if m["type"] == "icon":
                self.icons[m["id"]] = base64.b64decode(m["png"])
            if m["type"] == kind:
                return m

    def ask(self, cmd, **k):
        self.send(cmd=cmd, **k)
        return self.read(cmd)

    def app(self, part, front=False):
        """Waits until the app is open (or in front)."""
        end = time.time() + 20
        while time.time() < end:
            for a in self.last.get("apps", {}).get("apps", []):
                if part in a["id"].lower() and (not front or self.last["apps"]["front"] == a["id"]):
                    return a
            self.read("apps")


def check(what, got, want):
    ok = got == want
    print("ok  " if ok else "FAIL", what, "->", got, "" if ok else f"(wanted {want})", flush=True)
    if not ok:
        failed.append(what)


def click(x, y):
    u.SetCursorPos(x, y)
    time.sleep(0.05)
    u.mouse_event(2, 0, 0, 0, 0)
    u.mouse_event(4, 0, 0, 0, 0)


def front_rect():
    r = (ctypes.c_long * 4)()
    u.GetWindowRect(u.GetForegroundWindow(), r)
    return list(r)


def shot(name):
    subprocess.run(["powershell", "-NoProfile", "-Command", f"""
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
Add-Type 'using System.Runtime.InteropServices; public class D {{ [DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); }}'
[D]::SetProcessDPIAware() | Out-Null
$b=[Windows.Forms.SystemInformation]::VirtualScreen
$i=New-Object Drawing.Bitmap $b.Width,$b.Height
[Drawing.Graphics]::FromImage($i).CopyFromScreen($b.Location,[Drawing.Point]::Empty,$b.Size)
$i.Save('{here / (name + ".png")}')"""])


def screen():
    return u.GetSystemMetrics(0), u.GetSystemMetrics(1), u.GetSystemMetrics(80)


def screens():
    exe = os.environ["ProgramFiles"] + r"\DuoHelper\duohelper.exe"
    return subprocess.run([exe, "--screens"], capture_output=True, text=True).stdout.strip()


p = Phone()
print(p.last["hello"])
notepad = subprocess.Popen(["notepad.exe"])
a = p.app("notepad", front=True)
print(a)
time.sleep(2)
l, t, r, b = front_rect()
click((l + r) // 2, (t + b) // 2)
check("notepad text", p.ask("focus")["state"], "text")
shot("notepad")

edge = r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"
page = here / "selftest.html"
subprocess.Popen([edge, "--no-first-run", "--disable-features=msImplicitSignin", f"--user-data-dir={os.environ['TEMP']}\\edge-selftest",
                  "--app=" + page.as_uri(), "--window-position=0,0", "--window-size=900,700"])
print(p.app("msedge", front=True))
time.sleep(4)
shot("edge")
# selftest.html puts its own position on the screen in the window title.
title = ctypes.create_unicode_buffer(200)
u.GetWindowTextW(u.GetForegroundWindow(), title, 200)
print("title:", title.value)
ox, oy, k = [float(n) for n in title.value.split()[1:4]]
for what, x, y, want in [
    ("web input", 250, 70, "text"), ("web button", 200, 150, "none"),
    ("web rich text", 250, 260, "text"), ("web plain text", 170, 365, "none"),
    ("web drop-down", 480, 70, "none"), ("web input again", 250, 70, "text"),
]:
    if want == "none" and what == "web input again":
        u.keybd_event(27, 0, 0, 0)
    click(int((ox + x) * k), int((oy + y) * k))
    check(what, p.ask("focus")["state"], want)
    if what == "web drop-down":
        u.keybd_event(27, 0, 0, 0); u.keybd_event(27, 0, 2, 0); time.sleep(0.5)

# The first tap in a browser that has only just started.
for i in range(4):
    subprocess.run(["taskkill", "/f", "/im", "msedge.exe"], capture_output=True)
    end = time.time() + 20
    while "msedge" in p.read("apps")["front"].lower() and time.time() < end:
        pass
    subprocess.Popen([edge, "--no-first-run", "--disable-features=msImplicitSignin", f"--user-data-dir={os.environ['TEMP']}\\edge-selftest-{i}",
                      "--app=" + page.as_uri(), "--window-position=0,0", "--window-size=900,700"])
    p.app("msedge", front=True)
    time.sleep(3)
    click(int((ox + 250) * k), int((oy + 70) * k))
    state = p.ask("focus")["state"]
    if state != "text":
        print(f"first tap in a new browser, {i + 1}: {state} at first")
        time.sleep(1); state = p.ask("focus")["state"]
    check(f"first tap in a new browser, {i + 1}", state, "text")
    if state != "text":
        shot(f"first-tap-{i}")
        for t in range(4):
            time.sleep(1)
            print("  a second later:", p.ask("focus")["state"])

p.send(cmd="activate", id=a["id"])
check("switch to notepad", bool(p.app("notepad", front=True)), True)
for i, png in p.icons.items():
    print("icon", i, struct.unpack(">II", png[16:24]), len(png))
check("icons", all(i[:4] == b"\x89PNG" for i in p.icons.values()) and len(p.icons) >= 2, True)

lib = {x["name"]: x["id"] for x in p.ask("library")["apps"]}
print(len(lib), "in the library:", sorted(lib.items()))
paint = next((n for n in ("Paint", "Character Map", "Wordpad") if n in lib), "Paint")
p.send(cmd="icons", ids=[lib[paint], "no such app"])
png = base64.b64decode(p.read("library-icon")["png"])
check("library icon", struct.unpack(">II", png[16:24]), (176, 176))
p.send(cmd="open", id=lib[paint])
new = p.app({"Paint": "paint", "Character Map": "charmap", "Wordpad": "wordpad"}[paint], front=True)
print("opened", new)
check("open from the library", bool(new), True)
out = subprocess.run(["powershell", "-NoProfile", "-Command", """
Add-Type 'using System;using System.Runtime.InteropServices; public class T {
[DllImport("advapi32.dll")] public static extern bool OpenProcessToken(IntPtr p,int a,out IntPtr t);
[DllImport("advapi32.dll")] public static extern bool GetTokenInformation(IntPtr t,int c,out int v,int l,out int r);}'
Get-Process mspaint,charmap,explorer,duohelper -EA 0 | % { $t=[IntPtr]::Zero; $e=0; $r=0
[T]::OpenProcessToken($_.Handle,8,[ref]$t)|Out-Null; [T]::GetTokenInformation($t,20,[ref]$e,4,[ref]$r)|Out-Null; "$($_.Name) elevated=$e" }"""],
    capture_output=True, text=True).stdout
print(out)
p.send(cmd="open", id=lib["Notepad"])
check("open brings the open Notepad forward", bool(p.app("notepad", front=True)), True)
check("and doesn't start another", sum("notepad" in x["id"].lower() for x in p.last["apps"]["apps"]), 1)

# Windows, as the phone's app switcher asks for them.
def pictures(kind, **ask):
    """Asks, and gives the list and the pictures."""
    p.send(**ask)
    got, all_, end = {}, p.read("windows" if kind == "window-shot" else "minimized")["windows"], time.time() + 20
    want = {w["n"] for w in all_ if not w.get("min")}
    while want - set(got) and time.time() < end:
        m = p.read(kind)
        got[m["n"]] = m
    for n, m in got.items():
        name = next(w["app"] for w in all_ if w["n"] == n).rsplit("\\")[-1].split(".")[0]
        (here / f"{kind}-{name}-{n}.jpg").write_bytes(base64.b64decode(m["jpg"]))
        print("picture", name, m["w"], m["h"], len(m["jpg"]))
    return all_, got


def colors(m):
    """How many different colors: 1 or 2 is an empty picture."""
    f = pathlib.Path(os.environ["TEMP"]) / "shot.jpg"
    f.write_bytes(base64.b64decode(m["jpg"]))
    return int(subprocess.run(["powershell", "-NoProfile", "-Command", f"""Add-Type -AssemblyName System.Drawing
$b=[Drawing.Bitmap]::FromFile('{f}'); $s=@{{}}
for($x=0;$x -lt $b.Width;$x+=9){{for($y=0;$y -lt $b.Height;$y+=9){{$s[$b.GetPixel($x,$y).ToArgb()]=1}}}}
$s.Count"""], capture_output=True, text=True).stdout)


all_, got = pictures("window-shot", cmd="windows")
print(all_)
note = next(w for w in all_ if "notepad" in w["app"].lower())
web = next(w for w in all_ if "msedge" in w["app"].lower())
check("the window used last is the first", all_[0]["n"], note["n"])
check("a picture of each", len(got), len(all_))
check("not empty ones", all(colors(m) > 8 for m in got.values()), True)
p.send(cmd="window", app=web["app"], n=web["n"])
check("a window to the front", bool(p.app("msedge", front=True)), True)
while p.read("front-windows")["app"] != web["app"]:
    pass
check("the phone hears which one it is", p.last["front-windows"]["front"], web["n"])
small_, got = pictures("minimized-shot", cmd="minimize")
check("minimized, with its picture", ([w["n"] for w in small_], colors(got[web["n"]]) > 8), ([web["n"]], True))
p.send(cmd="restore", n=web["n"])
check("and back", bool(p.app("msedge", front=True)), True)
check("the desktop", p.ask("desktop")["shown"], True)
time.sleep(1)
shot("desktop")
check("no window is left", all(w["min"] for w in p.ask("windows", pictures=False)["windows"]), True)
p.send(cmd="desktop-shot")
m = p.read("shot")
(here / "desktop-shot.jpg").write_bytes(base64.b64decode(m["jpg"]))
print("desktop picture", m["w"], m["h"], "colors", colors(m))
check("the windows come back", p.ask("desktop")["shown"], False)
time.sleep(1)
check("all of them", any(w["min"] for w in p.ask("windows", pictures=False)["windows"]), False)
p.send(cmd="new-window", app=note["app"]); time.sleep(3)
notes = [w["n"] for w in p.ask("windows", pictures=False)["windows"] if w["app"] == note["app"]]
check("another window", len(notes), 2)
p.send(cmd="close", n=next(n for n in notes if n != note["n"]))
left = p.read("windows")["windows"]
check("only that one closed", [w["n"] for w in left if w["app"] == note["app"]], [note["n"]])
p.send(cmd="quit", id=new["id"])
time.sleep(2)
check("quit", any(w["app"] == new["id"] for w in p.ask("windows", pictures=False)["windows"]), False)
p.send(cmd="activate", id=a["id"]); p.app("notepad", front=True); time.sleep(1)

zoomed = lambda: bool(u.IsZoomed(u.GetForegroundWindow()))
was = front_rect()
r = p.ask("fill"); time.sleep(1)
check("fill", (r["ok"], r["full"], zoomed()), (True, True, True))
shot("filled")
r = p.ask("fill"); time.sleep(1)
check("and back", (r["ok"], r["full"], front_rect()), (True, False, was))


def work_height():
    r = (ctypes.c_long * 4)()
    u.SystemParametersInfoW(0x30, 0, r, 0)
    return r[3] - r[1]


hidden, room = p.ask("dock")["hidden"], work_height()
check("taskbar at first", hidden, False)
check("hide the taskbar", p.ask("dock", hidden=True)["hidden"], True)
time.sleep(2)
check("more room", work_height() > room, True)
check("show the taskbar", p.ask("dock", hidden=False)["hidden"], False)
time.sleep(2)
check("as before", work_height(), room)

if "fit" in p.last["hello"]["features"]:
    before, all_before = screen(), screens()
    print("screens before", before, all_before, sep="\n")
    p.send(cmd="activate", id=a["id"]); time.sleep(2)
    small = front_rect()
    check("the taskbar hides for the phone", p.ask("dock", hidden=True, **{"while": True})["hidden"], True)
    for w, h in [(1002, 1426), (1426, 1002), (900, 1400)]:
        s = time.time()
        r = p.ask("fit", w=w, h=h)
        print(r, f"{time.time() - s:.1f} s")
        check(f"fit {w}x{h}", (r.get("w"), r.get("h")), (w * 2, h * 2))
        time.sleep(1)
        check("the only screen", screen(), (w * 2, h * 2, 1))
        now = screens()
        print(now)
        check("120 Hz, twice as big", "hz: 120" in now and "Some(200)" in now, True)
        shot(f"fit-{w}")
    check("Notepad is still small", zoomed(), False)
    p.send(cmd="posture", open=False); time.sleep(2)
    check("folded: Notepad fills the screen", ("notepad" in p.app("notepad", front=True)["id"].lower(), zoomed()), (True, True))
    p.send(cmd="activate", id=next(x["id"] for x in p.last["apps"]["apps"] if "msedge" in x["id"].lower()))
    p.app("msedge", front=True); time.sleep(2)
    check("and so does the next app", zoomed(), True)
    shot("folded")
    p.ask("fill"); time.sleep(2)
    check("made smaller by hand it stays so", zoomed(), False)
    p.send(cmd="activate", id=a["id"]); p.app("notepad", front=True); time.sleep(1)
    p.send(cmd="posture", open=True); time.sleep(2)
    check("unfolded: windows again", zoomed(), False)
    p.send(cmd="posture", open=False); time.sleep(2)
    check("folded again", zoomed(), True)
    web = next(w for w in p.ask("windows", pictures=False)["windows"] if "msedge" in w["app"].lower())
    p.ask("desktop"); time.sleep(3)
    p.send(cmd="activate", id=a["id"]); p.app("notepad", front=True); time.sleep(1)
    check("desktop, then one app", (bool(u.IsIconic(ctypes.c_void_p(note["n"]))), bool(u.IsIconic(ctypes.c_void_p(web["n"])))), (False, True))
    p.s.shutdown(2); p.s.close()
    time.sleep(10)
    check("still fitted after 10 s without the phone", screen(), (1800, 2800, 1))
    time.sleep(14)
    check("normal screens are back", screen(), before)
    check("all as before", screens(), all_before)
    now = None
    for i in range(20):  # Windows may move them late
        r = (ctypes.c_long * 4)()
        u.GetWindowRect(ctypes.c_void_p(note["n"]), r)
        if list(r) != now:
            now = list(r)
            print(f"   Notepad {i / 2} s later", now)
        time.sleep(.5)
    print("in front:", [w["app"] for w in Phone().ask("windows", pictures=False)["windows"]][:2])
    log = os.path.join(os.environ["LOCALAPPDATA"], "DuoHelper.log")
    print("helper's log:", open(log, errors="replace").read()[-1500:] if os.path.exists(log) else None)
    for w in Phone().ask("windows", pictures=False)["windows"]:
        box = (ctypes.c_long * 4)()
        u.GetWindowRect(ctypes.c_void_p(w["n"]), box)
        print("  ", w["app"], "minimized" if w["min"] else list(box))
    print("Notepad", small, "->", now)  # often two pixels off, after the other scaling
    check("Notepad is where it was", (bool(u.IsZoomed(ctypes.c_void_p(note["n"]))), all(abs(a - b) < 5 for a, b in zip(small, now))), (False, True))
    check("Edge isn't left minimized", bool(u.IsIconic(ctypes.c_void_p(web["n"]))), False)
    check("the taskbar is back", Phone().ask("dock")["hidden"], False)
else:
    check("fit is offered", False, True)

print("FAILED: " + ", ".join(failed) if failed else "ALL OK")
sys.exit(bool(failed))
