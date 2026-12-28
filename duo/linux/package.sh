#!/bin/bash
# DuoDesk-Linux.tar.xz with the app and the helper, and one installer for both.
#   duo/linux/package.sh <folder "DuoDesk" that build-linux.sh made> <DuoHelper-Linux folder> <version> <out.tar.xz>
set -euo pipefail
from="$(realpath "$1")" helper="$(realpath "$2")" version="$3" out="$(realpath -m "$4")"
here="$(cd "$(dirname "$0")" && pwd)"
[[ -x "$from/app/duodesk" && -x "$helper/duohelper" ]]
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
d="$work/DuoDesk"
mkdir "$d"
cp -a "$from/app" "$d/app"
cp -a "$helper" "$d/helper"
cp "$here"/{install.sh,uninstall.sh,duodesk.desktop,duodesk.png} "$d/"
{ echo "$version"; cat "$from/version.txt"; } > "$d/version.txt"
# Small enough for Claude to hand over (25 MB).
tar -C "$work" -cf - DuoDesk | xz -9e -T0 > "$out"
ls -l "$out"
