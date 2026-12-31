#!/usr/bin/env bash
# Installs RustDesk and DuoHelper on Ubuntu (or another Debian-based Linux with GNOME).
#
#   ./install.sh                 RustDesk version we tested with
#   ./install.sh --latest        newest RustDesk
#   ./install.sh --skip-rustdesk leave RustDesk alone
#   ./install.sh --uninstall     remove DuoHelper (not RustDesk)
#
# Run it as your normal user; it asks for your password only to install RustDesk.
# Safe to run again: it updates what is there, and never downgrades RustDesk.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
ext=duohelper@hugostiglitz8.github.io
extdir=$HOME/.local/share/gnome-shell/extensions
bin=$HOME/.local/bin/duohelper
unit=$HOME/.config/systemd/user/duohelper.service

say() { printf '\n== %s\n' "$1"; }
die() { printf "\nIt didn't work: %s\n" "$1" >&2; exit 1; }

[ "$(id -u)" != 0 ] || die "run this as your normal user, without sudo."

# enable or disable our extension, also before GNOME has seen it
set_extension() {
  python3 - "$1" "$ext" <<'PY'
import ast, subprocess, sys
on, ext = sys.argv[1] == "on", sys.argv[2]
key = ["org.gnome.shell", "enabled-extensions"]
now = subprocess.check_output(["gsettings", "get", *key], text=True).strip().removeprefix("@as ")
new = [e for e in ast.literal_eval(now) if e != ext] + ([ext] if on else [])
subprocess.check_call(["gsettings", "set", *key, str(new)])
PY
}

install_rustdesk() {
  local release tag have url digest deb
  if [ "$latest" = 1 ]; then
    release=$(wget -qO- https://api.github.com/repos/rustdesk/rustdesk/releases/latest) ||
      die "GitHub didn't say what the newest RustDesk is. Try again in an hour, or without --latest."
    read -r tag url digest < <(python3 -c '
import json, sys
r = json.load(sys.stdin)
name = "rustdesk-%s-x86_64.deb" % r["tag_name"]
a = next(a for a in r["assets"] if a["name"] == name)
print(r["tag_name"], a["browser_download_url"], a.get("digest") or "none")' <<<"$release") || die "RustDesk has no .deb for this version."
  else
    read -r tag <"$here/rustdesk-tested.txt"
    digest=$(sed -n 's/ .*\.deb$//p' "$here/rustdesk-tested.txt")
    url=https://github.com/rustdesk/rustdesk/releases/download/$tag/rustdesk-$tag-x86_64.deb
  fi
  have=$(dpkg-query -W -f='${Version}' rustdesk 2>/dev/null || true)
  if [ -n "$have" ] && dpkg --compare-versions "$have" ge "$tag"; then
    echo "RustDesk $have is already installed."
    return
  fi
  tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT; chmod 755 "$tmp"
  deb=$tmp/rustdesk.deb
  wget -q --show-progress -O "$deb" "$url" || die "couldn't download RustDesk. Is the internet working?"
  [ "$digest" != none ] || die "GitHub has no checksum for RustDesk $tag. Try without --latest."
  echo "${digest#sha256:}  $deb" | sha256sum -c --quiet || die "the RustDesk download is damaged. Try again."
  sudo apt-get install -y "$deb"
}

latest=0 rustdesk=1
for a in "$@"; do
  case $a in
    --latest) latest=1 ;;
    --skip-rustdesk) rustdesk=0 ;;
    --uninstall)
      systemctl --user disable --now duohelper 2>/dev/null || true
      [ ! -x "$bin" ] || "$bin" --restore || true
      set_extension off || true
      rm -rf "$bin" "$unit" "${extdir:?}/$ext"
      echo "DuoHelper is removed. RustDesk is still installed."
      exit ;;
    *) sed -n '2,11s/^# \{0,1\}//p' "$0"; exit 1 ;;
  esac
done

[ "$(uname -m)" = x86_64 ] || die "this package is for 64-bit Intel and AMD computers."
if [ "$rustdesk" = 1 ]; then
  command -v apt-get >/dev/null || die "this installs RustDesk with apt. Install RustDesk yourself, then use --skip-rustdesk."
  say RustDesk
  install_rustdesk
fi

say DuoHelper
systemctl --user stop duohelper 2>/dev/null || true
install -Dm755 "$here/duohelper" "$bin"
# GNOME reads an extension only once per login, so an update needs that too.
same=1; diff -rq "$here/$ext" "$extdir/$ext" >/dev/null 2>&1 || same=0
mkdir -p "$extdir"
rm -rf "${extdir:?}/$ext"
cp -r "$here/$ext" "$extdir/"
set_extension on
# Lets apps say which control has the focus. Apps notice when they next start.
gsettings set org.gnome.desktop.interface toolkit-accessibility true
install -Dm644 "$here/duohelper.service" "$unit"
systemctl --user daemon-reload
systemctl --user enable duohelper
systemctl --user restart duohelper

say "What works right now"
"$bin" --check
if [ "$same" = 0 ] || ! gnome-extensions info "$ext" 2>/dev/null | grep -qE 'State: (ACTIVE|ENABLED)'; then
  printf '\nLog out and in once, so GNOME loads the extension. Then connect from DuoDesk on your phone.\n'
fi
