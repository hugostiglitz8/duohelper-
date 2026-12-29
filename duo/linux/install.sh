#!/bin/bash
# Installs or updates DuoDesk: the app (connect from this computer) and the helper
# (connect to it, from phone or computer). Run it as yourself, without sudo.
#
#   ./install.sh                    both
#   ./install.sh --app-only         just the app
#   ./install.sh --helper-only      just the helper
#   ./install.sh --update-rustdesk  RustDesk too, to the version we tested with
#
# Everything goes into your own folders. RustDesk, which carries the connection to
# this computer, is only installed if it's missing (that asks for your password)
# and otherwise left as it is.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
data="${XDG_DATA_HOME:-$HOME/.local/share}"
app="$data/duodesk"

with_app=1 with_helper=1 rustdesk=""
for a in "$@"; do
  case "$a" in
    --app-only) with_helper=0 ;;
    --helper-only) with_app=0 ;;
    --update-rustdesk) rustdesk=yes ;;
    *) sed -n '2,12s/^# \{0,1\}//p' "$0"; exit 1 ;;
  esac
done
(( with_app || with_helper )) || { echo "Choose one of --app-only and --helper-only." >&2; exit 1; }
[[ $EUID -ne 0 ]] || { echo "Run this as yourself, without sudo." >&2; exit 1; }
[[ "$(uname -m)" == x86_64 ]] || { echo "This DuoDesk is for PCs (x86-64), not $(uname -m)." >&2; exit 1; }

if (( with_app )); then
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
fi

mkdir -p "$data/applications" "$data/icons/hicolor/256x256/apps"
rm -rf "$app.new"
mkdir "$app.new"
if (( with_app )); then
  cp -a "$here/app/." "$app.new/"
elif [[ -d "$app" ]]; then
  cp -a "$app/." "$app.new/"
fi
cp "$here/version.txt" "$here/uninstall.sh" "$app.new/"
rm -rf "$app.new/helper"
cp -a "$here/helper" "$app.new/helper"  # its installer also uninstalls
rm -rf "$app"
mv "$app.new" "$app"
if (( with_app )); then
  cp "$here/duodesk.png" "$data/icons/hicolor/256x256/apps/duodesk.png"
  sed "s|@APP@|$app|" "$here/duodesk.desktop" > "$data/applications/duodesk.desktop"
  update-desktop-database "$data/applications" 2>/dev/null || true
  echo "The DuoDesk app is installed. Look for it among your apps."
fi

if (( with_helper )); then
  if ! command -v gnome-shell >/dev/null; then
    echo "Connecting TO this computer needs the GNOME desktop, which isn't here, so that part was left out."
  else
    skip=(--skip-rustdesk)
    [[ "$rustdesk" != yes ]] && command -v rustdesk >/dev/null || skip=()
    "$app/helper/install.sh" "${skip[@]}" ||
      { echo "Connecting TO this computer isn't set up: see above. Run this again to retry." >&2; exit 1; }
  fi
fi
echo
echo "Done. To remove DuoDesk: $app/uninstall.sh"
