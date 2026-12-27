"""Typing from the phone: its text editor, the space bar cursor, Enter and Escape,
in Notepad, in a page in Edge, and in a console. On a real Windows desktop."""
import ctypes, json, os, pathlib, subprocess, time

from phone import Phone, check, done, shot

u = ctypes.windll.user32
here = pathlib.Path(__file__).parent
p = Phone()
r = Phone(remote=True)


def key(k, *held):
    r.send(cmd="input", k="key", key=k, held=list(held)); time.sleep(.4)


def edit(text, at, **k):
    m = p.ask("text")
    s = time.time()
    a = p.ask("text-put", id=m["id"], text=text, at=at, **k)
    print(f"   {time.time() - s:.2f} s", {k: v for k, v in m.items() if k != "text"})
    time.sleep(.3)
    return m, a.get("why", a["ok"])


def clip(text=None):
    if text is None:
        return subprocess.run(["powershell", "-NoProfile", "-Command", "Get-Clipboard"], capture_output=True, text=True).stdout.strip()
    subprocess.run(["powershell", "-NoProfile", "-Command", f"Set-Clipboard '{text}'"])


print("features", p.last["hello"]["features"])
clip("mine")
TWO = "Hello from the phone\nsecond 👍🏿 line"
note = subprocess.Popen(["notepad.exe"])
p.app("notepad", front=True); time.sleep(2)
check("Notepad: it goes in", edit(TWO, 5)[1], True)
m = p.ask("text")
check("and is there, with the cursor", (m.get("text", "").rstrip("\n"), m.get("sel")), (TWO, [5, 5]))
p.send(cmd="arrows", x=2, y=0, held=[]); p.send(cmd="arrows", x=-3, y=0, held=["shift"]); time.sleep(.5)
check("arrow keys", p.ask("text").get("sel"), [4, 7])
a = p.ask("caret").get("at")
print("caret", a)
check("where the cursor is", bool(a and 0 < a[0] < 1 and 0 < a[1] < 1), True)
check("only what changed", edit(TWO.replace("the", "my"), 0)[1], True)
check("Enter doesn't end it here", (p.ask("enter")["done"], p.ask("escape")["done"]), (False, False))
shot("typing-notepad")
edit("", 0)
check("empty: Escape does", p.ask("escape")["done"], True)
time.sleep(1.6)
check("the clipboard has what it had", clip(), "mine")

edge = r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"
subprocess.Popen([edge, "--no-first-run", "--disable-features=msImplicitSignin", f"--user-data-dir={os.environ['TEMP']}\\edge-typing",
                  "--app=" + (here / "typing.html").as_uri(), "--window-position=0,0", "--window-size=900,700"])
p.app("msedge", front=True); time.sleep(5)


def page():
    title = ctypes.create_unicode_buffer(400)
    u.GetWindowTextW(u.GetForegroundWindow(), title, 400)
    print("  ", title.value)
    return json.loads(title.value.split(" ", 1)[1])


p.ask("text"); time.sleep(2)  # wakes it
m, ok = edit("one line ö", 3)
check("a page's line: empty, one line", (m.get("text"), m.get("line"), ok), ("", True, True))
check("it is there", page()[0], "one line ö")
m = p.ask("text")
check("with the cursor", (m.get("text"), m.get("sel")), ("one line ö", [3, 3]))
check("Enter ends it", p.ask("enter")["done"], True)
m, ok = edit("sent", 4, enter=True); time.sleep(1)
check("with Enter", (ok, page()[0], page()[4]), (True, "sent", 1))
print("caret", p.ask("caret"))
key("VK_TAB")
m, ok = edit(TWO, 5)
check("a page's text: not a line", (m.get("text"), m.get("line"), ok), ("", None, True))
check("it is there", page()[1], TWO)
m, ok = edit(TWO.replace("the", "my"), 0)
check("only what changed", (m.get("text"), m.get("sel"), ok, page()[1]), (TWO, [5, 5], True, TWO.replace("the", "my")))
check("Enter doesn't end it", p.ask("enter")["done"], False)
key("VK_TAB")
m, ok = edit("secret!", 0)
check("a password: never read", (m.get("secret"), "text" in m, ok, page()[2]), (True, False, True, 7))
key("VK_TAB")
m, ok = edit("Rich\ntext", 2)
check("a page's rich text", (ok, page()[3].replace("\n\n", "\n")), (True, "Rich\ntext"))
print(p.ask("text"))
shot("typing-edge")

subprocess.Popen(["cmd.exe", "/k", "cd /d %TEMP%"], creationflags=subprocess.CREATE_NEW_CONSOLE); time.sleep(4)
made = pathlib.Path(os.environ["TEMP"]) / "typed.txt"
made.unlink(missing_ok=True)
m, why = edit("echo done > typed.txt", 0, enter=True)
check("a console: at the cursor, and Enter waits for a yes", (m.get("blind"), why), (True, "enter"))
print(p.ask("text-put", id=m["id"], text="echo done > typed.txt", enter=True, over=True)); time.sleep(1)
check("it ran", made.exists(), True)
shot("typing-console")
time.sleep(1.6)
check("the clipboard has what it had", clip(), "mine")
for n in ("notepad.exe", "msedge.exe", "cmd.exe"):
    subprocess.run(["taskkill", "/f", "/im", n], capture_output=True)
done()
