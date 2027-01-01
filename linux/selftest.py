"""Tests duohelper in a real GNOME session, X11 or Wayland.

Needs ImageMagick. Expects the helper and its extension to be running, and the text editor and a
terminal to be open. Asks what the phone would, and checks the answers.
"""
import base64, json, os, pathlib, socket, subprocess, sys, time

failed = []
out = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "/tmp")
EDITOR, TERMINAL = "org.gnome.TextEditor.desktop", "org.gnome.Terminal.desktop"


class Phone:
    def __init__(self, **first):
        self.s = socket.create_connection(("127.0.0.1", 47653))
        self.s.settimeout(20)
        self.f = self.s.makefile("rw", encoding="utf-8", newline="\n")
        self.last = {}
        self.send(duo=1, **first)
        self.read("hello")

    def send(self, **k):
        self.f.write(json.dumps(k) + "\n")
        self.f.flush()

    def read(self, kind):
        while True:
            m = json.loads(self.f.readline())
            self.last[m["type"]] = m
            if m["type"] == kind:
                return m

    def ask(self, cmd, **k):
        self.send(cmd=cmd, **k)
        return self.read(cmd)

    def windows(self):
        return self.ask("windows", pictures=False)["windows"]

    def pictures(self, kind, count):
        got = {}
        while len(got) < count:
            m = self.read(kind)
            got[m["n"]] = m
            (out / f"{kind}-{m['n']}.jpg").write_bytes(base64.b64decode(m["jpg"]))
            print("picture", m["n"], m["w"], m["h"], len(m["jpg"]))
        return got

    def close(self):
        self.s.shutdown(2)
        self.s.close()


def check(what, got, want):
    ok = got == want
    print("ok  " if ok else "FAIL", what, "->", got, "" if ok else f"(wanted {want})", flush=True)
    if not ok:
        failed.append(what)


def near(a, b, by=45):
    return all(abs(x - y) <= by for x, y in zip(a, b))


def colors(name):
    """How many different colors a picture has: 1 or 2 is an empty one."""
    return int(subprocess.run(["identify", "-format", "%k", str(out / name)], capture_output=True, text=True).stdout)


def shell(method, *args):
    r = subprocess.run(["gdbus", "call", "--session", "-d", "io.github.hugostiglitz8.DuoHelper",
                        "-o", "/io/github/hugostiglitz8/DuoHelper",
                        "-m", "io.github.hugostiglitz8.DuoHelper." + method, *args], capture_output=True, text=True)
    return r.stdout.strip() or r.stderr.strip()


def front():
    """App, whether it is smaller than the screen, and its rectangle."""
    app, _, free = eval(shell("Front").replace("uint32 ", "").replace("true", "True").replace("false", "False"))
    rect = eval(shell("Focus").replace("true", "True").replace("false", "False"))[-1]
    return app, free, rect


p = Phone(device={"id": "test", "name": "Test"}, takes=True)
has = p.last["hello"]["features"]
print(has)
all_ = p.windows()
print(all_)
editor = next(w["n"] for w in all_ if w["app"] == EDITOR)
terminal = next(w["n"] for w in all_ if w["app"] == TERMINAL)

p.send(cmd="windows")
got = p.pictures("window-shot", len(all_))
check("a picture of every window", all(max(m["w"], m["h"]) <= 900 and colors(f"window-shot-{n}.jpg") > 20 for n, m in got.items()), True)
p.send(cmd="window", app=EDITOR, n=editor); time.sleep(1)
check("a window to the front", front()[:2], (EDITOR, True))
f = p.ask("windows", pictures=False) and p.last["front-windows"]
check("the phone hears of it", (f["app"], f["front"], f["free"]), (EDITOR, editor, True))

p.send(cmd="minimize")
check("minimize", [w["n"] for w in p.read("minimized")["windows"]], [editor])
p.pictures("minimized-shot", 1)
check("with its picture", colors(f"minimized-shot-{editor}.jpg") > 20, True)
time.sleep(1)
p.send(cmd="restore", n=editor); time.sleep(1)
check("and back", front()[0], EDITOR)

check("the desktop", p.ask("desktop")["shown"], True); time.sleep(1)
check("no window is left", all(w["min"] for w in p.windows()), True)
p.send(cmd="desktop-shot")
m = p.read("shot")
(out / "desktop-shot.jpg").write_bytes(base64.b64decode(m["jpg"]))
check("a picture of the desktop", (max(m["w"], m["h"]), colors("desktop-shot.jpg") > 0), (900, True))
check("asked again, only away: stays", p.ask("desktop", show=True)["shown"], True)
check("the windows come back", p.ask("desktop")["shown"], False); time.sleep(1)
check("all of them", any(w["min"] for w in p.windows()), False)
check("the same in front", front()[0], EDITOR)

# Typing: the phone's text editor, the space bar cursor, Enter and Escape.
def edit(text, at, **k):
    m = p.ask("text")
    r = p.ask("text-put", id=m["id"], text=text, at=at, **k)
    time.sleep(0.3)
    return m, r.get("why", r["ok"])


time.sleep(1)
check("the text goes in", edit("Hello from the phone\nsecond 👍🏿 line", 5)[1], True)
m = p.ask("text")
check("and is there, with the cursor", (m["text"], m["sel"]), ("Hello from the phone\nsecond 👍🏿 line", [5, 5]))
p.send(cmd="arrows", x=2, y=0, held=[]); p.send(cmd="arrows", x=-3, y=0, held=["shift"]); time.sleep(0.5)
check("arrow keys", p.ask("text")["sel"], [4, 7])
check("only what changed", edit("Hello from my phone\nsecond 👍🏿 line", 0)[1], True)
check("Enter doesn't end it here", (p.ask("enter")["done"], p.ask("escape")["done"]), (False, False))
m = p.ask("text")
edit("", 0)
check("empty: Escape does", p.ask("escape")["done"], True)
check("a reading only counts once", p.ask("text-put", id=m["id"], text="x")["why"], "gone")
p.send(cmd="window", app=TERMINAL, n=terminal); time.sleep(1)
m, why = edit(f"echo done > {out}/typed", 0, enter=True)
check("a terminal: at the cursor, and Enter waits for a yes", (m.get("blind"), why), (True, "enter"))
p.ask("text-put", id=m["id"], text=f"echo done > {out}/typed", enter=True, over=True); time.sleep(0.7)
check("it ran", (out / "typed").exists() and (out / "typed").read_text(), "done\n")
(out / "typed").unlink(missing_ok=True)
p.send(cmd="window", app=EDITOR, n=editor); time.sleep(1)

# Menus as lists: a right click's (here with the Menu key), and the app's own.
def titles(m):
    return {i["t"]: i for i in m.get("items", []) if "t" in i}


def menu_key():
    shell("Key", str(0xff67), "0", "1")
    return p.ask("context")


m = titles(menu_key())
check("a right click's menu", "Select All" in m and "Check Spelling" in m, True)
i = m["Indentation"]["i"]
check("and the one inside it", "Tabs" in titles(p.ask("context", path=[i])), True)
p.send(cmd="context", close=True); time.sleep(.5)
spelling = lambda m: (m["Check Spelling"]["i"], m["Check Spelling"].get("mark"))
i, was_on = spelling(titles(menu_key()))
p.send(cmd="context", path=[i], title="Check Spelling"); check("choosing one", p.read("pressed")["ok"], True); time.sleep(.5)
i, now_on = spelling(titles(menu_key()))
check("it did it", bool(now_on), not was_on)
p.send(cmd="context", path=[i], title="Something else"); check("never another one", p.read("pressed")["ok"], False); time.sleep(.5)
i, _ = spelling(titles(menu_key()))
p.send(cmd="context", path=[i], title="Check Spelling"); p.read("pressed"); time.sleep(.5)
check("no menu, no list", p.ask("context")["ok"], False)
m = p.ask("menu", path=[]); own = titles(m)
check("the app's menus", (m["app"], "Main menu" in own), ("Text Editor", True))
check("what GNOME can do with it", "Minimize" in titles(p.ask("menu", path=[0], pid=m["pid"])), True)
check("its own", "Preferences" in titles(p.ask("menu", path=[own["Main menu"]["i"]], pid=m["pid"])), True)
check("which is closed again", p.ask("context")["ok"], False)
check("the icons by the clock", p.ask("extras")["ok"], True)

# The phone as a remote, without a picture.
r = Phone(remote=True)
check("a remote", "remote" in r.last["hello"]["features"] and r.read("locked")["locked"], False)
place = lambda: eval(shell("Focus").replace("true", "1").replace("false", "0"))[3]
x, y = place()
wx, wy, ww, wh = front()[2]
by = eval(shell("Scale"))[0]  # it moves in points
r.send(cmd="input", k="move", x=(wx + ww / 2 - x) / by, y=(wy + wh / 2 - y) / by); time.sleep(.3)
check("the pointer goes there", near(place(), (wx + ww / 2, wy + wh / 2), 2), True)
r.send(cmd="input", k="click", b=0); time.sleep(.3)
r.send(cmd="input", k="text", text="wörld 👍"); time.sleep(1.5)
check("it types, also what no key has", p.ask("text")["text"], "wörld 👍")
r.send(cmd="input", k="key", key="VK_A", held=["cmd"]); r.send(cmd="input", k="key", key="VK_BACK"); time.sleep(.5)
check("a Mac's keys", p.ask("text")["text"], "")
source = lambda: subprocess.run(["pactl", "get-default-source"], capture_output=True, text=True).stdout.strip()
if "mic" in r.last["hello"]["features"]:
    before = source()
    r.send(cmd="mic", on=True); time.sleep(1)
    check("the phone's microphone is the input", source(), "duodesk_microphone")
    r.close(); time.sleep(1)
    check("and no longer when the phone is gone", source(), before)
else:
    print("no sound service: the microphone wasn't tried")
    r.close()

p.send(cmd="new-window", app=EDITOR); time.sleep(3)
more = [w["n"] for w in p.windows() if w["app"] == EDITOR]
check("another window", len(more), 2)
p.send(cmd="close", n=next(n for n in more if n != editor))
check("only that one closed", [w["n"] for w in p.read("windows")["windows"] if w["app"] == EDITOR], [editor])

p.send(cmd="window", app=TERMINAL, n=terminal); time.sleep(1)
term_was = front()[2]
p.send(cmd="window", app=EDITOR, n=editor); time.sleep(1)
was = front()[2]
if "dock-while" in has:
    check("the dock hides for the phone", p.ask("dock", hidden=True, **{"while": True})["hidden"], True)
if "dock-peek" in has:
    # Its edge, far from what blinks or has a clock.
    edge = lambda: subprocess.run(["bash", "-c", '[ -n "$DISPLAY" ] && import -window root -crop 30x200+10+600 rgb:- | md5sum'], capture_output=True).stdout
    time.sleep(1); away = edge(); p.ask("dock", peek=True); time.sleep(1.5)
    check("a peek at it: the pointer is at its edge", place()[0], 0)
    if away:
        check("and it is there", edge() != away, True)
    q = Phone(remote=True); q.send(cmd="input", k="move", x=700, y=0); time.sleep(1.5); q.close()
    if away:
        check("and away again", edge() == away, True)
if "fit" in has:
    screen = lambda: subprocess.run("xrandr | grep -o 'current [0-9]* x [0-9]*'", shell=True, capture_output=True, text=True).stdout.split()[1::2]
    before = screen()
    for w, h in [(1002, 1426), (1426, 1002), (900, 1400)]:
        s = time.time(); r = p.ask("fit", w=w, h=h)
        print(r, f"{time.time() - s:.1f} s")
        check(f"fit {w}x{h}", (r.get("w"), r.get("h")) in [(w, h), (w * 2, h * 2)], True)
        time.sleep(2)
p.send(cmd="posture", open=False); time.sleep(2)
check("folded: it fills the screen", front()[:2], (EDITOR, False))
p.send(cmd="window", app=TERMINAL, n=terminal); time.sleep(1.5)
check("and so does the next", front()[:2], (TERMINAL, False))
p.send(cmd="new-window", app=EDITOR); time.sleep(3)
check("and a new one", front()[:2], (EDITOR, False))
subprocess.run(["bash", "-c", f"command -v import >/dev/null && [ -n \"$DISPLAY\" ] && import -window root {out}/folded.png"])
new = next(w["n"] for w in p.windows() if w["app"] == EDITOR and w["n"] != editor)
p.send(cmd="close", n=new); p.read("windows"); time.sleep(1)
p.send(cmd="window", app=TERMINAL, n=terminal); time.sleep(1)
check("made smaller by hand", p.ask("fill")["full"], False); time.sleep(1.5)
check("it stays so", front()[:2], (TERMINAL, True))
p.send(cmd="posture", open=True); time.sleep(1)
p.send(cmd="window", app=EDITOR, n=editor); time.sleep(1)
check("unfolded: windows again", front()[:2], (EDITOR, True))

# Unfolded: moving, sizes and snapping, with the editor in front.
def room():
    s, a, windows, _ = eval(shell("Room").replace("uint32 ", "").replace("true", "True").replace("false", "False").replace("@a(iiii) ", ""))
    return s, a, {w[0]: w[1] for w in windows}


def move(answer=None, **k):
    p.send(cmd="move", **k)
    m = p.read(answer) if answer else None
    time.sleep(0.4)
    return m


def drag(x, y):
    """As the phone does it: in steps, with where the finger is."""
    for i in range(1, 9):
        p.send(cmd="move", x=(x - .5) * W * i / 8, y=(y - .5) * H * i / 8, finger=[.5 + (x - .5) * i / 8, .5 + (y - .5) * i / 8])
        time.sleep(0.03)
    time.sleep(0.4)


def frame():
    time.sleep(1)
    p.windows()
    return p.last["front-frame"]


f = frame()
(_, _, W, H), (ax, ay, aw, ah), at = room()
k = 2 if "fit" in has and W > 1500 else 1
check("the front window's frame", (f["n"], f.get("can")), (editor, ["close", "min", "full", "resize"]))
m = move("move", begin=True)
check("a finger takes the window", (m["ok"], m["w"], m["h"]), (True, W, H))
x, y, w, h = at[editor]
move(x=30 * k, y=20 * k, finger=[.5, .5])
check("it goes along", near(room()[2][editor], (x + 30 * k, max(y + 20 * k, ay), w, h), 2), True)
move(end=True)
move("move", begin=True, corner="br"); move(x=-60 * k, y=-40 * k); move(end=True)
got = room()[2][editor]
size = got[2:]
check("smaller by its corner", got[2] < w and got[3] < h and got[0] == x + 30 * k, True)
wide = W > H
first, other = ("left", "right") if wide else ("top", "bottom")
half = (ax, ay, aw // 2, ah) if wide else (ax, ay, aw, ah // 2)
rest = (ax + aw // 2, ay, aw // 2, ah) if wide else (ax, ay + ah // 2, aw, ah // 2)
move("move", begin=True)
drag(.01, .3)
check("the outline shows where", p.read("snap")["to"], first)
subprocess.run(["bash", "-c", f"command -v import >/dev/null && [ -n \"$DISPLAY\" ] && import -window root {out}/snap.png"])
m = move("snapped", end=True)
check("snapped", (m["n"], m["to"], m["taken"]), (editor, first, False))
check("to a half", near(room()[2][editor], half), True)
move("move", begin=True); move(drop=True)
move(fill=terminal); time.sleep(1)
at = room()[2]
check("the terminal into the rest", near(at[terminal], rest), True)
f = frame()
check("a pair", (f["n"], f.get("dock"), f.get("pair")), (terminal, other, True))
subprocess.run(["bash", "-c", f"command -v import >/dev/null && [ -n \"$DISPLAY\" ] && import -window root {out}/pair.png"])
move("move", begin=True, edge=True); move(x=aw // 10 if wide else 0, y=0 if wide else ah // 10); move(end=True)
now = room()[2]
i = 2 if wide else 3
check("the edge between them", now[editor][i] > at[editor][i] + 40 and now[terminal][i] < at[terminal][i] - 40, True)
if "fit" in has:
    p.ask("fit", w=1400, h=900)
    time.sleep(3)
    _, (ax, ay, aw, ah), at = room()
    check("turned: side by side", at[editor][0] == ax and at[editor][3] > ah * .9 and at[terminal][0] > aw * .4, True)
    subprocess.run(["bash", "-c", f"command -v import >/dev/null && [ -n \"$DISPLAY\" ] && import -window root {out}/turned.png"])
    p.ask("fit", w=900, h=1400); time.sleep(3)
    at = room()[2]
    check("and back", at[editor][1] < at[terminal][1] and near((at[editor][2],), (W,)), True)
p.send(cmd="window", app=EDITOR, n=editor); time.sleep(.6)
move("move", begin=True); drag(.5, .6); move(end=True)
check("pulled out it has its size again", near(room()[2][editor][2:], size, 4), True)
move("move", begin=True); drag(.5, .005)
check("the top is full screen", p.read("snap")["to"], "full")
move(end=True); time.sleep(.5)
check("and it is", front()[:2], (EDITOR, False))
check("the phone knows what it can do", p.windows() and p.last["front-windows"]["can"], ["close", "min", "full", "resize"])
check("full: a finger can't move it", move("move", begin=True)["ok"], False)
check("unless it may shrink", move("move", begin=True, shrink=True)["ok"], True)
move(end=True)
check("then it is free", front()[1], True)
m = move("snapped", snap=True); move(end=True)
check("the front one to a half", (m["n"], m["to"]), (editor, first))
p.send(cmd="new-window", app=EDITOR); time.sleep(3)
p.send(cmd="close"); time.sleep(1.5)
check("close: the front one", [w["n"] for w in p.windows() if w["app"] == EDITOR], [editor])

p.send(cmd="posture", open=False); time.sleep(1)
check("folded again", front()[:2], (EDITOR, False))
p.ask("desktop"); time.sleep(1)
p.send(cmd="window", app=EDITOR, n=editor); time.sleep(1)
# GNOME switches extensions off while the computer is locked.
extension = lambda on: subprocess.run(["gnome-extensions", "enable" if on else "disable", "duohelper@hugostiglitz8.github.io"])
extension(False); time.sleep(2); extension(True); time.sleep(2)
check("folded still, after a lock", front()[:2], (EDITOR, False))
p.close()
extension(False)
print("waiting for the phone to be given up, while locked", flush=True)
time.sleep(27)
extension(True); time.sleep(3)
if "fit" in has:
    check("normal screens are back", screen(), before)
p = Phone()
check("nothing is left minimized", any(w["min"] for w in p.windows()), False)
app, free, now = front()
check("windows again", (app, free), (EDITOR, True))
print(was, "->", now)
# Without a screen of its own the phone moved them on the normal one: they stay.
check("where it was", "fit" not in has or all(abs(a - b) < 5 for a, b in zip(was, now)), True)
p.send(cmd="window", app=TERMINAL, n=terminal); time.sleep(1)
now = front()[2]
print(term_was, "->", now)
check("the terminal too", "fit" not in has or all(abs(a - b) < 20 for a, b in zip(term_was, now)), True)
if "dock-while" in has:
    check("the dock is back", p.ask("dock")["hidden"], False)

print("FAILED: " + ", ".join(failed) if failed else "ALL OK")
sys.exit(bool(failed))
