"""Menus as lists: a right click's and the app's own, in Notepad, Edge and the
File Explorer. On a real Windows desktop."""
import os, pathlib, subprocess, time

from phone import Phone, check, done, shot

here = pathlib.Path(__file__).parent
p = Phone()
r = Phone(remote=True)


def titles(m):
    return {i["t"]: i for i in m.get("items", []) if "t" in i}


def middle(x=.5, y=.5):
    """The pointer into the front window."""
    time.sleep(1); p.windows()
    f = p.last["front-frame"]
    if not f["n"]:
        return print("no frame", f)
    w, h = f["size"][0] / f["at"][2], f["size"][1] / f["at"][3]
    r.send(cmd="input", k="move", x=-20000, y=-20000); time.sleep(.2)
    r.send(cmd="input", k="move", x=(f["at"][0] + f["at"][2] * x) * w, y=(f["at"][1] + f["at"][3] * y) * h); time.sleep(.2)


def right_click():
    r.send(cmd="input", k="click", b=1)
    s = time.time()
    m = p.ask("context")
    print(f"   {time.time() - s:.2f} s", list(titles(m).values()))
    return titles(m)


def menu(*path, **k):
    s = time.time()
    m = p.ask("menu", path=list(path), **k)
    print(f"   {time.time() - s:.2f} s", m.get("app"), list(titles(m).values()))
    return m


p.send(cmd="posture", open=True)
subprocess.Popen(["notepad.exe"])
p.app("notepad", front=True); time.sleep(2)
middle(); r.send(cmd="input", k="click", b=0); time.sleep(.3)
r.send(cmd="input", k="text", text="some words"); time.sleep(.5)
m = right_click()
check("a right click's menu", "Select All" in m or "Select all" in m, True)
shot("menu-notepad")
all_ = next((t for t in m if t.lower() == "select all"), None)
if all_:
    p.send(cmd="context", path=[m[all_]["i"]], title=all_)
    check("choosing one", p.read("pressed")["ok"], True); time.sleep(.6)
    check("it did it", p.ask("text").get("sel"), [0, 10])
right_click()
p.send(cmd="context", path=[0], title="Something else")
check("never another one", p.read("pressed")["ok"], False); time.sleep(.6)
check("no menu, no list", p.ask("context")["ok"], False)
m = menu(); own = titles(m); pid = m["pid"]
check("the app's menus", "File" in own and "Edit" in own, True)
check("what any window can do", "Minimize" in titles(menu(0, pid=pid)), True)
file = titles(menu(own["File"]["i"], pid=pid))
check("one of its own", any(t.startswith("Save") for t in file) and any(i.get("key") for i in file.values()), True)
time.sleep(.5)
check("which is closed again", p.ask("context")["ok"], False)
if "Format" in own:
    wrap = lambda: titles(menu(own["Format"]["i"], pid=pid))["Word Wrap"]
    was = wrap()
    p.send(cmd="press", path=[own["Format"]["i"], was["i"]], title="Word Wrap", pid=pid)
    check("pressing one", p.read("pressed")["ok"], True); time.sleep(.6)
    check("it did it", bool(wrap().get("mark")), not was.get("mark"))
subprocess.run(["taskkill", "/f", "/im", "notepad.exe"], capture_output=True)

edge = r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"
subprocess.Popen([edge, "--no-first-run", "--disable-features=msImplicitSignin", f"--user-data-dir={os.environ['TEMP']}\\edge-menus",
                  (here / "typing.html").as_uri()])
p.app("msedge", front=True); time.sleep(6)
menu(); time.sleep(1)
middle(.6, .8)
m = right_click()
check("Edge: a right click's menu", any(t.startswith("Print") or "Refresh" in t for t in m), True)
shot("menu-edge")
p.send(cmd="context", close=True); time.sleep(.8)
check("closed", p.ask("context")["ok"], False)
m = menu(); own = titles(m)
more = next((i for t, i in own.items() if "Settings" in t), None)
check("Edge's own menu", bool(more), True)
if not more:
    subprocess.run(["powershell", "-NoProfile", "-Command", """
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
$A=[Windows.Automation.AutomationElement]
$w=$A::RootElement.FindFirst('Children',(New-Object Windows.Automation.PropertyCondition($A::ClassNameProperty,'Chrome_WidgetWin_1')))
$c=New-Object Windows.Automation.OrCondition(@('Button','MenuItem','SplitButton' | % { New-Object Windows.Automation.PropertyCondition($A::ControlTypeProperty,[Windows.Automation.ControlType]::$_) }))
$w.FindAll('Descendants',$c) | % { $_.Current.ControlType.ProgrammaticName+' | '+$_.Current.Name+' | '+$_.Current.IsOffscreen+' | '+(($_.GetSupportedPatterns() | % ProgrammaticName) -join ',') }"""])
if more:
    inner = titles(menu(more["i"], pid=m["pid"]))
    check("and what is in it", any("window" in t for t in inner), True)
    time.sleep(.6); shot("menu-edge-after")
subprocess.run(["taskkill", "/f", "/im", "msedge.exe"], capture_output=True)

subprocess.Popen(["explorer.exe", r"C:\Windows"]); p.app("explorer", front=True); time.sleep(4)
middle(.6, .5)
m = right_click()
shot("menu-explorer")
check("the File Explorer: a right click's menu", any(t in m for t in ("View", "Open", "Properties")), True)
sub = next((i for i in m.values() if i.get("sub")), None)
if sub:
    s = time.time(); inner = p.ask("context", path=[sub["i"]])
    print(f"   {time.time() - s:.2f} s", sub["t"], list(titles(inner)))
    check("and the one inside it", inner["ok"], True)
    shot("menu-explorer-inside")
p.send(cmd="context", close=True); time.sleep(.8)
check("closed again", p.ask("context")["ok"], False)
menu()
p.send(cmd="close"); time.sleep(1)
done()
