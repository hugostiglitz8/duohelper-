"""The phone's dock against the real taskbar, and the toolbars of the Notepad,
Edge and the File Explorer. On a real Windows desktop."""
import os, pathlib, subprocess, time

from phone import Phone, check, done, shot

here = pathlib.Path(__file__).parent
p = Phone()

# What the taskbar itself shows, by the names of its buttons.
REAL = """
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
$A=[Windows.Automation.AutomationElement]
$w=$A::RootElement.FindFirst('Children',(New-Object Windows.Automation.PropertyCondition($A::ClassNameProperty,'Shell_TrayWnd')))
$w.FindAll('Descendants',(New-Object Windows.Automation.PropertyCondition($A::ClassNameProperty,'Taskbar.TaskListButtonAutomationPeer'))) | % { $_.Current.Name }"""


def real():
    out = subprocess.run(["powershell", "-NoProfile", "-Command", REAL], capture_output=True, text=True).stdout
    return [l.split(" - ")[0].removesuffix(" pinned") for l in out.splitlines() if l.strip()]


def dock():
    p.windows()  # past what came by itself
    return p.ask("pinned")["apps"]


def same(what):
    """The two may take a moment to follow."""
    end = time.time() + 12
    while True:
        ours, theirs = [a["name"] for a in dock()], real()
        if len(ours) == len(theirs) and all(a in b or b in a for a, b in zip(ours, theirs)) or time.time() > end:
            break
        time.sleep(.5)
    check(what, ours, theirs if len(ours) != len(theirs) or not all(a in b or b in a for a, b in zip(ours, theirs)) else ours)


def ids(m):
    return [a["id"].lower() for a in m["apps"]]


subprocess.run(["taskkill", "/f", "/im", "notepad.exe"], capture_output=True)
# Its welcome on a new computer isn't a window like others.
subprocess.run(["reg", "add", r"HKLM\SOFTWARE\Policies\Microsoft\Edge", "/v", "HideFirstRunExperience", "/t", "REG_DWORD", "/d", "1", "/f"], capture_output=True)
p.send(cmd="posture", open=True)
first = dock()
print("  ", first)
same("the dock is the taskbar")
check("the pinned ones have icons", "pinned-icon" in p.last, True)
subprocess.Popen(["notepad.exe"])
s = time.time()
while not any("notepad" in i for i in ids(p.read("pinned"))):
    pass
print(f"   {time.time() - s:.2f} s")
check("a new app comes at the end by itself", "notepad" in ids(p.last["pinned"])[-1], True)
same("as in the taskbar")
shot("taskbar")

edge = next((a for a in p.last["pinned"]["apps"] if "edge" in a["name"].lower()), None)
check("Edge is pinned", bool(edge and edge["id"].endswith(".lnk")), True)
if edge:
    p.send(cmd="open", id=edge["id"])
    try:
        app = p.app("msedge", front=True)
    except TimeoutError:
        app = {"id": ""}
        print("   it didn't:", p.last["apps"], flush=True)
        subprocess.run(["powershell", "-NoProfile", "-Command",
                        "Get-Process msedge -ErrorAction SilentlyContinue | ft Id,StartTime,MainWindowTitle; Get-Content $env:LOCALAPPDATA\\DuoHelper.log -Tail 20"])
        shot("taskbar-edge")
        p = Phone()
        p.send(cmd="posture", open=True)
    place = [a["name"] for a in dock()].index(edge["name"])
    check("it opens from there, and stays in its place", p.last["pinned"]["apps"][place]["id"], app["id"])
    same("as in the taskbar")
    time.sleep(4)
    subprocess.run(["taskkill", "/f", "/im", "msedge.exe"], capture_output=True)
subprocess.run(["taskkill", "/f", "/im", "notepad.exe"], capture_output=True)
time.sleep(1.5)
check("closed, it goes", any("notepad" in a["id"].lower() for a in dock()), False)
if edge:
    check("a pinned one stays", edge["id"].lower() in ids(p.last["pinned"]), True)


def toolbar(what):
    """Where it is, in points of its window, and its controls."""
    p.windows()
    n = p.last["front-windows"]["front"]
    end = time.time() + 12
    at = p.last.get("toolbar-at", {})  # sent once, maybe before that answer
    while time.time() < end and (at.get("n") != n or not at.get("at")):
        at = p.read("toolbar-at")
    time.sleep(3); p.ask("toolbar"); at = p.last["toolbar-at"]
    t = p.last["toolbar"]
    print("  ", what, at)
    for i in t["items"]:
        print("    ", i["k"], repr(i["t"]), [round(v, 3) for v in i["at"]], *[k for k in ("sel", "click") if i.get(k)])
    return at, t


p.send(cmd="toolbar", watch=True)
subprocess.Popen(["notepad.exe"]); p.app("notepad", front=True); time.sleep(2)
at, t = toolbar("Notepad")
check("the Notepad: its menus", [i["t"] for i in t["items"]][:2], ["File", "Edit"])
subprocess.run(["taskkill", "/f", "/im", "notepad.exe"], capture_output=True); time.sleep(1)

exe = r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"
subprocess.Popen([exe, "--no-first-run", "--disable-features=msImplicitSignin", f"--user-data-dir={os.environ['TEMP']}\\edge-toolbar",
                  (here / "typing.html").as_uri()])
p.app("msedge", front=True); time.sleep(6)
at, t = toolbar("Edge")
names = [i["t"] for i in t["items"]]
check("Edge: from the tabs to the address", any("Refresh" in n for n in names) and any(i["k"] == "field" for i in t["items"]), True)
check("nothing of the page", any("some words" in n or "Type" in n for n in names), False)
check("enough buttons", at.get("count", 0) >= 5, True)
shot("toolbar-edge")
more = next((i for i in t["items"] if "Settings" in i["t"]), None)
check("its menu button", bool(more and more["k"] == "menu" and not more.get("click")), True)
if more:
    p.send(cmd="toolbar", id=t["id"], i=more["i"], title=more["t"])
    m = p.ask("context")
    check("pressed", p.last.get("toolbar-press", {}).get("ok", p.last.get("toolbar-press") or p.read("toolbar-press")["ok"]), True)
    check("its menu comes as a list", m["ok"], True)
    print("  ", [i.get("t") for i in m["items"]][:12])
    p.send(cmd="context", close=True); time.sleep(1)
subprocess.run(["taskkill", "/f", "/im", "msedge.exe"], capture_output=True)

subprocess.Popen(["explorer.exe", r"C:\Windows"]); p.app("explorer", front=True); time.sleep(4)
at, t = toolbar("File Explorer")
check("the File Explorer has one", at.get("count", 0) >= 5, True)
check("without its list", any(i["t"] in ("Name", "System32") for i in t["items"]), False)
shot("toolbar-explorer")
path = [i for i in t["items"] if i["t"] in ("Windows (C:)", "Windows") and i["k"] != "toggle"]
check("a folder of its address is clicked", [bool(i.get("click")) for i in path], [True, True])
p.send(cmd="close", n=at["n"]); time.sleep(1)
done()
