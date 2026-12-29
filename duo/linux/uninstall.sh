#!/bin/bash
# Removes what install.sh put there: the app and the helper. RustDesk stays, and so
# do DuoDesk's settings in ~/.config/duodesk.
set -euo pipefail
data="${XDG_DATA_HOME:-$HOME/.local/share}"
if pgrep -u "$EUID" -x duodesk >/dev/null; then
  echo "DuoDesk is open. Close it first, then run this again." >&2
  exit 1
fi
if [[ -x "$HOME/.local/bin/duohelper" && -x "$data/duodesk/helper/install.sh" ]]; then
  "$data/duodesk/helper/install.sh" --uninstall
fi
rm -rf "$data/duodesk"
rm -f "$data/applications/duodesk.desktop" "$data/icons/hicolor/256x256/apps/duodesk.png"
update-desktop-database "$data/applications" 2>/dev/null || true
echo "DuoDesk is removed."
