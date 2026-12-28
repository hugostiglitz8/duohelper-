#!/bin/bash
# Puts DuoDesk into your own folders, or updates it there. No password needed,
# nothing else on the computer changes, and RustDesk stays as it is.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
data="${XDG_DATA_HOME:-$HOME/.local/share}"
app="$data/duodesk"

[[ $EUID -ne 0 ]] || { echo "Run this as yourself, without sudo." >&2; exit 1; }
[[ "$(uname -m)" == x86_64 ]] || { echo "This DuoDesk is for PCs (x86-64), not $(uname -m)." >&2; exit 1; }

missing="$(LD_LIBRARY_PATH="$here/app/lib" ldd "$here/app/duodesk" "$here"/app/lib/*.so 2>&1 | grep -E 'not found' | sort -u || true)"
# Only looked for while it runs.
ldconfig -p | grep -q 'libEGL\.so\.1 .*x86-64' || missing="$missing libEGL.so.1"
if [[ -n "$missing" ]]; then
  echo "This computer lacks something DuoDesk needs, so nothing was installed:" >&2
  echo "$missing" >&2
  exit 1
fi
if pgrep -u "$EUID" -x duodesk >/dev/null; then
  echo "DuoDesk is open. Close it first, then run this again." >&2
  exit 1
fi

mkdir -p "$data/applications" "$data/icons/hicolor/256x256/apps"
rm -rf "$app.new"
cp -a "$here/app" "$app.new"
cp "$here/version.txt" "$here/uninstall.sh" "$app.new/"
rm -rf "$app"
mv "$app.new" "$app"
cp "$here/duodesk.png" "$data/icons/hicolor/256x256/apps/duodesk.png"
sed "s|@APP@|$app|" "$here/duodesk.desktop" > "$data/applications/duodesk.desktop"
update-desktop-database "$data/applications" 2>/dev/null || true
echo "DuoDesk is installed. Look for it among your apps, or start $app/duodesk"
echo "To remove it: $app/uninstall.sh"
