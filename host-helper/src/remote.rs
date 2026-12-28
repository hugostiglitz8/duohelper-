//! The phone as a trackpad and keyboard, without a picture of the computer
//! (feature "remote"). Its bars and keyboard are a Mac's, so this says what a
//! Mac's keys and gestures mean on a PC. The same on every system, which only has
//! to do an `Act`. Like DuoDisplay's RemoteInput.swift and PadGestures.swift.
//!
//!   {"cmd":"input","k":..} with "held":["shift","cmd"] for what is held meanwhile
//!     move x y            the pointer, in points
//!     down, up, click b   0 left, 1 right, 2 middle
//!     key key             RustDesk's names (VK_A, VK_LEFT) or one character
//!     text text           typed as it is, whatever the keyboard layout
//!     media key           play, next, previous, mute, volume-up, volume-down
//!   {"cmd":"gesture","k":..}
//!     scroll x y, pinch v, mission, windows, left, right, notifications

use serde_json::Value;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Mods {
    pub shift: bool,
    pub ctrl: bool,
    pub alt: bool,
    /// The Windows key, or Super.
    pub win: bool,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Media {
    Play,
    Next,
    Previous,
    Mute,
    Louder,
    Quieter,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Act {
    Move(f64, f64),
    /// 0 left, 1 right, 2 middle; whether it goes down.
    Button(u8, bool),
    Click(u8, Mods),
    /// In points; up and left are positive, as for a finger that pulls the page.
    Scroll(f64, f64),
    /// One step bigger or smaller.
    Zoom(bool),
    /// One character in lower case, or a name such as "LEFT", "F5", "RETURN".
    Key(String, Mods),
    Text(String),
    Media(Media),
    /// All windows at a glance.
    Overview,
    /// The next window of the same app.
    NextWindow,
    /// The virtual desktop to the right, or left.
    Desktop(bool),
    Notifications,
    Search,
}

/// Keeps what is left of a pinch.
#[derive(Default)]
pub struct Remote {
    pinched: f64,
}

/// How much bigger one step of zooming is, roughly.
const ZOOM: f64 = 0.12;

impl Remote {
    pub fn read(&mut self, m: &Value) -> Vec<Act> {
        let n = |k: &str| m[k].as_f64().filter(|v| v.is_finite()).unwrap_or(0.0).clamp(-20_000.0, 20_000.0);
        let (x, y) = (n("x"), n("y"));
        let b = m["b"].as_u64().unwrap_or(0).min(2) as u8;
        let held = |k: &str| m["held"].as_array().is_some_and(|h| h.iter().any(|v| v == k));
        let gesture = m["cmd"] == "gesture";
        let one = match m["k"].as_str().unwrap_or("") {
            "move" if !gesture => Act::Move(x, y),
            "down" => Act::Button(b, true),
            "up" => Act::Button(b, false),
            "click" => {
                let mods = Mods { shift: held("shift"), ctrl: held("ctrl") || held("cmd"), alt: held("alt"), win: false };
                Act::Click(b, mods)
            }
            "key" => return key(m["key"].as_str().unwrap_or(""), held("shift"), held("ctrl"), held("alt"), held("cmd")),
            "text" => Act::Text(m["text"].as_str().unwrap_or("").replace("\r\n", "\n")),
            "media" => Act::Media(match m["key"].as_str().unwrap_or("") {
                "play" => Media::Play,
                "next" => Media::Next,
                "previous" => Media::Previous,
                "mute" => Media::Mute,
                "volume-up" => Media::Louder,
                "volume-down" => Media::Quieter,
                _ => return vec![],
            }),
            "scroll" if x != 0.0 || y != 0.0 => Act::Scroll(x, y),
            "pinch" => {
                if m["done"] == true {
                    self.pinched = 0.0;
                    return vec![];
                }
                self.pinched += n("v").clamp(-1.0, 1.0);
                let steps = (self.pinched / ZOOM).trunc();
                self.pinched -= steps * ZOOM;
                return vec![Act::Zoom(steps > 0.0); steps.abs() as usize];
            }
            "mission" => Act::Overview,
            "windows" => Act::NextWindow,
            "left" => Act::Desktop(false),
            "right" => Act::Desktop(true),
            "notifications" => Act::Notifications,
            _ => return vec![],
        };
        vec![one]
    }
}

/// ⌘ is Control on a PC, but not everywhere.
fn key(name: &str, shift: bool, ctrl: bool, alt: bool, cmd: bool) -> Vec<Act> {
    let mut chars = name.chars();
    let single = match (chars.next(), chars.next()) {
        (Some(c), None) => Some(c),
        _ => None,
    };
    if single.is_some() && !(shift || ctrl || alt || cmd) {
        return vec![Act::Text(name.into())];
    }
    let upper = single.is_some_and(char::is_uppercase);
    let bare = name.strip_prefix("VK_").unwrap_or(name);
    let name = if bare.chars().count() == 1 { bare.to_lowercase() } else { bare.to_string() };
    let plain = Mods { shift: shift || upper, ctrl, alt, win: false };
    let one = match name.as_str() {
        "" => return vec![],
        "SPACE" | " " if cmd => Act::Search,
        // Between the apps, and with ⌥ or not between an app's windows.
        "TAB" if cmd => Act::Key(name, Mods { alt: true, ..plain }),
        "`" if cmd => Act::NextWindow,
        "LEFT" if cmd => Act::Key("HOME".into(), plain),
        "RIGHT" if cmd => Act::Key("END".into(), plain),
        "UP" if cmd => Act::Key("HOME".into(), Mods { ctrl: true, ..plain }),
        "DOWN" if cmd => Act::Key("END".into(), Mods { ctrl: true, ..plain }),
        // By word.
        "LEFT" | "RIGHT" | "BACK" | "DELETE" if alt => Act::Key(name, Mods { alt: false, ctrl: true, ..plain }),
        // Look Up, which only a Mac has.
        "d" if cmd && ctrl => return vec![],
        _ => Act::Key(name, Mods { ctrl: ctrl || cmd, ..plain }),
    };
    vec![one]
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn read(v: Value) -> Vec<Act> {
        Remote::default().read(&v)
    }

    fn press(key: &str, held: &[&str]) -> Vec<Act> {
        read(json!({"cmd": "input", "k": "key", "key": key, "held": held}))
    }

    #[test]
    fn a_macs_keys_on_a_pc() {
        let ctrl = Mods { ctrl: true, ..Mods::default() };
        assert_eq!(press("VK_C", &["cmd"]), [Act::Key("c".into(), ctrl)]);
        assert_eq!(press("c", &["ctrl"]), [Act::Key("c".into(), ctrl)]);
        assert_eq!(press("VK_Z", &["cmd", "shift"]), [Act::Key("z".into(), Mods { shift: true, ..ctrl })]);
        assert_eq!(press("VK_TAB", &["cmd"]), [Act::Key("TAB".into(), Mods { alt: true, ..Mods::default() })]);
        assert_eq!(press("VK_SPACE", &["cmd"]), [Act::Search]);
        assert_eq!(press("VK_LEFT", &["cmd", "shift"]), [Act::Key("HOME".into(), Mods { shift: true, ..Mods::default() })]);
        assert_eq!(press("VK_LEFT", &["alt"]), [Act::Key("LEFT".into(), ctrl)]);
        assert_eq!(press("VK_LEFT", &[]), [Act::Key("LEFT".into(), Mods::default())]);
        assert_eq!(press("é", &[]), [Act::Text("é".into())]);
        assert_eq!(press("", &["cmd"]), []);
        assert_eq!(press("VK_D", &["cmd", "ctrl"]), []);
    }

    #[test]
    fn the_trackpad() {
        assert_eq!(read(json!({"cmd": "input", "k": "move", "x": 3.5, "y": -1})), [Act::Move(3.5, -1.0)]);
        assert_eq!(read(json!({"cmd": "input", "k": "down", "b": 9})), [Act::Button(2, true)]);
        assert_eq!(read(json!({"cmd": "gesture", "k": "scroll", "y": 12})), [Act::Scroll(0.0, 12.0)]);
        assert_eq!(read(json!({"cmd": "gesture", "k": "scroll", "done": true})), []);
        let mut r = Remote::default();
        let mut pinch = |v: f64| r.read(&json!({"cmd": "gesture", "k": "pinch", "v": v}));
        assert_eq!((pinch(0.07), pinch(0.07), pinch(-0.3)), (vec![], vec![Act::Zoom(true)], vec![Act::Zoom(false); 2]));
        assert_eq!(r.read(&json!({"cmd": "gesture", "k": "pinch", "done": true})), []);
        assert_eq!(r.pinched, 0.0);
    }
}
