#!/usr/bin/env bash
# For tests: a GNOME desktop on a virtual X screen, with the installed helper, a
# text editor and a terminal. Leaves it running, and prints what to export.
# Needs: gnome-shell gnome-shell-extension-ubuntu-dock gnome-settings-daemon
#        gnome-text-editor gnome-terminal xserver-xorg-video-dummy x11-xserver-utils
set -euo pipefail
log=${1:-/tmp}
cat > "$log/xorg.conf" <<'CONF'
Section "Device"
  Identifier "d"
  Driver "dummy"
  VideoRam 256000
EndSection
Section "Monitor"
  Identifier "m"
  HorizSync 5-1000
  VertRefresh 5-200
EndSection
Section "Screen"
  Identifier "s"
  Device "d"
  Monitor "m"
  DefaultDepth 24
  SubSection "Display"
    Depth 24
    Modes "1920x1080"
    Virtual 4096 4096
  EndSubSection
EndSection
CONF
export DISPLAY=:7 XDG_SESSION_TYPE=x11 XDG_CURRENT_DESKTOP=ubuntu:GNOME LIBGL_ALWAYS_SOFTWARE=1 LANG=C.UTF-8
sudo Xorg :7 -config "$log/xorg.conf" -noreset -ac > "$log/xorg.log" 2>&1 &
sleep 3
systemctl --user import-environment DISPLAY XDG_SESSION_TYPE XDG_CURRENT_DESKTOP LIBGL_ALWAYS_SOFTWARE LANG
gsettings set org.gnome.shell welcome-dialog-last-shown-version 99
gnome-shell --x11 > "$log/shell.log" 2>&1 &
sleep 10
/usr/libexec/gsd-xsettings > "$log/gsd.log" 2>&1 &
systemctl --user restart duohelper
gnome-terminal > "$log/terminal.log" 2>&1 &
gnome-text-editor > "$log/editor.log" 2>&1 &
sleep 6
echo "export DISPLAY=:7"
