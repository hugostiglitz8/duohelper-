"""Windows that don't fit the folded phone, the icons by the clock, and a menu in a
menu. On a real Windows desktop."""
import base64, ctypes, os, pathlib, subprocess, sys, time, winreg

from phone import Phone, check, done, shot

here = pathlib.Path(__file__).parent
u = ctypes.windll.user32
u.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))
log = pathlib.Path(os.environ["TEMP"], "mixer.txt")


def titles(m, key="items"):
    return {i["t"]: i for i in m.get(key) or [] if "t" in i}


def front():
    b = ctypes.create_unicode_buffer(100)
    u.GetClassNameW(ctypes.c_void_p(u.GetForegroundWindow()), b, 100)
    return b.value


def told():
    return log.read_text() if log.exists() else ""


def look(name):
    """A small one for the log: the files can't be fetched from everywhere."""
    shot(name)
    subprocess.run(["powershell", "-NoProfile", "-Command", f"""
Add-Type -AssemblyName System.Drawing
$i=[Drawing.Image]::FromFile('{here / (name + ".png")}'); $w=[Math]::Min(900,$i.Width); $s=New-Object Drawing.Bitmap $i,$w,([int]($i.Height*$w/$i.Width))
$c=[Drawing.Imaging.ImageCodecInfo]::GetImageEncoders()|?{{$_.MimeType -eq 'image/jpeg'}}; $p=New-Object Drawing.Imaging.EncoderParameters 1
$p.Param[0]=New-Object Drawing.Imaging.EncoderParameter ([Drawing.Imaging.Encoder]::Quality),([long]55); $s.Save('{here / (name + ".jpg")}',$c,$p)"""])
    print(f"PICTURE {name} " + base64.b64encode((here / (name + ".jpg")).read_bytes()).decode(), flush=True)


tray = subprocess.Popen([sys.executable, str(here / "mixer.py"), "tray", str(log)])
time.sleep(3)
p = Phone()
p.send(cmd="posture", open=False)
features = p.last["hello"]["features"]
check("it can", ("pan" in features, "tray" in features), (True, True))

THEME = r"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"
for dark in (True, False):
    with winreg.CreateKey(winreg.HKEY_CURRENT_USER, THEME) as k:
        winreg.SetValueEx(k, "SystemUsesLightTheme", 0, winreg.REG_DWORD, int(not dark))
    p.last.pop("look", None)
    time.sleep(1.5); p.windows()
    print("  ", p.last.get("look"))
check("dark or light, as the taskbar", p.last.get("look"), {"type": "look", "dark": False})


def icons():
    log.write_text("")
    pad = subprocess.Popen("notepad.exe")  # what was open before may be hidden, or a dialog
    time.sleep(2)
    was = front()
    for _ in range(4):
        s = time.time(); m = p.ask("extras")
        print(f"   {time.time() - s:.2f} s")
    print("  ", [(i["name"], i["app"], len(i["png"])) for i in m["items"]])
    mixer = next((i for i in m["items"] if i["name"].startswith("Test mixer")), None)
    check("the icons by the clock, with a picture", bool(mixer and len(mixer["png"]) > 200), True)
    check("and Windows' own", any(i["name"].startswith("Volume") for i in m["items"]), True)
    sound = next((i for i in m["items"] if i["name"] == "Volume"), None)
    if sound:
        check("a tap on Windows' own", p.ask("extra", app=sound["app"], n=0)["ok"], True); time.sleep(1)
        look("fits-tray-volume"); print("   in front:", front())
        u.keybd_event(27, 0, 0, 0); u.keybd_event(27, 0, 2, 0); time.sleep(1)
        print("   then:", front())
    if mixer:
        s = time.time(); m = p.ask("extra", app=mixer["app"], n=0); time.sleep(.5)
        print(f"   {time.time() - s:.2f} s", m, told().split("\n"), front(), "was", was)
        check("nothing came, so the window before is in front again", front(), was)
        check("a tap clicks it", (m["ok"], "0x202" in told() or "0x400" in told()), (True, True))
        look("fits-tray-click")
        s = time.time(); m = p.ask("extra", app=mixer["app"], n=0, right=True)
        print(f"   {time.time() - s:.2f} s", m, told().split("\n"))
        look("fits-tray-menu")
        menu = titles(m, "menu")
        check("holding brings its menu", list(menu), ["Show the mixer", "Volume", "Restart"])
        check("and the menu in it", list(titles(menu.get("Volume", {}))), ["Louder", "Quieter"])
        if menu:
            p.send(cmd="extra", app=mixer["app"], n=0, path=[menu["Volume"]["i"], 1], title="Quieter")
            check("choosing there", p.read("pressed")["ok"], True); time.sleep(.6)
            check("did it", told().strip().split("\n")[-1], "picked 12")
            m = p.ask("extra", app=mixer["app"], n=0, right=True)
            p.send(cmd="extra", app=mixer["app"], n=0, close=True); time.sleep(1)
            print("   in front:", front(), "was", was)
            check("never mind", (bool(titles(m, "menu")), told().strip().split("\n")[-1]), (True, "picked 0"))
    pad.terminate()


def too_wide():
    subprocess.Popen(["notepad.exe"]); p.app("notepad", front=True); time.sleep(2)
    wide = subprocess.Popen([sys.executable, str(here / "mixer.py"), "wide"])
    p.app("python", front=True); time.sleep(2); p.windows()
    f = p.last["front-frame"]; print("  ", f)
    check("one that doesn't fit has a frame, with something behind it", (f["n"] > 0, f.get("behind")), (True, True))
    look("fits-wide")
    if f["n"]:
        x, y, w, h = f["at"]
        for to, want in ((-9, min(x, 1 - w)), (9, 0), (-.02, -.02)):
            p.send(cmd="pan", x=to, y=.5); time.sleep(.5); p.windows()
            now = p.last["front-frame"]["at"]
            if w > 1.004:
                check(f"pulled to {to}", (abs(now[0] - want) < .004, now[1] == y, now[2:] == [w, h]), (True, True, True))
            else:
                check("one that fits stays", now, [x, y, w, h])
        # Something that always lies on top, such as an app's overlay.
        over = u.FindWindowW("Notepad", None)
        u.SetWindowPos(ctypes.c_void_p(over), ctypes.c_void_p(-1), 0, 0, 0, 0, 0x13); time.sleep(1); p.windows()
        check("also under one that is always on top", p.last["front-frame"]["n"], f["n"])
        u.SetWindowPos(ctypes.c_void_p(over), ctypes.c_void_p(-2), 0, 0, 0, 0, 0x13)
    wide.kill()
    subprocess.run(["taskkill", "/f", "/im", "notepad.exe"], capture_output=True)


folder = pathlib.Path(os.environ["TEMP"], "openwith"); folder.mkdir(exist_ok=True)
(folder / "a.txt").write_text("x")
r = Phone(remote=True)
WHERE = r"""Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
Add-Type 'using System;using System.Runtime.InteropServices;public class W{[DllImport("user32")]public static extern IntPtr GetForegroundWindow();}'
$A=[Windows.Automation.AutomationElement]
$i=$A::FromHandle([W]::GetForegroundWindow()).FindFirst('Descendants',(New-Object Windows.Automation.PropertyCondition($A::ControlTypeProperty,[Windows.Automation.ControlType]::ListItem)))
$r=$i.Current.BoundingRectangle; "$([int]($r.X+20)) $([int]($r.Y+$r.Height/2))" """
ROW = WHERE.split("$i=")[0] + r"""foreach($t in $A::RootElement.FindAll('Children',[Windows.Automation.Condition]::TrueCondition)){
 foreach($o in $t.FindAll('Descendants',(New-Object Windows.Automation.PropertyCondition($A::NameProperty,'Open with')))){
  $r=$o.Current.BoundingRectangle; if($r.Width -gt 100 -and $r.Width -lt 5000){"$([int]($r.X+$r.Width/2)) $([int]($r.Y+$r.Height/2))"; exit}}}"""



def file_menu(name):
    u.SetCursorPos(int(at[0]), int(at[1])); time.sleep(.2)
    r.send(cmd="input", k="click", b=1)
    s = time.time(); m = p.ask("context"); rows = titles(m)
    print(f"   {name}: {time.time() - s:.2f} s", [(t, bool(i.get("sub"))) for t, i in rows.items()])
    return rows


def inside(rows, name):
    s = time.time(); inner = p.ask("context", path=[rows[name]["i"]])
    print(f"   {time.time() - s:.2f} s", name, list(titles(inner)))
    check(f"{name}: the menu inside it", inner["ok"], True)
    return list(titles(inner))


def menu_in_a_menu():
    global at
    subprocess.Popen(["explorer.exe", "/select,", str(folder / "a.txt")]); p.app("explorer", front=True); time.sleep(5)
    at = subprocess.run(["powershell", "-NoProfile", "-Command", WHERE], capture_output=True, text=True).stdout.split()
    print("  ", at)
    rows = file_menu("one after the other")
    first = inside(rows, "Open with")
    check("the next one is another", inside(rows, "Compress to...") != first, True)
    check("and back", inside(rows, "Open with"), first)
    check("and once more", inside(rows, "Open with"), first)
    p.send(cmd="context", close=True); time.sleep(1.2)
    rows = file_menu("the pointer rests on the row")
    spot = subprocess.run(["powershell", "-NoProfile", "-Command", ROW], capture_output=True, text=True); print("  ", spot.stdout, spot.stderr[:300])
    if spot.stdout.split():
        x, y = map(int, spot.stdout.split())
        r.send(cmd="input", k="move", x=-9000, y=-9000); time.sleep(.2)
        for d in (4, 2, 0):
            u.SetCursorPos(x + d, y); time.sleep(.1)
        u.mouse_event(1, 1, 0, 0, 0); time.sleep(1.5)
        look("fits-hover")
        check("it opened by itself", inside(rows, "Open with"), first)
    p.send(cmd="context", close=True); time.sleep(1.2)
    check("closed again", p.ask("context")["ok"], False)
    p.send(cmd="close"); time.sleep(1)


icons(); too_wide(); menu_in_a_menu()
if "fit" in features:
    print("--- on the folded phone's screen, the taskbar hidden", flush=True)
    p.ask("dock", hidden=True, **{"while": True})
    print("  ", p.ask("fit", w=698, h=1016)); time.sleep(4)
    icons(); too_wide(); menu_in_a_menu()
tray.kill()
print(pathlib.Path(os.environ["LOCALAPPDATA"], "DuoHelper.log").read_text(errors="replace")[-2500:])
p.s.shutdown(2); p.s.close(); r.s.shutdown(2); r.s.close(); time.sleep(26)
done()
