# DuoHelper (Windows and Linux)

The computer side of DuoDesk for Windows and Linux. Its Mac sibling is DuoDisplay. It gives the phone:

| | Windows 10 (2004) and 11 | Linux with GNOME |
|---|---|---|
| **App switcher** | the windows Alt+Tab shows | our GNOME Shell extension |
| **Its cards**: every window with a picture, close, quit, minimize, show the desktop, new window | yes | yes |
| **App Library** | the Start menu's "All apps" | GNOME's app grid |
| **Resize window** (fill the desktop, and back) | maximize | maximize |
| **One app at a time**, full screen while the phone is folded | maximizes windows as they come to the front | the same |
| **Windows while unfolded**: move, resize, snap side by side, the three window buttons | yes (`windows/unfolded.py`) | yes |
| **A window bigger than the phone's screen** is pulled along | yes (`pan`, `windows/fits.py`) | not yet |
| **A window with one size only** (a mixer, for example) keeps it, and begins in the middle of the folded phone | yes (`keep_size`, `windows/fixed.py`) | not yet |
| **The phone's own dock** in the order of the taskbar | the pinned apps from the registry (`Taskband`), then what else is open; the list is sent again when it changes | not yet, the phone shows the desktop's own |
| **An app's toolbar, big** | UI Automation: up to three rows at the window's top, the window's own buttons left out (`src/toolbar.rs`) | not yet |
| **Real touches**: a swipe or pinch arrives as fingers, so the app scrolls, glides and zooms by itself; a switch on the phone, off at first | touch injection (`src/touch.rs`) | not yet |
| **Settings in the menus** | the app's own where its shortcut is known (Ctrl+,), and Windows Settings at the end | the app's own menus |
| **Hide the Dock** | the taskbar's own auto-hide setting, and it is taken away when it shows by itself, as it does while an app wants attention (`windows/bar.py`) | the same setting of Ubuntu's Dock or Dash to Dock |
| **Auto keyboard** | UI Automation (what screen readers use) | accessibility events (AT-SPI), plus what Wayland apps tell GNOME |
| **Typing**: the phone's text editor, the space bar cursor, Enter and Escape close the keyboard | UI Automation, and the clipboard for what it can't change; it gets back what it had | accessibility (AT-SPI), and the clipboard where that can't change a text, as in Chrome; it gets back what it had |
| **Menus as lists**: a right click's, the app's own, the icons by the clock with theirs | the classic menu bar directly, all others through UI Automation; the icons by the clock (Windows 11) from the taskbar's own list of them, clicked where they are (`src/windows/extras.rs`) | accessibility (AT-SPI); GNOME's own menus and the icons (Ubuntu's AppIndicators) through the extension. Buttons that open menus stand in where an app has no menu bar |
| **Wake a sleeping computer**: this one sends the signal for the phone | yes (`src/wake.rs`) | yes |
| **Open in DuoDesk**: a link shared on the phone opens in the browser, a file is saved in Downloads and opens in its app; programs and scripts are only saved | yes (`src/share.rs`, `windows/share.py`); files are marked as downloads | yes, through `xdg-open` |
| **Remote without a picture**: the phone as a trackpad and keyboard, with media keys | yes; scrolling and typing through SendInput | GNOME's virtual devices, through the extension. The keys are a Mac's: ⌘ becomes Control (`src/remote.rs`) |
| **The phone's microphone** for every app | not yet | a source of its own in PipeWire or PulseAudio, and the computer's input while it is on; needs `pactl` (Ubuntu has it, package `pulseaudio-utils`) |
| **An icon by the clock**: hollow while nobody is here, filled while a device is connected; a click says which one | yes (`src/windows/tray.rs`); Windows 11 keeps new icons behind the ^ until the user drags them out | not yet |
| **Phone-sized screen** | a virtual monitor, the only screen while the phone is connected, with two pixels to a point and 200% scaling | `xrandr` scaling on the real or dummy monitor, also with two pixels to a point, **X11 session only** |

It listens on 127.0.0.1:47653 only. The phone reaches it through a RustDesk tunnel, so nothing is open on the network. **Only RustDesk gets an answer** (`src/caller.rs`): on Windows the program of the service "RustDesk" or the one in `Program Files\RustDesk`, on Linux a `rustdesk` where only root can put it (not an AppImage). The log names whoever was refused. To connect yourself, for tests: an empty file `any-caller` beside `duohelper`. The protocol is at the top of `src/server.rs`. The auto keyboard only asks whether the focused control takes text. The text itself is only read when the phone's text editor opens, and never that of a password field.

## Install

It normally comes with DuoDesk's own installer (`DuoDesk-Setup.exe`, or `install.sh` of `DuoDesk-Linux.tar.xz`), which runs the ones here. By itself:

**Windows:** unzip `DuoHelper-Windows.zip`, double-click `Install.cmd`, say yes to the administrator prompt.

**Linux** (Ubuntu or another Debian-based system, as your normal user):

```bash
tar xzf DuoHelper-Linux.tar.gz
DuoHelper-Linux/install.sh
```

Then log out and in once, so GNOME loads the extension.

Both install RustDesk (the version in `rustdesk-tested.txt`, never a downgrade) and the helper, and are safe to run again. They download from the projects' own GitHub releases and check the files first (checksum, and on Windows who signed them). The signer of the virtual monitor is trusted only while it is installed.

| Windows | Linux | |
|---|---|---|
| `Install.cmd -Latest` | `install.sh --latest` | newest RustDesk instead of the tested one |
| `Install.cmd -SkipRustDesk` | `install.sh --skip-rustdesk` | leave RustDesk alone |
| `Install.cmd -Uninstall` | `install.sh --uninstall` | remove the helper, keep RustDesk |

When a newer RustDesk has been tried with DuoDesk, change `rustdesk-tested.txt` (the version, and the SHA-256 of both installers) and rebuild.

## Good to know

- **Screens.** On Windows the layout with the phone's screen is never saved, so a restart always brings the normal one back. The normal screens return 20 seconds after the phone disconnects, or at once when auto-fit is switched off. By hand: `duohelper --restore`.
- **Windows.** Those made full screen for the phone get their size and place back when it has left, or is unfolded. One made smaller by hand stays so until its app is picked again.
- **One device at a time**, as on the Mac: the newest DuoDesk takes over.
- **A virtual monitor from another program** is only borrowed, a free one before one in use. DuoHelper then saves no layout, never restarts the driver and leaves it there when it is uninstalled. It does add the phone's sizes to `vdd_settings.xml` (the file from before is kept as `vdd_settings.before-duohelper.xml`), and for each new size the driver reloads, so all virtual monitors go away for a moment. Computers can't set the size there, or DuoDesk for Mac would change the main screen. `duohelper --screens` lists the monitors and which one a phone would get. They can be off while nobody is connected: then a Mac with DuoDesk may borrow one as well. With one of them on, a Mac gets the screens as they are.
- **Sunshine on its usual port** sets the main screen itself. While it streams, a phone that connects gets no screen of its own.
- **Virtual monitor.** [Virtual Display Driver](https://github.com/VirtualDrivers/Virtual-Display-Driver) 25.7.23 (MIT, signed through SignPath). Its settings are in `C:\VirtualDisplayDriver`, which only administrators can change if DuoHelper made it. A newer driver needs its checksum and signer in `windows/install.ps1`.
- **Two pixels to a point on Linux.** GNOME reads its `scaling-factor` setting when the screen changes. DuoHelper sets it to 2 just before, and puts it back a moment later. If GNOME doesn't follow within 3 seconds, the phone gets one pixel to a point. A scale chosen by hand in GNOME's display settings may be replaced by GNOME's own choice when the normal screen comes back.
- **The computer's own dock while the phone has it hidden.** `{"cmd":"dock","peek":true}` (feature `dock-peek`, since 0.9.9) brings it up with the pointer at its edge, until the pointer leaves it. On Windows moving the pointer to the lower edge is enough, also after `dock_stays_away` has hidden the taskbar's window. On Ubuntu it isn't: the dock is on the left unless the user moved it, and wants to be pushed for, which only a real mouse can do, so DuoHelper switches `require-pressure-to-show` off for a second. Tests: `windows/edge.py`, `linux/selftest.py`.
- **Ubuntu's Fractional Scaling (125 %, 150 %) on X11.** With it GNOME works out how big to draw from how the picture is stretched, and drew everything four times as big for the phone's odd shape, also after the phone had gone (0.9.7). Since 0.9.8 DuoHelper turns it off while the phone is there and sets the same scale again afterwards (`mod mutter` in `src/linux.rs`). To test that, the virtual screen has to be able to stretch: Ubuntu's dummy driver refuses, until `driverIsPerformingTransform = XF86DriverTransformOutput` is set on its CRTCs and `xf86RandR12SetTransformSupport(pScreen, TRUE)` called after `xf86CrtcScreenInit`.
- **Several Windows users.** Everyone in the Administrators group has a helper, started at sign-in by the scheduled task "DuoHelper". Only the one whose desktop is on screen answers the phone. It runs with administrator rights, or it couldn't switch to windows that have them; apps opened from the App Library are started by the desktop instead.
- **Wayland.** GNOME offers no way to set a custom screen size there, so the phone sees the normal screen. For the phone-sized one, pick "Ubuntu on Xorg" with the gear at the login screen (Ubuntu 25.10 and later no longer have it). A computer without a monitor needs an HDMI dummy plug.
- **Something wrong?** `duohelper --check` says what works. Logs: `%LOCALAPPDATA%\DuoHelper.log`, or `journalctl --user -u duohelper`. `duohelper --help` lists the other test commands. The program is in `C:\Program Files\DuoHelper` or `~/.local/bin`.

## Build and test

`./package.sh` on Linux makes both packages in `dist/` (needs `mingw-w64` and the Rust targets `x86_64-pc-windows-gnu` and `x86_64-unknown-linux-musl`). The GitHub workflow "DuoHelper" (`.github/workflows/test.yml`) does the same on each push to the public copy of this folder, then runs both installers on fresh machines, and on Windows `windows/selftest.py`: Notepad, a web page in Edge, the App Library, resizing a window, the taskbar, full screen while folded, and the virtual monitor. `windows/borrowed.py` then does it on a machine whose virtual monitors belong to somebody else. On Linux `linux/session.sh` starts a GNOME desktop on a virtual screen, with a text editor and a terminal, and `linux/selftest.py` asks what the phone would.

## License

AGPL-3.0, like [RustDesk](https://github.com/rustdesk/rustdesk).
