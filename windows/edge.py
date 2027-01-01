"""The hidden taskbar comes when the pointer goes to the lower edge, as the phone's
Dock button and "Peek at Taskbar" do it, and goes again. On a real Windows desktop."""
import subprocess, sys, time

from phone import Phone, check, done, shot
from bar_state import shows, u, watch


def move(x, y):
    """As RustDesk does it."""
    w, h = u.GetSystemMetrics(0), u.GetSystemMetrics(1)
    u.mouse_event(0x8001, int((x + .5) * 65536 / w), int((y + .5) * 65536 / h), 0, 0)


def size():
    return u.GetSystemMetrics(0), u.GetSystemMetrics(1)


def peek(what, ask=False):
    w, h = size()
    move(w // 2, h // 2); time.sleep(1.5)
    if ask:
        p.ask("dock", peek=True)
    else:
        move(w // 2, h - 1)
    check(f"{what}: it comes", watch("at the edge", 2) > 20, True)
    shot(f"edge-{what.replace(' ', '-')}")
    check(f"{what}: it stays while the pointer is there", watch("resting", 6) > 20, True)
    move(w // 2, h - 20); time.sleep(.5)
    check(f"{what}: and on its icons", watch("on it", 5) > 20, True)
    move(w // 2, h // 2)
    check(f"{what}: it goes", watch("left", 3) <= 4, True)


p = Phone()
p.send(cmd="posture", open=False)
p.ask("dock", hidden=True, **{"while": True})
subprocess.Popen("notepad.exe"); p.app("notepad", front=True); time.sleep(2)
w, h = size(); move(w // 2, h // 2); time.sleep(3)
check("away at first", watch("notepad", 2) <= 4, True)
peek("hidden by Windows")
peek("asked for", True)
# Taken away by us, after something else showed it.
flash = subprocess.Popen([sys.executable, str(__import__("pathlib").Path(__file__).parent / "mixer.py"), "flash"]); time.sleep(4)
n = next(x for x in p.windows() if "notepad" in x["app"].lower())
p.send(cmd="window", n=n["n"]); time.sleep(2)
p.send(cmd="desktop"); time.sleep(3); p.send(cmd="desktop"); time.sleep(3)
print("   taken away:", not u.IsWindowVisible(u.FindWindowW("Shell_TrayWnd", None)))
check("away while one wants attention", watch("flashing", 2) <= 4, True)
peek("hidden by us")
peek("and again")
peek("asked for then", True)
p.ask("dock", hidden=False); time.sleep(2)
flash.kill()
check("back when it is to be there", watch("shown", 2) > 20, True)
subprocess.run(["taskkill", "/f", "/im", "notepad.exe"], capture_output=True)
done()
