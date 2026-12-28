//! DuoDesk for Mac: no AirDrop while HD is in view, because a Mac's Wi-Fi keeps
//! leaving the network for it and the picture stands still each time.
//!
//! Only root may do that. So there is a small script for launchd, installed once
//! with the password (`set_up`), and all it can be told is that HD is on:
//! see duo_wifi_pause.sh.

use hbb_common::log;
use std::{
    io::Write,
    path::Path,
    process::Command,
    sync::{
        atomic::{AtomicBool, Ordering::SeqCst},
        mpsc::{channel, RecvTimeoutError, Sender},
        Arc,
    },
    time::{Duration, Instant, SystemTime},
};

const SCRIPT: &str = include_str!("duo_wifi_pause.sh");
const FOLDER: &str = "/Library/Application Support/DuoDesk";
const HD_ON: &str = "/Library/Application Support/DuoDesk/hd-on";
const PAUSE: &str = "/Library/Application Support/DuoDesk/wifi-pause.sh";
const NAME: &str = "io.github.hugostiglitz8.duodesk.wifi";
const EVERY: Duration = Duration::from_secs(2);
const LOOK: Duration = Duration::from_millis(250);

fn plist() -> String {
    format!(
        r#"<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>{NAME}</string>
<key>ProgramArguments</key><array><string>/bin/sh</string><string>{PAUSE}</string></array>
<key>WatchPaths</key><array><string>{HD_ON}</string></array>
<key>ThrottleInterval</key><integer>1</integer>
</dict></plist>
"#
    )
}

fn plist_path() -> String {
    format!("/Library/LaunchDaemons/{NAME}.plist")
}

/// Whether to offer it: once each time the app runs.
pub fn should_ask() -> bool {
    static ASKED: AtomicBool = AtomicBool::new(false);
    cfg!(target_os = "macos") && !is_set_up() && !ASKED.swap(true, SeqCst)
}

/// This version of it, for this user.
fn is_set_up() -> bool {
    let is =
        |path: &str, content: &str| std::fs::read_to_string(path).map_or(false, |s| s == content);
    is(PAUSE, SCRIPT)
        && is(&plist_path(), &plist())
        && std::fs::OpenOptions::new().write(true).open(HD_ON).is_ok()
}

/// What root does. The contents come along in the command, so that nobody can
/// exchange a file on the way.
fn set_up_command(user: u32) -> String {
    use hbb_common::base64::{engine::general_purpose::STANDARD, Engine as _};
    let plist_path = plist_path();
    let (script, plist) = (STANDARD.encode(SCRIPT), STANDARD.encode(plist()));
    format!(
        "set -e; \
        /bin/mkdir -p '{FOLDER}'; /usr/sbin/chown root:wheel '{FOLDER}'; /bin/chmod 755 '{FOLDER}'; \
        echo {script} | /usr/bin/base64 -D > '{PAUSE}'; \
        /usr/sbin/chown root:wheel '{PAUSE}'; /bin/chmod 755 '{PAUSE}'; \
        /bin/rm -f '{HD_ON}'; /usr/bin/touch -t 200001010000 '{HD_ON}'; \
        /usr/sbin/chown {user} '{HD_ON}'; /bin/chmod 644 '{HD_ON}'; \
        echo {plist} | /usr/bin/base64 -D > '{plist_path}'; \
        /usr/sbin/chown root:wheel '{plist_path}'; /bin/chmod 644 '{plist_path}'; \
        /bin/launchctl bootout system/{NAME} 2>/dev/null || true; \
        /bin/launchctl bootstrap system '{plist_path}'"
    )
}

/// Shows macOS's own password window. False: not now, or it didn't work.
pub fn set_up() -> bool {
    #[cfg(unix)]
    let user = unsafe { hbb_common::libc::getuid() };
    #[cfg(not(unix))]
    let user = 0;
    let done = Command::new("/usr/bin/osascript")
        .args([
            "-e",
            "on run argv",
            "-e",
            "do shell script (item 1 of argv) with prompt \"DuoDesk wants to pause AirDrop while you look at HiFi.\" with administrator privileges",
            "-e",
            "end run",
        ])
        .arg(set_up_command(user))
        .output();
    match done {
        Ok(o) if o.status.success() => true,
        Ok(o) => {
            log::error!("HD: Wi-Fi: {}", String::from_utf8_lossy(&o.stderr).trim());
            false
        }
        Err(e) => {
            log::error!("HD: Wi-Fi: {e}");
            false
        }
    }
}

/// AirDrop's link is down for as long as this lives and the picture isn't
/// hidden, if it was set up.
pub struct Pause {
    _stop: Sender<()>,
}

impl Pause {
    pub fn new(hidden: Arc<AtomicBool>) -> Self {
        Self::with(HD_ON, hidden)
    }

    fn with(path: &'static str, hidden: Arc<AtomicBool>) -> Self {
        let (_stop, stopped) = channel::<()>();
        std::thread::spawn(move || {
            let mut said: Option<Instant> = None;
            loop {
                if hidden.load(SeqCst) {
                    if said.take().is_some() {
                        say(path, false);
                    }
                } else if said.map_or(true, |t| t.elapsed() >= EVERY) {
                    say(path, true);
                    said = Some(Instant::now());
                }
                if stopped.recv_timeout(LOOK) != Err(RecvTimeoutError::Timeout) {
                    break;
                }
            }
            if said.is_some() {
                say(path, false);
            }
        });
        Self { _stop }
    }
}

/// Only how old the file is counts. Never made here: the folder is root's, and
/// so is the choice. Tried anew each time, as it may be set up while HD is on.
fn say(path: &str, on: bool) {
    if !Path::new(path).exists() {
        return;
    }
    let time = if on {
        SystemTime::now()
    } else {
        SystemTime::UNIX_EPOCH + Duration::from_secs(946_684_800)
    };
    let done = std::fs::OpenOptions::new()
        .write(true)
        .truncate(true)
        .open(path)
        .and_then(|mut f| {
            // Something written too, so that launchd sees it for sure.
            f.write_all(if on { b"on\n" } else { b"off\n" })?;
            f.set_modified(time)
        });
    if let Err(e) = done {
        log::warn!("HD: Wi-Fi: {e}");
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    #[cfg(target_os = "macos")] // needs a Mac's sh
    fn quotes_hold() {
        // The paths and the contents stand in single quotes, or in none.
        assert!(!FOLDER.contains('\'') && !plist_path().contains(' '));
        let command = set_up_command(501);
        let ok = Command::new("sh").args(["-n", "-c", &command]).status();
        assert!(ok.unwrap().success());
        assert!(command.contains("chown 501 '/Library/Application Support/DuoDesk/hd-on'"));
    }

    #[test]
    fn on_only_while_it_lives_and_is_seen() {
        let path = std::env::temp_dir().join(format!("duo-hd-on-{}", std::process::id()));
        let path: &'static str = Box::leak(path.to_string_lossy().into_owned().into_boxed_str());
        let is_on = || {
            std::thread::sleep(LOOK * 3);
            let changed = std::fs::metadata(path).unwrap().modified().unwrap();
            changed.elapsed().unwrap_or_default() < Duration::from_secs(6)
        };
        let hidden = Arc::new(AtomicBool::new(false));
        let pause = Pause::with(path, hidden.clone());
        std::thread::sleep(LOOK * 2);
        assert!(!Path::new(path).exists());
        // Set up while HD is on.
        std::fs::write(path, "").unwrap();
        say(path, false);
        std::thread::sleep(EVERY);
        assert!(is_on());
        hidden.store(true, SeqCst);
        assert!(!is_on());
        hidden.store(false, SeqCst);
        assert!(is_on());
        drop(pause);
        assert!(!is_on());
        std::fs::remove_file(path).ok();
    }
}
