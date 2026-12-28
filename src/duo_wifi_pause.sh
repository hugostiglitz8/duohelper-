#!/bin/sh
# DuoDesk: a Mac's Wi-Fi leaves the network several times a second for awdl0,
# the link for AirDrop, and every time the picture of HD mode stands still for
# 0.1 s. This holds the link down while HD is on. It runs as root, started by
# launchd when DuoDesk changes the file, and only looks at how old the file is:
# DuoDesk changes it every 2 s while the picture can be seen, and makes it look
# old when it can't or HD ends. Without that the link is back within seconds,
# also when DuoDesk crashed.
#
# To remove it:
#   sudo launchctl bootout system/io.github.hugostiglitz8.duodesk.wifi
#   sudo rm -r "/Library/LaunchDaemons/io.github.hugostiglitz8.duodesk.wifi.plist" "/Library/Application Support/DuoDesk"
f="/Library/Application Support/DuoDesk/hd-on"
hd_on() {
    changed=$(/usr/bin/stat -f %m "$f" 2>/dev/null) || return 1
    age=$(($(/bin/date +%s) - changed))
    # Not from the future either, as after the clock was set back.
    [ "$age" -ge -2 ] && [ "$age" -le 6 ]
}
is_up() {
    /sbin/ifconfig awdl0 2>/dev/null | /usr/bin/head -n 1 | /usr/bin/grep -q '[<,]UP[,>]'
}
was_up=
back() {
    [ -z "$was_up" ] || /sbin/ifconfig awdl0 up
    was_up=
}
trap back EXIT
trap 'exit 0' TERM INT HUP
# macOS puts it up again by itself, so once isn't enough.
while hd_on; do
    if is_up; then
        was_up=1
        /sbin/ifconfig awdl0 down
    fi
    /bin/sleep 0.5
done
