#!/bin/bash
# DuoDesk-Setup.exe from its two halves. On Ubuntu: apt install nsis
#   duo/windows/package.sh <app folder> <DuoHelper-Windows folder> <version> <out.exe>
# With duo/private/server.sh (only the owner's repository, not with TESTERS=1) it brings
# the server along, because the app itself is built in public without it.
set -euo pipefail
app="$(realpath "$1")" helper="$(realpath "$2")" version="$3" out="$(realpath -m "$4")"
cd "$(dirname "$0")/../.."
source duo/server.sh
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
cp -a "$app" "$work/app"
# The window's corner shows this one before RustDesk's own.
cp duo/linux/duodesk.png "$work/app/data/flutter_assets/assets/icon.png"
rm -f "$work/app/server.txt"
[[ -z "$DUO_SERVER" ]] || printf '%s\n%s\n' "$DUO_SERVER" "$DUO_SERVER_KEY" > "$work/app/server.txt"
[[ -f "$work/app/DuoDesk.exe" && -f "$helper/duohelper.exe" ]]
cd duo/windows
makensis -V2 -WX "-DAPPDIR=$work/app" "-DHELPERDIR=$helper" "-DVERSION=$version" "-DOUT=$out" setup.nsi
ls -l "$out"
