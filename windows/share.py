"""Open in DuoDesk: a link and files as the phone sends them. On a real Windows desktop."""
import base64, ctypes, hashlib, http.server, os, pathlib, subprocess, threading, time, winreg

from phone import Phone, check, done, shot

u = ctypes.windll.user32
downloads = pathlib.Path.home() / "Downloads"
PIECE, AHEAD = 48 * 1024, 16  # as in duo_share.dart

with winreg.CreateKey(winreg.HKEY_LOCAL_MACHINE, r"SOFTWARE\Policies\Microsoft\Edge") as k:
    winreg.SetValueEx(k, "HideFirstRunExperience", 0, winreg.REG_DWORD, 1)

asked = []


class Page(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        asked.append(self.path)
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.end_headers()
        self.wfile.write(b"<title>Shared page</title><h1>Shared from the phone</h1>")

    def log_message(self, *a):
        pass


web = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Page)
threading.Thread(target=web.serve_forever, daemon=True).start()


def title():
    b = ctypes.create_unicode_buffer(300)
    u.GetWindowTextW(ctypes.c_void_p(u.GetForegroundWindow()), b, 300)
    return b.value


def until(f, seconds=15):
    end = time.time() + seconds
    while not f() and time.time() < end:
        time.sleep(.2)
    return bool(f())


def give(name, data, n=[0]):
    n[0] += 1
    id, s = f"t{n[0]}", time.time()
    m = p.ask("file", id=id, name=name, size=len(data))
    at = [i for i in range(0, len(data), PIECE)]
    waiting = 0
    for i in at:
        p.send(cmd="file", id=id, at=i, data=base64.b64encode(data[i:i + PIECE]).decode())
        waiting += 1
        if waiting == AHEAD:
            m = p.read("file"); waiting -= 1
            if not m["ok"]:
                return m
    for _ in range(waiting):
        m = p.read("file")
    print(f"   {time.time() - s:.2f} s", m)
    return m


def marked(name):
    try:
        return "ZoneId=3" in open(f"{downloads / name}:Zone.Identifier").read()
    except OSError:
        return False


p = Phone()
features = p.last["hello"]["features"]
check("it can", ("open-url" in features, "take-file" in features), (True, True))
p.send(cmd="posture", open=False)
before = set(os.listdir(downloads)) if downloads.exists() else set()

path = "/a%20b?q=1&x=%C3%BC"
s = time.time()
m = p.ask("open-url", url=f"http://127.0.0.1:{web.server_port}{path}", n=1)
print(f"   {time.time() - s:.2f} s", m)
check("a link", (m["ok"], until(lambda: path in asked)), (True, True))
check("in front", until(lambda: "Shared page" in title()), True)
print("  ", title())
shot("share-link")
for bad in ("file:///C:/Windows/System32/calc.exe", "ms-settings:", r"C:\Windows\System32\calc.exe", "https://a\" --x"):
    check(f"not {bad}", p.ask("open-url", url=bad, n=2)["ok"], False)

text = "From the phone, größer\r\n".encode() * 10
for name in ("Shared note.txt", "50% off & more, größer (1) #2.txt"):
    m = give(name, text)
    check(f"{name}: saved and opened", (m.get("done"), m.get("name"), m.get("opened")), (True, name, True))
    check("in front", until(lambda: name[:-4] in title()), True)
    print("  ", title())
    check("whole, and marked as from elsewhere", ((downloads / name).read_bytes() == text, marked(name)), (True, True))
shot("share-text")
m = give("Shared note.txt", b"another")
check("never over another one", (m["name"], (downloads / "Shared note.txt").read_bytes() == text), ("Shared note (2).txt", True))
time.sleep(2)

pdf = b"%PDF-1.4\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj\n" \
      b"3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 300]>>endobj\ntrailer<</Root 1 0 R>>\n%%EOF"
m = give("Shared paper.pdf", pdf)
check("a PDF", (m["opened"], until(lambda: "Shared paper" in title())), (True, True))
print("  ", title())
shot("share-pdf")

calc = pathlib.Path(os.environ["SystemRoot"], "System32", "where.exe").read_bytes()
for name in ("Setup.exe", "photo.jpg.exe", "x.msi", "x.bat", "x.ps1", "x.lnk", "x.url", "x.reg", "x.hta", "x.chm", "x.vb", "x.wsc", "x.mst",
             "x.msixbundle", "x.iso", "x.library-ms", "x.py", "x.pyw", "x.jnlp"):
    m = give(name, calc)
    print("  ", name, "opened" if m["opened"] else "only saved")
    if name.endswith((".exe", ".msi", ".bat", ".ps1", ".lnk", ".url", ".reg", ".hta", ".chm", ".vb", ".mst")):
        check(f"{name} is only saved, and marked", (m["done"], m["opened"], marked(m["name"])), (True, False, True))
    time.sleep(.5)

# Nothing opens these: Windows asks what should.
for name in ("Something", "Something.xyz1"):
    m = give(name, b"?")
    check(f"{name} is saved", m["done"], True)
    s = time.time(); p.windows()
    check("DuoHelper goes on meanwhile", time.time() - s < 2, True)
    time.sleep(2); print("   in front:", title())
    shot("share-unknown")
    u.keybd_event(27, 0, 0, 0); u.keybd_event(27, 0, 2, 0); time.sleep(1)

big = os.urandom(1 << 20) * 60
m = give("Big.bin.exe", big)
check("60 MB", (m["done"], hashlib.md5((downloads / m["name"]).read_bytes()).digest() == hashlib.md5(big).digest()), (True, True))

p.ask("file", id="gone", name="half.txt", size=100000)
p.send(cmd="file", id="gone", at=0, data=base64.b64encode(b"x" * 1000).decode()); p.read("file")
check("a part while it comes", any(f.endswith(".part") for f in os.listdir(downloads)), True)
p.s.shutdown(2); time.sleep(2)
check("the phone went away: nothing is left of it", [f for f in os.listdir(downloads) if ".part" in f or "half" in f], [])

for f in set(os.listdir(downloads)) - before:
    try:
        (downloads / f).unlink()
    except OSError as e:
        print("  ", e)
subprocess.run(["taskkill", "/f", "/im", "notepad.exe", "/im", "msedge.exe"], capture_output=True)
done()
