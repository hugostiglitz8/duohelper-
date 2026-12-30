//! "Open in DuoDesk" on the phone: a link opens in this computer's browser, a
//! file is saved in Downloads and opens in the app for its kind. The host only
//! says where Downloads is and opens things; everything else is here.
//! DuoDisplay's Share.swift does the same on a Mac.

use base64::{engine::general_purpose::STANDARD as BASE64, Engine};
use serde_json::{json, Value};
use std::fs::{File, OpenOptions};
use std::io::Write;
use std::path::{Path, PathBuf};

const MAX_URL: usize = 8192;
/// So that a wrong number can't fill the disk. More than a phone would send.
const MAX_FILE: u64 = 20_000_000_000;

/// Opening one of these would run it. They are only saved.
const RUNS: &[&str] = &[
    "app", "appimage", "appinstaller", "application", "appx", "appxbundle", "bat", "cmd", "com", "command", "cpl", "desktop", "diagcab",
    "exe", "fileloc", "gadget", "hta", "inetloc", "jar", "jnlp", "js", "jse", "lnk", "msc", "msi", "msix", "msixbundle", "msp", "pif", "ps1", "py", "pyw", "pyz",
    "reg", "run", "scf", "scpt", "scr", "settingcontent-ms", "sh", "terminal", "tool", "url", "vbe", "vbs", "webloc",
    "workflow", "ws", "wsf", "wsh",
];

/// Only a web address, and nothing in it that a shell or a browser's command
/// line could take for something else.
pub fn web_address(s: &str) -> bool {
    let low = s.get(..8.min(s.len())).unwrap_or_default().to_ascii_lowercase();
    let rest = if low.starts_with("https://") {
        &s[8..]
    } else if low.starts_with("http://") {
        &s[7..]
    } else {
        return false;
    };
    s.len() <= MAX_URL
        && !rest.is_empty()
        && !rest.starts_with(['/', '?', '#'])
        && s.chars().all(|c| !c.is_control() && !c.is_whitespace() && !"\"<>\\^`{|}".contains(c))
}

/// A name that every system takes, and that stays in its folder.
pub fn file_name(asked: &str) -> String {
    let last = asked.rsplit(['/', '\\']).next().unwrap_or_default();
    let clean: String = last.chars().map(|c| if c.is_control() || "<>:\"|?*".contains(c) { '_' } else { c }).collect();
    let clean = clean.trim().trim_start_matches('.').trim_end_matches(['.', ' ']);
    let (stem, ext) = split(clean);
    let mut stem = stem.to_string();
    // 255 bytes is the most; room for " (12)" and the ending while it arrives.
    while stem.len() + ext.len() > 200 && stem.pop().is_some() {}
    let device = stem.split('.').next().unwrap_or_default().trim().to_ascii_uppercase();
    let reserved = matches!(device.as_str(), "CON" | "PRN" | "AUX" | "NUL")
        || device.len() == 4 && (device.starts_with("COM") || device.starts_with("LPT")) && device.ends_with(|c: char| c.is_ascii_digit());
    match () {
        _ if stem.is_empty() || ext.len() > 40 => "From iPhone".into(),
        _ if reserved => format!("_{stem}{ext}"),
        _ => format!("{stem}{ext}"),
    }
}

/// "a.tar" and ".gz".
fn split(name: &str) -> (&str, &str) {
    match name.rfind('.') {
        Some(i) if i > 0 => name.split_at(i),
        _ => (name, ""),
    }
}

pub fn only_saved(name: &str) -> bool {
    let ext = split(name).1.trim_start_matches('.').to_ascii_lowercase();
    RUNS.contains(&ext.as_str())
}

/// A file on its way here.
pub struct Taking {
    id: String,
    name: String,
    folder: PathBuf,
    part: PathBuf,
    file: Option<File>,
    size: u64,
    got: u64,
}

impl Taking {
    pub fn begin(folder: &Path, v: &Value) -> Result<Self, &'static str> {
        let id = v["id"].as_str().filter(|s| !s.is_empty() && s.len() <= 64 && s.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-')).ok_or("bad")?;
        let size = v["size"].as_u64().filter(|s| *s <= MAX_FILE).ok_or("size")?;
        let _ = std::fs::create_dir_all(folder);
        let part = folder.join(format!(".duodesk-{id}.part"));
        let file = OpenOptions::new().write(true).create(true).truncate(true).open(&part).map_err(|_| "save")?;
        Ok(Self {
            id: id.into(),
            name: file_name(v["name"].as_str().unwrap_or_default()),
            folder: folder.into(),
            part,
            file: Some(file),
            size,
            got: 0,
        })
    }

    fn add(&mut self, v: &Value) -> Result<(), &'static str> {
        if v["at"].as_u64() != Some(self.got) {
            return Err("order");
        }
        let data = v["data"].as_str().and_then(|d| BASE64.decode(d).ok()).filter(|d| !d.is_empty()).ok_or("bad")?;
        if self.got + data.len() as u64 > self.size {
            return Err("size");
        }
        self.file.as_mut().ok_or("save")?.write_all(&data).map_err(|_| "save")?;
        self.got += data.len() as u64;
        Ok(())
    }

    /// All here: under its own name, never over another file.
    fn finish(&mut self) -> Result<PathBuf, &'static str> {
        drop(self.file.take());
        let (stem, ext) = split(&self.name);
        for n in 1..1000 {
            let name = if n == 1 { self.name.clone() } else { format!("{stem} ({n}){ext}") };
            let to = self.folder.join(name);
            // Takes the name first, so that nobody else can meanwhile.
            if OpenOptions::new().write(true).create_new(true).open(&to).is_err() {
                if to.exists() {
                    continue;
                }
                return Err("save");
            }
            return match std::fs::rename(&self.part, &to) {
                Ok(()) => {
                    // From somewhere else, as a browser marks its downloads: Windows
                    // asks before it runs a program, Office opens it protected.
                    #[cfg(windows)]
                    let _ = std::fs::write(format!("{}:Zone.Identifier", to.display()), "[ZoneTransfer]\r\nZoneId=3\r\n");
                    Ok(to)
                }
                Err(_) => {
                    let _ = std::fs::remove_file(&to);
                    Err("save")
                }
            };
        }
        Err("save")
    }
}

impl Drop for Taking {
    /// The phone went away in the middle, or it is finished and there is none.
    fn drop(&mut self) {
        drop(self.file.take());
        let _ = std::fs::remove_file(&self.part);
    }
}

/// {"cmd":"file"}: the answer, and the saved file once it is all here.
pub fn file(now: &mut Option<Taking>, folder: Option<PathBuf>, v: &Value) -> (Value, Option<PathBuf>) {
    let id = v["id"].as_str().unwrap_or_default().to_string();
    let step = || -> Result<Option<PathBuf>, &'static str> {
        if v["stop"] == true {
            now.take_if(|t| t.id == id);
            return Err("stopped");
        }
        if v["data"].is_null() {
            *now = None; // removes its part, which may have the same name
            *now = Some(Taking::begin(&folder.ok_or("save")?, v)?);
        } else {
            now.as_mut().filter(|t| t.id == id).ok_or("gone")?.add(v)?;
        }
        let t = now.as_mut().ok_or("gone")?;
        if t.got == t.size { t.finish().map(Some) } else { Ok(None) }
    };
    match { step }() {
        Err(why) => {
            now.take_if(|t| t.id == id);
            (json!({"type": "file", "id": id, "ok": false, "why": why}), None)
        }
        Ok(None) => {
            let got = now.as_ref().map_or(0, |t| t.got);
            (json!({"type": "file", "id": id, "ok": true, "got": got}), None)
        }
        Ok(Some(path)) => {
            let got = now.take().map_or(0, |t| t.got);
            let name = path.file_name().unwrap_or_default().to_string_lossy().into_owned();
            (json!({"type": "file", "id": id, "ok": true, "got": got, "done": true, "name": name}), Some(path))
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn addresses() {
        for ok in ["https://example.com", "HTTP://nas.example:8080/a?b=c&d=%20#e", "https://münchen.de/ä"] {
            assert!(web_address(ok), "{ok}");
        }
        for no in ["", "http", "https://", "file:///etc/passwd", "javascript:alert(1)", "https://a b", "https://a\" --x", "ms-settings:",
            "https:///x", "https://a\nb", "ä://abcdefgh"]
        {
            assert!(!web_address(no), "{no}");
        }
        assert!(!web_address(&format!("https://a/{}", "x".repeat(9000))));
    }

    #[test]
    fn names() {
        for (asked, name) in [
            ("Report.pdf", "Report.pdf"),
            ("../../.ssh/authorized_keys", "authorized_keys"),
            ("C:\\Windows\\x.dll", "x.dll"),
            (".bashrc", "bashrc"),
            ("a:b?.txt", "a_b_.txt"),
            ("nul.txt", "_nul.txt"),
            ("com1", "_com1"),
            ("", "From iPhone"),
            ("..", "From iPhone"),
            ("ends. ", "ends"),
            ("Fotos für Oma.zip", "Fotos für Oma.zip"),
        ] {
            assert_eq!(file_name(asked), name, "{asked}");
        }
        let long = file_name(&format!("{}.pdf", "ü".repeat(300)));
        assert!(long.len() <= 200 && long.ends_with("ü.pdf"));
        assert!(only_saved("Setup.EXE") && only_saved("a.pdf.sh") && !only_saved("a.pdf") && !only_saved("exe"));
    }

    #[test]
    fn a_file_in_pieces() {
        let dir = std::env::temp_dir().join(format!("duohelper-share-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let mut now = None;
        let mut say = |v: Value| file(&mut now, Some(dir.clone()), &v);
        let begin = json!({"id": "a1", "name": "x.txt", "size": 5});
        for name in ["x.txt", "x (2).txt"] {
            assert_eq!(say(begin.clone()).0["got"], 0);
            assert_eq!(say(json!({"id": "a1", "at": 0, "data": BASE64.encode("hel")})).0["got"], 3);
            let (m, path) = say(json!({"id": "a1", "at": 3, "data": BASE64.encode("lo")}));
            assert_eq!((&m["done"], &m["name"]), (&json!(true), &json!(name)));
            assert_eq!(std::fs::read(path.unwrap()).unwrap(), b"hello");
        }
        // Empty ones are done at once.
        assert_eq!(say(json!({"id": "a2", "name": "e", "size": 0})).0["done"], true);
        // Too much, out of order, unknown, stopped: nothing is left of it.
        for bad in [json!({"id": "a1", "at": 0, "data": BASE64.encode("too long")}), json!({"id": "a1", "at": 2, "data": "aGk="}),
            json!({"id": "a1", "stop": true})]
        {
            say(begin.clone());
            assert_eq!(say(bad).0["ok"], false);
            assert_eq!(say(json!({"id": "a1", "at": 0, "data": "aGk="})).0["why"], "gone");
        }
        assert_eq!(say(json!({"id": "../x", "name": "x", "size": 1})).0["ok"], false);
        say(begin);
        drop(now); // the phone is gone
        let mut left: Vec<_> = std::fs::read_dir(&dir).unwrap().map(|f| f.unwrap().file_name().into_string().unwrap()).collect();
        left.sort();
        assert_eq!(left, ["e", "x (2).txt", "x.txt"]);
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
