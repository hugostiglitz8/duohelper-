"""What the tests in here share: they talk to duohelper.exe as the phone does."""
import json, pathlib, socket, subprocess, sys, time

here = pathlib.Path(__file__).parent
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


def done():
    print("FAILED: " + ", ".join(failed) if failed else "ALL OK")
    sys.exit(bool(failed))


def shot(name):
    subprocess.run(["powershell", "-NoProfile", "-Command", f"""
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
$b=[Windows.Forms.SystemInformation]::VirtualScreen
$i=New-Object Drawing.Bitmap $b.Width,$b.Height
[Drawing.Graphics]::FromImage($i).CopyFromScreen($b.Location,[Drawing.Point]::Empty,$b.Size)
$i.Save('{here / (name + ".png")}')"""])
