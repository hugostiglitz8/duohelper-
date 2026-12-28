#!/usr/bin/env bash
# Builds both helpers and packs them with their installers into dist/.
# On Ubuntu: apt install mingw-w64; rustup target add x86_64-pc-windows-gnu x86_64-unknown-linux-musl
set -euo pipefail
cd "$(dirname "$0")"
win=x86_64-pc-windows-gnu
linux=x86_64-unknown-linux-musl  # runs on any distribution, old or new
cargo build --release --target $linux
cargo build --release --target $win
rm -rf dist
w=dist/DuoHelper-Windows l=dist/DuoHelper-Linux
mkdir -p $w $l
cp target/$win/release/duohelper.exe windows/{Install.cmd,install.ps1,vdd_settings.xml} rustdesk-tested.txt $w
cp -r target/$linux/release/duohelper linux/{install.sh,duohelper.service} linux/gnome-extension/* rustdesk-tested.txt $l
(cd dist && python3 -m zipfile -c DuoHelper-Windows.zip DuoHelper-Windows && tar czf DuoHelper-Linux.tar.gz DuoHelper-Linux)
ls -l dist
