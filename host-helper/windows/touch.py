"""The phone's fingers as real ones, in Edge and in the File Explorer.
On a real Windows desktop."""
import ctypes, json, os, pathlib, subprocess, time

from phone import Phone, check, done

u = ctypes.windll.user32
u.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))
p = Phone()
check("it can", "touch" in p.last["hello"]["features"], True)
p.send(cmd="posture", open=True)
clock = time.perf_counter()


def fingers(*at, t=None):
    p.send(cmd="touch", t=round((time.perf_counter() - clock) * 1000 if t is None else t, 1), at=[[i, x, y] for i, (x, y) in enumerate(at)])


def go(start, end, ms, lift=True, every=8):
    """Fingers from there to there, in as many steps as a phone would tell."""
    s, n = time.perf_counter(), max(1, ms // every)
    fingers(*start)
    for k in range(1, n + 1):
        while time.perf_counter() - s < k * every / 1000:
            pass
        fingers(*[(a[0] + (b[0] - a[0]) * k / n, a[1] + (b[1] - a[1]) * k / n) for a, b in zip(start, end)])
    if lift:
        fingers()


page = pathlib.Path(os.environ["TEMP"], "touch.html")
page.write_text("""<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width"><title>t</title>
<body style="height:30000px;margin:0;font:20px sans-serif"><p style="margin:60px">Scroll and pinch here.</p><script>
let log={};const f=e=>{let k=e.type+':'+(e.pointerType||'');log[k]=(log[k]||0)+1};
for(const t of['pointerdown','pointercancel','click','contextmenu','wheel'])addEventListener(t,f,{passive:true});
setInterval(()=>{document.title='t '+JSON.stringify({y:Math.round(scrollY),zoom:+visualViewport.scale.toFixed(2),...log})},50)</script>""", encoding="utf-8")


def now():
    b = ctypes.create_unicode_buffer(600)
    u.GetWindowTextW(u.GetForegroundWindow(), b, 600)
    t = b.value
    return json.JSONDecoder().raw_decode(t[2:])[0] if t.startswith("t {") else {"title": t}


exe = r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"
subprocess.Popen([exe, "--no-first-run", f"--user-data-dir={os.environ['TEMP']}\\edge-fingers", "--window-position=0,0", "--window-size=900,700", page.as_uri()])
p.app("msedge", front=True); time.sleep(6)
print("  ", now())

go([(400, 550)], [(400, 350)], 400, lift=False)
time.sleep(.3)
held = now()
check("the page goes with the finger", 150 <= held["y"] <= 210, True)
time.sleep(1)
check("a finger that rests keeps it", (now()["y"], now().get("contextmenu:touch", 0)), (held["y"], 0))
fingers(); time.sleep(1)
check("no glide after a rest", abs(now()["y"] - held["y"]) < 5, True)
p.send(cmd="touch", stop=True); time.sleep(.6)
check("stopping when nothing glides clicks nothing, and moves next to nothing", (abs(now()["y"] - held["y"]) < 12, now().get("click:touch", 0)), (True, 0))

y = now()["y"]
go([(400, 550)], [(400, 300)], 90); time.sleep(.1)
early = now()["y"]; time.sleep(2)
a = now()
print("   flick", y, early, a)
check("a flick glides on", a["y"] - y > 500 and a["y"] > early, True)

y = a["y"]
s = time.perf_counter() * 1000  # the same flick, but its messages come in heaps
for k in range(12):
    fingers((400, 550 - 250 * k / 11), t=s + k * 8)
    if k % 4 == 3:
        time.sleep(.032)
fingers(t=s + 96); time.sleep(2)
b = now()
print("   in heaps", b["y"] - y, "instead of", a["y"] - held["y"])
check("as far when its messages come in heaps", .5 < (b["y"] - y) / (a["y"] - held["y"]) < 2, True)

go([(400, 550)], [(400, 250)], 60); time.sleep(.15)
p.send(cmd="touch", stop=True); time.sleep(.5)
y = now()["y"]; time.sleep(1)
c = now()
check("a finger stops the glide", abs(c["y"] - y) < 5, True)
check("and clicks nothing", [k for k in c if k.startswith(("click", "contextmenu"))], [])

go([(380, 400), (420, 400)], [(200, 400), (600, 400)], 300); time.sleep(.6)
z = now()
print("   pinched", z)
check("two fingers zoom", z["zoom"] > 2, True)
go([(200, 400), (600, 400)], [(380, 400), (420, 400)], 300); time.sleep(.6)
check("and back", now()["zoom"] < 1.3, True)
check("no wheel in all that", [k for k in now() if k.startswith("wheel")], [])

y = now()["y"]
go([(400, 500)], [(400, 488)], 16, lift=False); p.send(cmd="touch", off=True); time.sleep(.5)
check("taken back after a bit it is no tap", [k for k in now() if k.startswith("click")], [])
fingers((400, 500)); p.send(cmd="touch", off=True); time.sleep(.5)
check("nor at once", now().get("click:touch", 0), 0)
was = now().get("click:touch", 0)
q = Phone()
q.send(cmd="posture", open=True)
q.send(cmd="touch", t=1, at=[[1, 400, 500]]); time.sleep(.2)
q.s.close(); q.f.close(); time.sleep(.8)
check("nor when the phone goes", (now().get("click:touch", 0), now().get("contextmenu:touch", 0)), (was, 0))
r = Phone(remote=True)
u.SetCursorPos(400, 400)
r.send(cmd="input", k="click", b=0); time.sleep(.5)
check("the mouse still clicks", now().get("click:mouse"), 1)
subprocess.run(["taskkill", "/f", "/im", "msedge.exe"], capture_output=True)

p = Phone()
p.send(cmd="posture", open=True)
subprocess.Popen(["explorer.exe", r"C:\Windows\System32"]); p.app("explorer", front=True); time.sleep(4)
TOP = r"""Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
Add-Type 'using System;using System.Runtime.InteropServices;public class W{[DllImport("user32")]public static extern IntPtr GetForegroundWindow();}'
$A=[Windows.Automation.AutomationElement]
$l=$A::FromHandle([W]::GetForegroundWindow()).FindFirst('Descendants',(New-Object Windows.Automation.PropertyCondition($A::ClassNameProperty,'UIItemsView')))
$r=$l.Current.BoundingRectangle
"$($l.GetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern).Current.VerticalScrollPercent) $($r.X) $($r.Y) $($r.Width) $($r.Height)" """


def place():
    out = subprocess.run(["powershell", "-NoProfile", "-Command", TOP], capture_output=True, text=True)
    print("  ", out.stdout.strip(), out.stderr.strip()[:200])
    return [float(v) for v in out.stdout.split()]


at = place()
x, y = at[1] + at[3] * .5, at[2] + at[4] * .8
go([(x, y)], [(x, y - at[4] * .5)], 90); time.sleep(2)
check("the File Explorer's list too", place()[0] > at[0], True)
p.windows()
p.send(cmd="close", n=p.last["front-windows"]["front"]); time.sleep(1)
done()
