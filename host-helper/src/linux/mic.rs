//! The phone's microphone for every app: a source of its own in PipeWire (or
//! PulseAudio, both understand `pactl`) that reads what we write to a pipe. It is
//! there, and the computer's input, only while the phone's microphone is on.

use super::{state_folder, Command, PathBuf};
use std::io::{ErrorKind, Read, Write};
use std::os::fd::AsRawFd;
use std::os::unix::fs::OpenOptionsExt;

const NAME: &str = "duodesk_microphone";
/// What waits in the pipe when nobody listens is old by the time somebody does.
/// The least that holds a few of the phone's packets: 170 ms.
const PIPE: i32 = 8192;

pub struct Mic {
    pipe: std::fs::File,
}

fn pactl(args: &[&str]) -> Option<String> {
    let out = Command::new("pactl").env("LC_ALL", "C").args(args).output().ok()?;
    out.status.success().then(|| String::from_utf8_lossy(&out.stdout).trim().to_string())
}

pub fn there() -> bool {
    pactl(&["info"]).is_some()
}

/// Where we write down which input it was, in case we are killed.
fn note() -> Option<PathBuf> {
    Some(state_folder()?.join("duohelper-input"))
}

/// Takes it away again, also one that a helper before us left.
pub fn tidy() {
    let Some(note) = note() else { return };
    let Ok(before) = std::fs::read_to_string(&note) else { return };
    // Unless somebody chose another one meanwhile.
    if pactl(&["get-default-source"]).as_deref() == Some(NAME) {
        pactl(&["set-default-source", before.trim()]);
    }
    let Some(all) = pactl(&["list", "short", "modules"]) else { return };
    for l in all.lines().filter(|l| l.contains(NAME)) {
        pactl(&["unload-module", l.split_whitespace().next().unwrap_or("")]);
    }
    let _ = std::fs::remove_file(note);
}

impl Mic {
    pub fn start() -> Option<Mic> {
        tidy();
        // Only this user can look into that folder.
        let path = PathBuf::from(std::env::var_os("XDG_RUNTIME_DIR")?).join("duohelper-mic");
        let before = pactl(&["get-default-source"])?;
        std::fs::write(note()?, before).ok()?;
        pactl(&[
            "load-module", "module-pipe-source", &format!("source_name={NAME}"), &format!("file={}", path.display()),
            "format=s16le", "rate=24000", "channels=1", "source_properties=device.description=iPhone-Microphone",
        ])?;
        let pipe = std::fs::OpenOptions::new().read(true).write(true).custom_flags(libc::O_NONBLOCK).open(&path);
        let Ok(pipe) = pipe else {
            tidy();
            return None;
        };
        // SAFETY: only a number for a file that is open.
        unsafe { libc::fcntl(pipe.as_raw_fd(), libc::F_SETPIPE_SZ, PIPE) };
        pactl(&["set-default-source", NAME]);
        Some(Mic { pipe })
    }

    /// 24 kHz, mono, 16 bit.
    pub fn feed(&mut self, mut pcm: &[u8]) {
        if pcm.len() > PIPE as usize {
            // It was stuck on the way: the newest will do.
            pcm = &pcm[(pcm.len() - PIPE as usize) & !1..];
        }
        if let Err(e) = self.pipe.write(pcm) {
            if e.kind() == ErrorKind::WouldBlock {
                let mut old = [0; PIPE as usize];
                while self.pipe.read(&mut old).is_ok_and(|n| n > 0) {}
                let _ = self.pipe.write(pcm);
            }
        }
    }
}

impl Drop for Mic {
    fn drop(&mut self) {
        tidy();
    }
}
