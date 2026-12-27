"""The open phone: moving, sizes, snapping, and the phone as a remote. Only talks
to duohelper.exe, so it also runs from outside, against Wine:
python3 unfolded.py "command that opens another Notepad", since Wine can't do that
for the phone. Expects a Notepad window.
"""
import json, socket, subprocess, sys, time

failed = []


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


def check(what, got, want):
    ok = got == want
    print("ok  " if ok else "FAIL", what, "->", got, "" if ok else f"(wanted {want})", flush=True)
    if not ok:
        failed.append(what)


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


def frame(n=None):
    """The front window's, or of this one, brought to the front."""
    if n:
        p.send(cmd="window", app=notepad, n=n)
    time.sleep(1)
    p.windows()
    return p.last["front-frame"]


def box(n=None):
    x, y, w, h = frame(n)["at"]
    return [round(x * W), round(y * H), round(w * W), round(h * H)]


def near(a, b, by=6):
    ok = len(a) == len(b) and all(abs(x - y) <= by for x, y in zip(a, b))
    if not ok:
        print("  ", a, "isn't near", b)
    return ok


def another():
    if len(sys.argv) > 1:
        subprocess.run(sys.argv[1], shell=True)
    else:
        p.send(cmd="new-window", app=notepad)
    time.sleep(3)


p = Phone()
p.send(cmd="posture", open=True)
notepad = next(w["app"] for w in p.windows() if "notepad" in w["app"].lower())
p.send(cmd="activate", id=notepad); time.sleep(1)
another()
b, a = [w["n"] for w in p.windows() if w["app"] == notepad][:2]
frame(b)  # Notepad may open where one was last
move("move", begin=True, shrink=True); move(x=30, y=60, finger=[.5, .5]); move(end=True)
move("move", begin=True, corner="br"); move(x=-90, y=-90); move(end=True)
f = frame(a)
check("the front window's frame", (f["n"], f.get("can")), (a, ["close", "min", "full", "resize"]))
m = move("move", begin=True)
W, H = m["w"], m["h"]
check("a finger takes the window", m["ok"], True)
move(end=True)
x, y, w, h = box()
move("move", begin=True); move(x=30, y=20, finger=[.5, .5]); move(end=True)
check("it goes along", near(box(), (x + 30, y + 20, w, h), 2), True)
move("move", begin=True, corner="br"); move(x=-60, y=-40); move(end=True)
size = box()[2:]
check("smaller by its corner", near(box(), (x + 30, y + 20, w - 60, h - 40), 2), True)
move("move", begin=True, corner="tl"); move(x=-10, y=-10); move(end=True)
check("bigger by another", near(box(), (x + 20, y + 10, w - 50, h - 30), 2), True)
size = box()[2:]
move("move", begin=True, corner="br"); move(x=-W, y=-H); move(end=True)
small = box()
check("not too small", small[2] >= 100 and near(small[:2], (x + 20, y + 10), 2), True)
move("move", begin=True, corner="br"); move(x=size[0] - small[2], y=size[1] - small[3]); move(end=True)

wide = W > H
first, other = ("left", "right") if wide else ("top", "bottom")
i = 2 if wide else 3
move("move", begin=True); drag(.01, .3)
check("the outline shows where", p.read("snap")["to"], first)
m = move("snapped", end=True)
check("snapped", (m["n"], m["to"], m["taken"]), (a, first, False))
half = box()
check("to a half", near((half[0], half[1], half[i]), (0, 0, (W if wide else H) // 2), 40), True)
move("move", begin=True); move(drop=True)
move(fill=b); time.sleep(1)
f = frame()
check("another into the rest, a pair", (f["n"], f.get("dock"), f.get("pair")), (b, other, True))
rest = box()
check("without a gap", near((half[i - 2] + half[i],), (rest[i - 2],), 1), True)
move("move", begin=True, edge=True); move(x=W // 10 if wide else 0, y=0 if wide else H // 10); move(end=True)
now = box(), box(a)
check("the edge between them", now[0][i] < rest[i] - 40 and now[1][i] > half[i] + 40, True)
check("still without a gap", near((now[1][i - 2] + now[1][i],), (now[0][i - 2],), 1), True)
move("move", begin=True); drag(.5, .6); move(end=True)
check("pulled out it has its size again", near(box()[2:], size, 4), True)
move("move", begin=True); drag(.5, .005)
check("the top is full screen", p.read("snap")["to"], "full")
move(end=True); time.sleep(.5)
check("and it is", frame()["n"], 0)
check("full: a finger can't move it", move("move", begin=True)["ok"], False)
check("unless it may shrink", move("move", begin=True, shrink=True)["ok"], True)
move(end=True)
check("then it is free", frame()["n"], a)
m = move("snapped", snap=True); move(end=True)
check("the front one to a half", (m["n"], m["to"]), (a, first))
p.send(cmd="close", n=b); p.read("windows"); time.sleep(1)

r = Phone(remote=True)
check("a remote", ("remote" in r.last["hello"]["features"], r.read("locked")["locked"]), (True, len(sys.argv) > 1))  # Wine's desktop has another name
x, y, w, h = box(a)


def title():
    """With the pointer on a title bar, a double click makes the window big or not."""
    for _ in range(2):
        r.send(cmd="input", k="click", b=0)
    time.sleep(1)
    return p.last["front-frame"]["n"] if p.windows() else None


r.send(cmd="input", k="move", x=-20000, y=-20000); time.sleep(.3)
r.send(cmd="input", k="move", x=(x + w / 2) / K if (K := p.last["front-frame"]["at"][2] * W / p.last["front-frame"]["size"][0]) else 0, y=(y + 14) / K)
time.sleep(.3)
check("pointer and clicks: a double click on the title", title(), 0)
r.send(cmd="input", k="move", x=0, y=0)
another()
c = p.windows()[0]["n"]
check("another window in front", c not in (a, b), True)
r.send(cmd="input", k="key", key="`", held=["cmd"]); time.sleep(1)
check("the next window of the app", p.windows()[0]["n"], a)
r.send(cmd="input", k="key", key="VK_F4", held=["alt"]); time.sleep(1.5)
check("Alt+F4 closes it", [w["n"] for w in p.windows() if w["app"] == notepad], [c])

print("FAILED: " + ", ".join(failed) if failed else "ALL OK")
sys.exit(bool(failed))
