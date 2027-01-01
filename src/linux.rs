//! Linux (GNOME).
//!
//! - Apps: our GNOME Shell extension (linux/gnome-extension), over D-Bus.
//! - Auto keyboard: the desktop's accessibility service (AT-SPI) tells us which
//!   control gets the focus. Wayland apps also tell GNOME itself, which covers
//!   the ones without accessibility, such as some terminals.
//! - Screen size: xrandr, so only in an X11 ("Ubuntu on Xorg") session. The
//!   desktop gets the phone's exact size and the graphics card stretches it onto
//!   whatever monitor is there, which every driver accepts.

use crate::desk::{Desk, Rect, Room, Win};
use crate::server::{App, AppList, Focus, Front, Host, OnPicture, Picture, Posture, Window};
use crate::menus::reader;
use crate::remote::{Act, Media, Mods};
use crate::typing::{typist, Fields, Held, Key, Kind, OnAnswer};
use std::collections::HashMap;
use std::path::PathBuf;
use std::process::Command;
use std::sync::mpsc::{channel, Sender};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use zbus::blocking::connection::Builder;
use zbus::blocking::{Connection, MessageIterator};
use zbus::names::BusName;
use zbus::zvariant::{DynamicType, OwnedObjectPath, OwnedValue, Type};

#[path = "linux/menus.rs"]
mod menus;
#[path = "linux/mic.rs"]
mod mic;

const SHELL: &str = "io.github.hugostiglitz8.DuoHelper";
const SHELL_PATH: &str = "/io/github/hugostiglitz8/DuoHelper";

const A11Y_ACCESSIBLE: &str = "org.a11y.atspi.Accessible";
const A11Y_ROOT: &str = "/org/a11y/atspi/accessible/root";
const A11Y_COMPONENT: &str = "org.a11y.atspi.Component";
const A11Y_TEXT: &str = "org.a11y.atspi.Text";
const A11Y_EDITABLE: &str = "org.a11y.atspi.EditableText";
const ROLE_PASSWORD: u32 = 40;
const ROLE_TERMINAL: u32 = 60;
// Bits of AtspiStateType.
const STATE_ACTIVE: u32 = 1;
const STATE_EDITABLE: u32 = 7;
const STATE_FOCUSED: u32 = 12;
const STATE_MULTI_LINE: u32 = 17;
const STATE_SHOWING: u32 = 25;
const STATE_SINGLE_LINE: u32 = 26;
const STATE_VISIBLE: u32 = 30;
const COORDS_SCREEN: u32 = 0;
const COORDS_WINDOW: u32 = 1;

pub fn init() {}

/// Each user's service only runs in their own graphical session.
pub fn on_screen() -> bool {
    true
}

pub fn new() -> Linux {
    // A stuck desktop must not hold up everything for good.
    let session = Builder::session().and_then(|b| b.method_timeout(Duration::from_secs(5)).build()).map_err(|e| eprintln!("duohelper: no session bus: {e}")).ok();
    let focus = session.as_ref().and_then(|s| {
        // Right after signing in it may not be there yet.
        (0..5).find_map(|i| {
            std::thread::sleep(Duration::from_secs(i));
            A11y::start(s).map_err(|e| eprintln!("duohelper: no accessibility service: {e}")).ok()
        })
    });
    let x11 = std::env::var("XDG_SESSION_TYPE").map_or_else(
        |_| std::env::var_os("WAYLAND_DISPLAY").is_none(),
        |t| t == "x11",
    ) && std::env::var_os("DISPLAY").is_some();
    let (a11y, text) = (focus.clone(), focus.is_some());
    let fields = move || {
        let bus = Builder::session().and_then(|b| b.method_timeout(Duration::from_secs(5)).build()).ok()?;
        Some(LinuxFields { bus, a11y: a11y?, x11 })
    };
    let typist = typist(fields.clone());
    let menus = reader(move || Some(menus::LinuxMenus { fields: fields()?, open: None, back: vec![], others: Default::default() }));
    let mut l = Linux { session, a11y: focus, x11, tells_gnome: None, photographer: photographer(), typist, menus, seen_shell: false, sound: (false, None), mic: None, text, dark: (None, None) };
    // We may have been killed while a phone was there.
    l.follow(Posture::Away);
    scale::tidy();
    mic::tidy();
    l
}

pub struct Linux {
    session: Option<Connection>,
    a11y: Option<A11y>,
    x11: bool,
    /// Process of the last app that told GNOME it had a text field focused.
    tells_gnome: Option<i32>,
    photographer: Sender<(Picture, OnPicture)>,
    typist: Sender<(serde_json::Value, OnAnswer)>,
    menus: Sender<(serde_json::Value, OnAnswer)>,
    seen_shell: bool,
    /// Whether there is a sound service, and when we looked.
    sound: (bool, Option<Instant>),
    mic: Option<mic::Mic>,
    /// Whether it can look into text fields and menus.
    text: bool,
    /// Whether the desktop is dark, and when to look again.
    dark: (Option<bool>, Option<Instant>),
}

type ShellFocus = (i32, bool, bool, (i32, i32), (i32, i32, i32, i32));

impl Linux {
    fn shell<B, R>(&self, method: &str, body: &B) -> Option<R>
    where
        B: serde::Serialize + DynamicType,
        R: serde::de::DeserializeOwned + Type,
    {
        call(self.session.as_ref()?, SHELL, SHELL_PATH, SHELL, method, body).ok()
    }

    /// Without waiting for it: a finger's moves come fast.
    fn tell<B: serde::Serialize + DynamicType>(&self, method: &str, body: &B) {
        let Some(c) = &self.session else { return };
        let m = zbus::Message::method_call(SHELL_PATH, method).and_then(|b| b.destination(SHELL))
            .and_then(|b| b.interface(SHELL)).and_then(|b| b.with_flags(zbus::message::Flags::NoReplyExpected))
            .and_then(|b| b.build(body));
        if let Ok(m) = m {
            let _ = c.send(&m);
        }
    }

    /// `k` pixels to a point, with everything drawn that much bigger: two, as the
    /// phone's own screen nearly has. GNOME looks at this setting when the screen
    /// changes, and only then, so it is ours for a moment only.
    ///
    /// GNOME itself says how big it draws, not our extension: that is off while the
    /// screen is locked, and a phone often comes just then.
    ///
    /// `busy`: it has only just changed something itself. Then it can see the new
    /// screen before the setting, or still tell the old number.
    fn fit_drawn(&self, w: u32, h: u32, k: u32, busy: bool) -> Option<(u32, u32)> {
        let c = self.session.as_ref()?;
        mutter::drawn(c)?;
        let normal = scale::borrow(k)?;
        let right = || {
            std::thread::sleep(Duration::from_millis(if busy { 300 } else { 0 }));
            within(1000, || mutter::drawn(c) == Some(k as i32))
        };
        let mut got = xrandr::fit(w * k, h * k);
        let mut right_now = got.is_ok() && right();
        for _ in 0..2 {
            if right_now || got.is_err() {
                break;
            }
            // Only another size makes it look again.
            xrandr::nudge(w * k, h * k + 2);
            std::thread::sleep(Duration::from_millis(200));
            got = xrandr::fit(w * k, h * k);
            right_now = got.is_ok() && right();
        }
        scale::give_back(&normal);
        if !right_now {
            eprintln!("duohelper: {k} pixels to a point didn't work: {got:?}, drawn {:?} times as big", mutter::drawn(c));
        }
        got.ok().filter(|_| right_now)
    }
}

/// Whether it comes true in that many milliseconds.
fn within(ms: u64, mut what: impl FnMut() -> bool) -> bool {
    (0..=ms / 100).any(|i| {
        std::thread::sleep(Duration::from_millis(if i == 0 { 0 } else { 100 }));
        what()
    })
}

fn state_folder() -> Option<PathBuf> {
    let state = std::env::var_os("XDG_STATE_HOME").map(PathBuf::from)
        .or_else(|| Some(PathBuf::from(std::env::var_os("HOME")?).join(".local/state")))?;
    std::fs::create_dir_all(&state).ok()?;
    Some(state)
}

fn call<B, R>(c: &Connection, to: &str, path: &str, iface: &str, method: &str, body: &B) -> zbus::Result<R>
where
    B: serde::Serialize + DynamicType,
    R: serde::de::DeserializeOwned + Type,
{
    c.call_method(Some(to), path, Some(iface), method, body)?.body().deserialize()
}

type Box4 = (i32, i32, i32, i32);
type ShellRoom = (Box4, Box4, Vec<(u32, Box4, bool, bool, bool)>, Vec<Box4>);

fn bits(m: Mods) -> u32 {
    u32::from(m.shift) | u32::from(m.ctrl) << 1 | u32::from(m.alt) << 2 | u32::from(m.win) << 3
}

/// X11's number for a key from remote.rs.
fn keysym(name: &str) -> Option<u32> {
    let mut chars = name.chars();
    if let (Some(c), None) = (chars.next(), chars.next()) {
        let c = c as u32;
        return Some(if c < 0x100 { c } else { 0x0100_0000 | c });
    }
    let numbered = |start: &str| name.strip_prefix(start)?.parse::<u32>().ok();
    if let Some(n) = numbered("F").filter(|n| (1..=24).contains(n)) {
        return Some(0xffbd + n);
    }
    if let Some(n) = numbered("NUMPAD").filter(|n| *n < 10) {
        return Some(0xffb0 + n);
    }
    Some(match name {
        "RETURN" | "ENTER" => 0xff0d,
        "TAB" => 0xff09,
        "SPACE" => 0x20,
        "BACK" => 0xff08,
        "ESCAPE" => 0xff1b,
        "DELETE" => 0xffff,
        "HOME" => 0xff50,
        "LEFT" => 0xff51,
        "UP" => 0xff52,
        "RIGHT" => 0xff53,
        "DOWN" => 0xff54,
        "PRIOR" => 0xff55,
        "NEXT" => 0xff56,
        "END" => 0xff57,
        "INSERT" => 0xff63,
        "CLEAR" => 0xff0b,
        "MULTIPLY" => 0xffaa,
        "ADD" => 0xffab,
        "SUBTRACT" => 0xffad,
        "DECIMAL" => 0xffae,
        "DIVIDE" => 0xffaf,
        "MINUS" => 0x2d,
        "PLUS" => 0x3d, // the key with = and +
        "LBRACKET" => 0x5b,
        "RBRACKET" => 0x5d,
        "BACKSLASH" => 0x5c,
        "SEMICOLON" => 0x3b,
        "QUOTE" => 0x27,
        "COMMA" => 0x2c,
        "SLASH" => 0x2f,
        _ => return None,
    })
}

fn rect((x, y, w, h): Box4) -> Rect {
    Rect::new(x, y, w, h)
}

impl Desk for Linux {
    fn room(&mut self) -> Option<Room> {
        let (screen, area, windows, popups): ShellRoom = self.shell("Room", &())?;
        let win = |(n, r, full, moves, sizes): (u32, Box4, bool, bool, bool)| Win {
            n: n.into(), rect: rect(r), full, moves, sizes,
        };
        Some(Room {
            screen: rect(screen),
            area: rect(area),
            windows: windows.into_iter().map(win).collect(),
            popups: popups.into_iter().map(rect).collect(),
        })
    }

    fn place(&mut self, n: i64, to: Rect) -> Rect {
        let got: Option<(Box4,)> = self.shell("Place", &(n as u32, (to.x, to.y, to.w, to.h)));
        got.map_or(to, |g| rect(g.0))
    }

    fn maximize(&mut self, n: i64) {
        let _: Option<()> = self.shell("Maximize", &(n as u32));
    }

    fn raise(&mut self, n: i64) {
        self.show_window(n);
    }

    fn outline(&mut self, at: Option<Rect>) {
        let r = at.unwrap_or_default();
        let _: Option<()> = self.shell("Outline", &((r.x, r.y, r.w, r.h),));
    }
}

impl Host for Linux {
    fn features(&mut self) -> Vec<&'static str> {
        let shell = self.shell::<_, ShellFocus>("Focus", &()).is_some();
        let mut f = vec!["wake"];
        if shell {
            f.push("apps");
            f.push("library");
            f.extend(["fill", "unfolded", "quit", "windows", "front-windows", "minimize", "desktop", "desktop-shot",
                "frame", "move", "move-full", "resize", "split", "split-apps", "snap-front"]);
            if self.text {
                f.extend(["enter", "escape", "caret", "arrows", "text", "context", "menus", "extras"]);
            }
            if self.dock_hidden().is_some() {
                f.extend(["dock", "dock-while", "dock-peek"]);
            }
        }
        if shell || self.a11y.is_some() {
            f.push("focus");
        }
        // The screen lock switches the extension off, and it comes back.
        self.seen_shell |= shell;
        if self.seen_shell {
            f.push("remote");
        }
        // Right after signing in it may not be there yet.
        if !self.sound.0 && self.sound.1.is_none_or(|t| t.elapsed() > Duration::from_secs(10)) {
            self.sound = (mic::there(), Some(Instant::now()));
        }
        if self.sound.0 {
            f.push("mic");
        }
        if self.downloads().is_some() {
            f.extend(["open-url", "take-file"]);
        }
        if self.x11 && xrandr::query().is_ok_and(|o| !o.is_empty()) {
            f.push("fit");
        }
        f
    }

    fn notes(&mut self) -> String {
        let f = self.features();
        let mut out = vec![format!(
            "session: {}, desktop: {}",
            std::env::var("XDG_SESSION_TYPE").unwrap_or("unknown".into()),
            std::env::var("XDG_CURRENT_DESKTOP").unwrap_or("unknown".into())
        )];
        if !f.contains(&"apps") {
            out.push("app switcher: the GNOME extension isn't running. Log out and in once after installing.".into());
        }
        if self.a11y.is_none() {
            out.push("auto keyboard: no accessibility service on this desktop.".into());
        }
        if !f.contains(&"fit") {
            out.push(if self.x11 {
                "phone-sized screen: X11 has no active screen. A headless computer needs an HDMI dummy plug.".into()
            } else {
                "phone-sized screen: needs an X11 session (gear icon at login, \"Ubuntu on Xorg\").".into()
            });
        }
        out.join("\n")
    }

    fn apps(&mut self) -> Option<AppList> {
        let (front, apps): (String, Vec<(String, String)>) = self.shell("Apps", &())?;
        let apps = apps.into_iter().map(|(id, name)| App { id, name }).collect();
        Some(AppList { front, apps })
    }

    fn icon(&mut self, id: &str) -> Option<Vec<u8>> {
        self.shell("Icon", &id).filter(|p: &Vec<u8>| !p.is_empty())
    }

    fn activate(&mut self, id: &str) {
        let _: Option<()> = self.shell("Activate", &id);
    }

    fn launcher(&mut self) {
        let _: Option<()> = self.shell("Launcher", &());
    }

    fn library(&mut self) -> Vec<App> {
        let apps: Vec<(String, String)> = self.shell("Library", &()).unwrap_or_default();
        apps.into_iter().map(|(id, name)| App { id, name }).collect()
    }

    fn library_icon(&mut self, id: &str) -> Option<Vec<u8>> {
        self.shell("LibraryIcon", &id).filter(|p: &Vec<u8>| !p.is_empty())
    }

    fn open(&mut self, id: &str) {
        let _: Option<()> = self.shell("Open", &id);
    }

    fn downloads(&mut self) -> Option<PathBuf> {
        let home = PathBuf::from(std::env::var_os("HOME")?);
        // Its name is in the user's language.
        let said = Command::new("xdg-user-dir").arg("DOWNLOAD").output().ok();
        let said = said.map(|o| PathBuf::from(String::from_utf8_lossy(&o.stdout).trim()));
        Some(said.filter(|p| p.is_absolute() && *p != home).unwrap_or_else(|| home.join("Downloads")))
    }

    fn open_shared(&mut self, what: &str) -> bool {
        match Command::new("xdg-open").arg(what).spawn() {
            Ok(mut c) => {
                std::thread::spawn(move || c.wait());
                true
            }
            Err(e) => {
                eprintln!("duohelper: xdg-open: {e}");
                false
            }
        }
    }

    fn fill(&mut self) -> Option<bool> {
        let (ok, full): (bool, bool) = self.shell("Fill", &())?;
        ok.then_some(full)
    }

    fn dock_hidden(&mut self) -> Option<bool> {
        let (there, hidden): (bool, bool) = self.shell("Dock", &())?;
        there.then_some(hidden)
    }

    fn hide_dock(&mut self, hide: bool) {
        let _: Option<()> = self.shell("HideDock", &hide);
    }

    /// Ubuntu's wants to be pushed for, which only a real mouse can do. For a moment
    /// it is enough to be at its edge.
    fn peek_dock(&mut self) {
        const DOCK: &str = "org.gnome.shell.extensions.dash-to-dock";
        const PUSH: &str = "require-pressure-to-show";
        let run = |what: &str, rest: &[&str]| {
            let out = Command::new("gsettings").arg(what).arg(DOCK).args(rest).output().ok().filter(|o| o.status.success())?;
            Some(String::from_utf8_lossy(&out.stdout).trim().trim_matches('\'').to_string())
        };
        let Some(room) = self.room() else { return };
        let side = run("get", &["dock-position"]).unwrap_or_default();
        let push = run("get", &[PUSH]).as_deref() == Some("true");
        if push {
            run("set", &[PUSH, "false"]);
            std::thread::sleep(Duration::from_millis(200));
        }
        // No farther than the edge, and from there to its middle.
        const FAR: f64 = 20000.0;
        let (corner, back) = match &side[..] {
            "LEFT" => ((-FAR, FAR), (0.0, -f64::from(room.screen.h) / 2.0)),
            "RIGHT" => ((FAR, FAR), (0.0, -f64::from(room.screen.h) / 2.0)),
            _ => ((-FAR, FAR), (f64::from(room.screen.w) / 2.0, 0.0)),
        };
        self.remote(Act::Move(corner.0, corner.1));
        self.remote(Act::Move(back.0, back.1));
        if push {
            std::thread::spawn(move || {
                std::thread::sleep(Duration::from_millis(1200));
                // What the user had: nothing of their own, or "true".
                let set = |what: &str, rest: &[&str]| _ = Command::new("gsettings").arg(what).args([DOCK, PUSH]).args(rest).status();
                set("reset", &[]);
                let now = Command::new("gsettings").args(["get", DOCK, PUSH]).output();
                if now.is_ok_and(|o| String::from_utf8_lossy(&o.stdout).trim() != "true") {
                    set("set", &["true"]);
                }
            });
        }
    }

    fn focus(&mut self) -> Focus {
        let shell: Option<ShellFocus> = self.shell("Focus", &());
        if let Some((_, text, true, ..)) = shell {
            return if text { Focus::Text } else { Focus::None };
        }
        if let Some((pid, true, ..)) = shell {
            self.tells_gnome = Some(pid);
        }
        let field = self.a11y.as_ref().and_then(|a| a.focused(shell));
        match (field, shell) {
            (Some(f), s) if !f.kind.text && !s.is_some_and(|s| s.1) => Focus::None,
            (Some(f), Some((.., pointer, window))) => {
                // Some toolkits know where they are on the screen, others only
                // within their window, and GNOME knows where that is.
                // On X11 GTK counts in points. Browsers and GNOME count in pixels.
                let gtk = f.is_gtk();
                let scale = if self.x11 && gtk { self.shell("Scale", &()).unwrap_or(1).max(1) } else { 1 };
                let on = |coords, ox, oy| {
                    f.extents(coords).map(|(x, y, w, h)| {
                        let near = |v: i32, size: i32| (-8..=size + 8).contains(&v);
                        near((pointer.0 - ox) / scale - x, w) && near((pointer.1 - oy) / scale - y, h)
                    })
                };
                let in_window = || on(COORDS_WINDOW, window.0, window.1);
                let on_screen = || on(COORDS_SCREEN, 0, 0);
                let inside = if self.x11 && !gtk {
                    on_screen().or_else(in_window)
                } else {
                    in_window().or_else(on_screen)
                };
                if inside == Some(false) { Focus::Keep } else { Focus::Text }
            }
            (Some(_), None) => Focus::Text,
            (None, Some((_, true, ..))) => Focus::Text,
            // It would have told GNOME.
            (None, Some((pid, false, ..))) if self.tells_gnome == Some(pid) => Focus::None,
            // An app that tells nobody what has the focus.
            (None, _) => Focus::Keep,
        }
    }

    fn wake_front(&mut self) {
        let front: Option<ShellFocus> = self.shell("Focus", &());
        if let (Some((pid, ..)), Some(a)) = (front, &self.a11y) {
            a.wake(pid);
        }
    }

    fn follow(&mut self, p: Posture) {
        let p = match p {
            Posture::Folded => "folded",
            Posture::Unfolded => "unfolded",
            Posture::Away => "away",
        };
        let _: Option<()> = self.shell("Follow", &p);
    }

    fn windows(&mut self) -> Vec<Window> {
        let all: Vec<(u32, String, String, bool)> = self.shell("Windows", &()).unwrap_or_default();
        all.into_iter().map(|(n, app, title, minimized)| Window { n: n.into(), app, title, minimized }).collect()
    }

    fn front(&mut self) -> Option<Front> {
        let (app, n, free): (String, u32, bool) = self.shell("Front", &())?;
        Some(Front { app, n: n.into(), free })
    }

    fn show_window(&mut self, n: i64) {
        let _: Option<()> = self.shell("Show", &(n as u32));
    }

    fn close_window(&mut self, n: i64) {
        let _: Option<()> = self.shell("Close", &(n as u32));
    }

    fn minimize_front(&mut self) -> bool {
        self.shell("Minimize", &()).unwrap_or(false)
    }

    fn new_window(&mut self, app: &str) {
        let _: Option<()> = self.shell("NewWindow", &app);
    }

    fn desktop(&mut self, only: bool) -> bool {
        self.shell("Desktop", &only).unwrap_or(false)
    }

    fn leaves_strays(&self) -> bool {
        true
    }

    fn desk(&mut self) -> Option<(&mut dyn Desk, i32)> {
        let k = if self.x11 { self.shell("Scale", &())? } else { 1 };
        Some((self, k.max(1)))
    }

    fn typing(&mut self, ask: serde_json::Value, answer: OnAnswer) {
        let _ = self.typist.send((ask, answer));
    }

    fn menus(&mut self, ask: serde_json::Value, answer: OnAnswer) {
        let _ = self.menus.send((ask, answer));
    }

    fn remote(&mut self, act: Act) {
        let (x, y, n, what) = match act {
            Act::Move(x, y) => (x, y, 0, "move"),
            Act::Button(b, on) => (f64::from(on), 0.0, b.into(), "button"),
            Act::Scroll(x, y) => (x, y, 0, "scroll"),
            Act::Click(b, held) => (0.0, 0.0, u32::from(b) | bits(held) << 8, "click"),
            Act::Zoom(more) => (0.0, if more { 1.0 } else { -1.0 }, 0, "zoom"),
            Act::Key(name, held) => match keysym(&name) {
                Some(k) => return self.tell("Key", &(k, bits(held), 1u32)),
                None => return,
            },
            Act::Text(text) => return self.tell("Type", &text),
            // As the kernel numbers them.
            Act::Media(m) => (0.0, 0.0, match m {
                Media::Mute => 113,
                Media::Quieter => 114,
                Media::Louder => 115,
                Media::Next => 163,
                Media::Play => 164,
                Media::Previous => 165,
            }, "media"),
            Act::Overview => (0.0, 0.0, 0, "overview"),
            Act::NextWindow => return self.tell("Key", &(0x60u32, 4u32, 1u32)), // Alt+`
            Act::Desktop(right) => (f64::from(right), 0.0, 0, "desktop"),
            Act::Notifications => (0.0, 0.0, 0, "notifications"),
            Act::Search => (0.0, 0.0, 0, "search"),
        };
        self.tell("Remote", &(what, x, y, n));
    }

    fn microphone(&mut self, on: bool) {
        // First the old one away, or it would take the new one with it.
        self.mic = None;
        if on {
            self.mic = mic::Mic::start();
            if self.mic.is_none() {
                eprintln!("duohelper: no microphone");
            }
        }
    }

    fn hear(&mut self, pcm: &[u8]) {
        if let Some(m) = &mut self.mic {
            m.feed(pcm);
        }
    }

    fn locked(&mut self) -> bool {
        self.seen_shell && self.shell::<_, ShellFocus>("Focus", &()).is_none()
    }

    fn picture(&mut self, what: Picture, out: OnPicture) {
        let _ = self.photographer.send((what, out));
    }

    /// Outlives the login session, like the Dock's settings.
    fn dock_note(&self) -> Option<PathBuf> {
        Some(state_folder()?.join("duohelper-dock"))
    }

    /// Ubuntu's "Dark" style. Only asked while a phone is there.
    fn dark(&mut self) -> Option<bool> {
        if self.dark.1.is_none_or(|t| Instant::now() >= t) {
            let out = Command::new("gsettings").args(["get", "org.gnome.desktop.interface", "color-scheme"]).output();
            let said = out.ok().filter(|o| o.status.success()).map(|o| String::from_utf8_lossy(&o.stdout).trim() == "'prefer-dark'");
            let wait = if said.is_some() { 3 } else { 600 };
            self.dark = (said, Some(Instant::now() + Duration::from_secs(wait)));
        }
        self.dark.0
    }

    fn fit(&mut self, w: u32, h: u32) -> Result<(u32, u32), String> {
        if !self.x11 {
            return Err("only possible in an X11 session".into());
        }
        let _: Option<()> = self.shell("Remember", &());
        let (w, h) = (w & !1, h & !1);
        let busy = self.session.as_ref().is_some_and(mutter::pause);
        self.fit_drawn(w, h, 2, busy).or_else(|| self.fit_drawn(w, h, 1, busy)).map_or_else(|| xrandr::fit(w, h), Ok)
    }

    fn unfit(&mut self) -> Result<(), String> {
        if self.x11 {
            xrandr::restore()?;
            if let Some(c) = &self.session {
                mutter::resume(c);
            }
            let _: Option<()> = self.shell("Home", &());
        }
        Ok(())
    }
}

// ------------------------------------------------------------------ pictures

/// Takes the pictures one after the other, on a connection of its own, so that
/// nothing else waits for them.
fn photographer() -> Sender<(Picture, OnPicture)> {
    let (tx, rx) = channel::<(Picture, OnPicture)>();
    std::thread::spawn(move || {
        let bus = Builder::session().and_then(|b| b.method_timeout(Duration::from_secs(5)).build());
        let Ok(bus) = bus else { return };
        for (what, out) in rx {
            let (all, side) = match what {
                Picture::Windows(all, side) => (all, side),
                Picture::Desktop => (vec![0], 900),
            };
            for n in all {
                let png: zbus::Result<Vec<u8>> =
                    call(&bus, SHELL, SHELL_PATH, SHELL, "Picture", &(n as u32, side));
                if let Some((w, h, jpg)) = png.ok().and_then(|p| to_jpeg(&p)) {
                    out(n, w, h, jpg);
                }
            }
        }
    });
    tx
}

/// Much smaller, and GNOME can't make them.
fn to_jpeg(png: &[u8]) -> Option<(u32, u32, Vec<u8>)> {
    let mut read = png::Decoder::new(std::io::Cursor::new(png)).read_info().ok()?;
    let mut px = vec![0; read.output_buffer_size()];
    let is = read.next_frame(&mut px).ok()?;
    let color = match (is.color_type, is.bit_depth) {
        (png::ColorType::Rgba, png::BitDepth::Eight) => jpeg_encoder::ColorType::Rgba,
        (png::ColorType::Rgb, png::BitDepth::Eight) => jpeg_encoder::ColorType::Rgb,
        _ => return None,
    };
    let mut jpg = vec![];
    jpeg_encoder::Encoder::new(&mut jpg, 65)
        .encode(&px, is.width.try_into().ok()?, is.height.try_into().ok()?, color)
        .ok()?;
    Some((is.width, is.height, jpg))
}

// ------------------------------------------------------------- accessibility

/// Follows the focus on the accessibility bus.
#[derive(Clone)]
struct A11y {
    bus: Connection,
    last: Arc<Mutex<Option<(String, String)>>>,
    /// Process of the app looked at last, and its root if it is one of GTK 4's.
    gtk4: Arc<Mutex<Option<(i32, Option<(String, OwnedObjectPath)>)>>>,
}

struct Field<'a> {
    bus: &'a Connection,
    at: (String, String),
    kind: Kind,
}

impl A11y {
    fn start(session: &Connection) -> zbus::Result<A11y> {
        // GTK, Qt, Firefox and Chromium only report the focus while this is on.
        let on = zbus::zvariant::Value::from(true);
        let _: zbus::Result<()> = call(
            session, "org.a11y.Bus", "/org/a11y/bus", "org.freedesktop.DBus.Properties", "Set",
            &("org.a11y.Status", "IsEnabled", on),
        );
        let address: String =
            call(session, "org.a11y.Bus", "/org/a11y/bus", "org.a11y.Bus", "GetAddress", &())?;
        let connect = || {
            // A stuck app must not hold up the phone.
            Builder::address(address.as_str())?.method_timeout(Duration::from_millis(400)).build()
        };
        let events = connect()?;
        let _: () = call(
            &events, "org.a11y.atspi.Registry", "/org/a11y/atspi/registry",
            "org.a11y.atspi.Registry", "RegisterEvent", &("object:state-changed:focused",),
        )?;
        let rule = "type='signal',interface='org.a11y.atspi.Event.Object',member='StateChanged',arg0='focused'";
        let signals = MessageIterator::for_match_rule(rule, &events, None)?;
        let last = Arc::new(Mutex::new(None));
        let seen = last.clone();
        std::thread::spawn(move || {
            for m in signals.flatten() {
                let body = m.body();
                // (name, on, 0, value, extra); what `extra` is changed over the years.
                type Now = (String, i32, i32, OwnedValue, HashMap<String, OwnedValue>);
                type Before = (String, i32, i32, OwnedValue, (String, OwnedObjectPath));
                let on = body.deserialize::<Now>().map(|b| b.1)
                    .or_else(|_| body.deserialize::<Before>().map(|b| b.1));
                let h = m.header();
                let (Some(from), Some(path)) = (h.sender(), h.path()) else { continue };
                if on.is_ok_and(|on| on == 1) {
                    *seen.lock().unwrap() = Some((from.to_string(), path.to_string()));
                }
            }
            eprintln!("duohelper: lost the accessibility service");
            std::process::exit(1); // systemd starts us again
        });
        Ok(A11y { bus: connect()?, last, gtk4: Arc::default() })
    }

    /// Chromium and Electron apps report nothing until someone asks one of their
    /// windows for its attributes.
    fn wake(&self, pid: i32) {
        let root = OwnedObjectPath::try_from(A11Y_ROOT).unwrap();
        for app in self.children(&("org.a11y.atspi.Registry".into(), root)) {
            if self.pid(&app.0) != Some(pid) {
                continue;
            }
            for w in self.children(&app) {
                let _: zbus::Result<HashMap<String, String>> =
                    call(&self.bus, &w.0, w.1.as_str(), A11Y_ACCESSIBLE, "GetAttributes", &());
            }
        }
    }

    fn pid(&self, bus_name: &str) -> Option<i32> {
        let name = BusName::try_from(bus_name).ok()?;
        let bus = zbus::blocking::fdo::DBusProxy::new(&self.bus).ok()?;
        Some(bus.get_connection_unix_process_id(name).ok()? as i32)
    }

    /// The focused control, if the front window's app told us.
    fn focused(&self, shell: Option<ShellFocus>) -> Option<Field<'_>> {
        let last = self.last.lock().unwrap().clone();
        let last = last.filter(|at| shell.is_none_or(|s| self.pid(&at.0) == Some(s.0)));
        let named = last.map(|at| self.field(at)).filter(|f| f.has(STATE_FOCUSED));
        let mut f = named.or_else(|| self.gtk4_field(shell?).map(|at| self.field(at)))?;
        let state = f.state();
        let has = |bit: u32| state & (1 << bit) != 0;
        let role = f.call::<_, u32>(A11Y_ACCESSIBLE, "GetRole", &());
        let (terminal, secret) = (role == Some(ROLE_TERMINAL), role == Some(ROLE_PASSWORD));
        let text = has(STATE_EDITABLE) || terminal;
        let line = text && !terminal && (secret || !has(STATE_FOCUSED) || has(STATE_SINGLE_LINE) && !has(STATE_MULTI_LINE));
        f.kind = Kind { text, line, secret, terminal };
        Some(f)
    }

    fn field(&self, at: (String, String)) -> Field<'_> {
        Field { bus: &self.bus, at, kind: Kind::default() }
    }

    /// GTK 4 doesn't say what had the focus from the start, and never when a field
    /// of one line gets it (4.14). If nothing else has it, it is the one on show,
    /// or the one under the pointer.
    fn gtk4_field(&self, (pid, _, _, pointer, window): ShellFocus) -> Option<(String, String)> {
        let app = {
            let mut known = self.gtk4.lock().unwrap();
            if known.as_ref().is_none_or(|k| k.0 != pid) {
                let root = OwnedObjectPath::try_from(A11Y_ROOT).unwrap();
                let apps = self.children(&("org.a11y.atspi.Registry".into(), root));
                let app = apps.into_iter().find(|a| self.pid(&a.0) == Some(pid));
                let app = app.filter(|a| {
                    let f = self.field((a.0.clone(), A11Y_ROOT.into()));
                    f.is_gtk() && f.about("Version").starts_with('4')
                });
                *known = Some((pid, app));
            }
            known.as_ref()?.1.clone()?
        };
        let state = |at: &(String, OwnedObjectPath)| self.field((at.0.clone(), at.1.to_string())).state();
        let on = |s: u32, bit: u32| s & (1 << bit) != 0;
        let mut look = self.children(&app);
        look.retain(|w| on(state(w), STATE_ACTIVE));
        look = look.iter().flat_map(|w| self.children(w)).collect();
        let (mut found, mut seen) = (vec![], 0);
        while let Some(at) = look.pop() {
            seen += 1;
            let s = state(&at);
            if seen > 500 {
                break;
            } else if !on(s, STATE_SHOWING) {
                continue;
            } else if on(s, STATE_FOCUSED) {
                return Some((at.0, at.1.to_string()));
            } else if on(s, STATE_EDITABLE) && !on(s, STATE_MULTI_LINE) {
                found.push((at.0, at.1.to_string()));
            } else {
                look.extend(self.children(&at));
            }
        }
        if found.len() > 1 {
            // In points, and the pointer in pixels: 1 or 2 of them.
            let (x, y) = (pointer.0 - window.0, pointer.1 - window.1);
            found.retain(|at| {
                let r = self.field(at.clone()).extents(COORDS_WINDOW);
                r.is_some_and(|r| [1, 2].iter().any(|k| {
                    (r.0..r.0 + r.2).contains(&(x / k)) && (r.1..r.1 + r.3).contains(&(y / k))
                }))
            });
        }
        found.pop()
    }

    fn children(&self, of: &(String, OwnedObjectPath)) -> Vec<(String, OwnedObjectPath)> {
        call(&self.bus, &of.0, of.1.as_str(), A11Y_ACCESSIBLE, "GetChildren", &()).unwrap_or_default()
    }
}

impl Field<'_> {
    fn call<B, R>(&self, iface: &str, method: &str, body: &B) -> Option<R>
    where
        B: serde::Serialize + DynamicType,
        R: serde::de::DeserializeOwned + Type,
    {
        call(self.bus, &self.at.0, &self.at.1, iface, method, body).ok()
    }

    fn state(&self) -> u32 {
        let s: Option<Vec<u32>> = self.call(A11Y_ACCESSIBLE, "GetState", &());
        s.and_then(|s| s.first().copied()).unwrap_or(0)
    }

    fn has(&self, bit: u32) -> bool {
        self.state() & (1 << bit) != 0
    }

    /// Something about its app.
    fn about(&self, what: &str) -> String {
        let v: zbus::Result<OwnedValue> = call(
            self.bus, &self.at.0, A11Y_ROOT, "org.freedesktop.DBus.Properties", "Get",
            &("org.a11y.atspi.Application", what),
        );
        v.ok().and_then(|n| String::try_from(n).ok()).unwrap_or_default()
    }

    fn is_gtk(&self) -> bool {
        let name = self.about("ToolkitName").to_lowercase();
        name.starts_with("gtk") || name.starts_with("gail")
    }

    fn extents(&self, coords: u32) -> Option<(i32, i32, i32, i32)> {
        let (r,): ((i32, i32, i32, i32),) = self.call(A11Y_COMPONENT, "GetExtents", &(coords,))?;
        (r.2 > 0 && r.3 > 0).then_some(r)
    }
}

// -------------------------------------------------------------------- typing

struct LinuxFields {
    bus: Connection,
    a11y: A11y,
    x11: bool,
}

impl LinuxFields {
    fn shell<B, R>(&self, method: &str, body: &B) -> Option<R>
    where
        B: serde::Serialize + DynamicType,
        R: serde::de::DeserializeOwned + Type,
    {
        call(&self.bus, SHELL, SHELL_PATH, SHELL, method, body).ok()
    }

    fn field(&self, id: &(String, String)) -> Field<'_> {
        Field { bus: &self.a11y.bus, at: id.clone(), kind: Kind::default() }
    }

    fn key(&self, keysym: u32, held: Held, times: i32) {
        let bits = u32::from(held.shift) | u32::from(held.ctrl) << 1 | u32::from(held.alt) << 2;
        let _: Option<()> = self.shell("Key", &(keysym, bits, times.unsigned_abs()));
    }
}

impl Fields for LinuxFields {
    type Id = (String, String);

    /// GNOME switches our extension off then.
    fn locked(&mut self) -> bool {
        self.shell::<_, ShellFocus>("Focus", &()).is_none()
    }

    fn focused(&mut self) -> (Option<Self::Id>, Kind) {
        let Some(shell) = self.shell::<_, ShellFocus>("Focus", &()) else {
            return (None, Kind::default());
        };
        let (_, text, in_shell, ..) = shell;
        // GNOME's own search field and the like.
        let Some(f) = self.a11y.focused(Some(shell)).filter(|_| !in_shell) else {
            return (None, Kind { text, line: text && in_shell, ..Kind::default() });
        };
        (Some(f.at), f.kind)
    }

    fn place(&mut self) -> (String, String) {
        let (app, n, _): (String, u32, bool) = self.shell("Front", &()).unwrap_or_default();
        let all: Option<(String, Vec<(String, String)>)> = self.shell("Apps", &());
        let name = all.and_then(|a| a.1.into_iter().find(|a| a.0 == app)).map(|a| a.1);
        (name.unwrap_or_default(), n.to_string())
    }

    fn text(&mut self, id: &Self::Id) -> Option<String> {
        // -1 means to the end, but gets nothing from a GTK 4 field of one line.
        let n = self.length(id)? as i32;
        self.field(id).call(A11Y_TEXT, "GetText", &(0i32, n))
    }

    fn length(&mut self, id: &Self::Id) -> Option<usize> {
        let get = ("org.freedesktop.DBus.Properties", "Get", &(A11Y_TEXT, "CharacterCount"));
        let n: OwnedValue = self.field(id).call(get.0, get.1, get.2)?;
        i32::try_from(n).ok()?.try_into().ok()
    }

    fn selection(&mut self, id: &Self::Id) -> Option<(usize, usize)> {
        let f = self.field(id);
        if f.call::<_, i32>(A11Y_TEXT, "GetNSelections", &()).unwrap_or(0) > 0 {
            let (a, b): (i32, i32) = f.call(A11Y_TEXT, "GetSelection", &0i32)?;
            return Some((a.min(b).try_into().ok()?, a.max(b).try_into().ok()?));
        }
        let get = ("org.freedesktop.DBus.Properties", "Get", &(A11Y_TEXT, "CaretOffset"));
        let at: OwnedValue = f.call(get.0, get.1, get.2)?;
        let at = i32::try_from(at).ok()?.try_into().ok()?;
        Some((at, at))
    }

    fn select(&mut self, id: &Self::Id, from: usize, to: usize) -> bool {
        let (f, a, b) = (self.field(id), from as i32, to as i32);
        if a == b {
            // Some keep what was selected otherwise.
            let _: Option<bool> = f.call(A11Y_TEXT, "RemoveSelection", &0i32);
            return f.call(A11Y_TEXT, "SetCaretOffset", &a).unwrap_or(false);
        }
        f.call(A11Y_TEXT, "SetSelection", &(0i32, a, b)).unwrap_or(false)
            || f.call(A11Y_TEXT, "AddSelection", &(a, b)).unwrap_or(false)
    }

    /// Not in Chrome.
    fn replace(&mut self, id: &Self::Id, from: usize, to: usize, with: &str) -> bool {
        let f = self.field(id);
        let cut = || f.call(A11Y_EDITABLE, "DeleteText", &(from as i32, to as i32)).unwrap_or(false);
        let put = || f.call(A11Y_EDITABLE, "InsertText", &(from as i32, with, with.len() as i32)).unwrap_or(false);
        (to == from || cut()) && (with.is_empty() || put())
    }

    fn set(&mut self, id: &Self::Id, text: &str) {
        let _: Option<bool> = self.field(id).call(A11Y_EDITABLE, "SetTextContents", &text);
    }

    fn refocus(&mut self, id: &Self::Id) {
        let _: Option<bool> = self.field(id).call(A11Y_COMPONENT, "GrabFocus", &());
    }

    fn caret(&mut self, id: &Self::Id) -> Option<[f64; 4]> {
        let (.., window): ShellFocus = self.shell("Focus", &())?;
        let (at, n) = (self.selection(id)?.1, self.length(id)?);
        let f = self.field(id);
        let gtk = f.is_gtk();
        let k = if self.x11 && gtk { self.shell("Scale", &()).unwrap_or(1).max(1) } else { 1 };
        let on = |at: usize, coords: u32| -> Option<Box4> {
            let (x, y, w, h): Box4 = f.call(A11Y_TEXT, "GetCharacterExtents", &(at as i32, coords))?;
            let (ox, oy) = if coords == COORDS_WINDOW { (window.0, window.1) } else { (0, 0) };
            let r = (x * k + ox, y * k + oy, w * k, h * k);
            let inside = r.0 >= window.0 - 8 && r.0 <= window.0 + window.2 && r.1 >= window.1 - 8 && r.1 <= window.1 + window.3;
            (inside && r.3 > 2 && r.3 < 400 * k).then_some(r)
        };
        let order = if self.x11 && !gtk { [COORDS_SCREEN, COORDS_WINDOW] } else { [COORDS_WINDOW, COORDS_SCREEN] };
        let r = order.into_iter().find_map(|c| {
            // At the end of the text: behind the last letter.
            on(at, c).filter(|_| at < n).or_else(|| on(at.checked_sub(1)?, c).map(|r| (r.0 + r.2, r.1, 0, r.3)))
        })?;
        let (s, ..): ShellRoom = self.shell("Room", &())?;
        let part = |v: i32, of: i32| f64::from(v) / f64::from(of.max(1));
        Some([part(r.0 - s.0, s.2), part(r.1 - s.1, s.3), part(k, s.2), part(r.3, s.3)])
    }

    fn press(&mut self, key: Key, held: Held) {
        // Keysyms.
        const HOME: u32 = 0xff50;
        const LEFT: u32 = 0xff51;
        const UP: u32 = 0xff52;
        const RIGHT: u32 = 0xff53;
        const DOWN: u32 = 0xff54;
        const END: u32 = 0xff57;
        let ctrl = Held { ctrl: true, ..Held::default() };
        match key {
            Key::Enter => self.key(0xff0d, held, 1),
            Key::Delete => self.key(0xffff, held, 1),
            Key::Backspace => self.key(0xff08, held, 1),
            Key::SelectAll => self.key(0x61, ctrl, 1),
            Key::Arrow(x, y) => {
                // With ⌘ a Mac goes to the end of the line, or of the text.
                let far = |v: i32| if v < 0 { HOME } else { END };
                if y != 0 && held.cmd {
                    self.key(far(y), Held { ctrl: true, ..held }, 1);
                } else if y != 0 {
                    self.key(if y < 0 { UP } else { DOWN }, held, y);
                }
                if x != 0 && held.cmd {
                    self.key(far(x), held, 1);
                } else if x != 0 {
                    self.key(if x < 0 { LEFT } else { RIGHT }, held, x);
                }
            }
        }
    }

    fn write(&mut self, text: &str) {
        let _: Option<()> = self.shell("Type", &text);
    }

    fn paste(&mut self, text: &str, terminal: bool) {
        let _: Option<()> = self.shell("Paste", &(text, terminal));
    }
}

// --------------------------------------------------------------------- scale

/// GNOME's `scaling-factor`: 0 (pick one that suits the monitor) or how many
/// times bigger to draw everything.
mod scale {
    use super::*;

    const KEY: [&str; 2] = ["org.gnome.desktop.interface", "scaling-factor"];

    fn note() -> Option<PathBuf> {
        Some(state_folder()?.join("duohelper-scale"))
    }

    fn set(to: &str) {
        let _ = Command::new("gsettings").arg("set").args(KEY).arg(to).status();
    }

    /// Makes it `k` and says what it was.
    pub fn borrow(k: u32) -> Option<String> {
        let out = Command::new("gsettings").arg("get").args(KEY).output().ok().filter(|o| o.status.success())?;
        // "uint32 0"
        let was = String::from_utf8(out.stdout).ok()?.split_whitespace().last()?.to_string();
        std::fs::write(note()?, &was).ok()?;
        set(&k.to_string());
        Some(was)
    }

    pub fn give_back(was: &str) {
        set(was);
        let _ = note().map(std::fs::remove_file);
    }

    /// If we were killed in between.
    pub fn tidy() {
        if let Some(was) = note().and_then(|n| std::fs::read_to_string(n).ok()) {
            give_back(was.trim());
        }
    }
}

// -------------------------------------------------------------------- mutter

/// GNOME's own view of its screens, and Ubuntu's "Fractional Scaling" in it (125 %,
/// 150 %; X11 only). With that on, GNOME works out how big to draw from how the
/// picture is stretched, and takes the phone's odd shape for a scale: four times as
/// big, also after the phone has gone. So it is off while a phone is there.
mod mutter {
    use super::*;
    use zbus::zvariant::Value;

    type Spec = (String, String, String, String);
    type Mode = (String, i32, i32, f64, f64, Vec<f64>, HashMap<String, OwnedValue>);
    type Monitor = (Spec, Vec<Mode>, HashMap<String, OwnedValue>);
    type Logical = (i32, i32, f64, u32, bool, Vec<Spec>, HashMap<String, OwnedValue>);
    type State = (u32, Vec<Monitor>, Vec<Logical>, HashMap<String, OwnedValue>);
    /// x, y, scale, rotation, main one, and its monitors by connector and mode.
    type Screen = (i32, i32, f64, u32, bool, Vec<(String, String)>);

    const TO: &str = "org.gnome.Mutter.DisplayConfig";
    const PATH: &str = "/org/gnome/Mutter/DisplayConfig";
    const KEY: [&str; 2] = ["org.gnome.mutter", "experimental-features"];
    const FEATURE: &str = "x11-randr-fractional-scaling";
    /// Layout mode "drawn twice as big, then shrunk".
    const SHRUNK: u32 = 3;

    fn state(c: &Connection) -> Option<State> {
        call(c, TO, PATH, TO, "GetCurrentState", &()).ok()
    }

    /// How many times as big everything is drawn.
    pub fn drawn(c: &Connection) -> Option<i32> {
        state(c)?.3.get("legacy-ui-scaling-factor")?.try_into().ok()
    }

    fn shrunk(s: &State) -> bool {
        s.3.get("layout-mode").and_then(|v| u32::try_from(v).ok()) == Some(SHRUNK)
    }

    /// In the state folder, because the setting outlives the login session.
    fn note() -> Option<PathBuf> {
        Some(state_folder()?.join("duohelper-fractional"))
    }

    fn screens(s: &State) -> Vec<Screen> {
        let mode = |spec: &Spec| {
            let m = s.1.iter().find(|m| m.0 == *spec)?;
            let is = |m: &&Mode| m.6.get("is-current").and_then(|v| bool::try_from(v).ok()) == Some(true);
            Some((spec.0.clone(), m.1.iter().find(is)?.0.clone()))
        };
        s.2.iter().map(|l| (l.0, l.1, l.2, l.3, l.4, l.5.iter().filter_map(mode).collect())).collect()
    }

    fn set(features: &str) {
        let _ = Command::new("gsettings").arg("set").args(KEY).arg(features).status();
    }

    /// The setting's list without that one, as gsettings writes it.
    pub fn without(features: &str) -> String {
        let list = features.trim_start_matches("@as ").trim_matches(['[', ']']);
        let left: Vec<&str> = list.split(',').map(str::trim)
            .filter(|f| !f.is_empty() && f.trim_matches(['\'', '"']) != FEATURE).collect();
        format!("[{}]", left.join(", "))
    }

    /// Before the screen becomes the phone's. Whether there was something to do.
    pub fn pause(c: &Connection) -> bool {
        let Some(s) = state(c).filter(shrunk) else { return false };
        let out = Command::new("gsettings").arg("get").args(KEY).output().ok().filter(|o| o.status.success());
        let (Some(out), Some(note)) = (out, note()) else { return false };
        let was = String::from_utf8_lossy(&out.stdout).trim().to_string();
        // One that is there already is from before the phone.
        if !note.exists() && std::fs::write(note, serde_json::json!([was, screens(&s)]).to_string()).is_err() {
            return false;
        }
        set(&without(&was));
        if !within(3000, || state(c).is_some_and(|s| !shrunk(&s))) {
            eprintln!("duohelper: GNOME kept its fractional scaling");
        }
        // It changes the screen once more by itself.
        std::thread::sleep(Duration::from_millis(500));
        true
    }

    /// The normal screens are back: with the scale they had.
    pub fn resume(c: &Connection) {
        let Some(note) = note() else { return };
        let Ok(text) = std::fs::read_to_string(&note) else { return };
        if let Ok((was, screens)) = serde_json::from_str::<(String, Vec<Screen>)>(&text) {
            set(&was);
            within(3000, || state(c).as_ref().is_some_and(shrunk));
            if let Err(e) = apply(c, &screens) {
                eprintln!("duohelper: the screen's own scale didn't come back: {e}");
            }
        }
        let _ = std::fs::remove_file(note);
    }

    fn apply(c: &Connection, screens: &[Screen]) -> Result<(), String> {
        let now = state(c).ok_or("GNOME doesn't answer")?;
        let none = HashMap::<String, Value>::new;
        let screens: Vec<_> = screens.iter().map(|(x, y, scale, turned, main, monitors)| {
            (*x, *y, *scale, *turned, *main, monitors.iter().map(|(name, mode)| (name, mode, none())).collect::<Vec<_>>())
        }).collect();
        // 1: until the next change. What the user chose for good is saved already.
        let how = HashMap::from([("layout-mode", Value::from(SHRUNK))]);
        call::<_, ()>(c, TO, PATH, TO, "ApplyMonitorsConfig", &(now.0, 1u32, screens, how)).map_err(|e| e.to_string())
    }

    #[cfg(test)]
    mod tests {
        #[test]
        fn takes_only_the_fractional_scaling_out() {
            let w = super::without;
            assert_eq!(w("['x11-randr-fractional-scaling']"), "[]");
            assert_eq!(w("['a', 'x11-randr-fractional-scaling', 'b-c']"), "['a', 'b-c']");
            assert_eq!(w("@as []"), "[]");
        }
    }
}

// -------------------------------------------------------------------- xrandr

mod xrandr {
    use super::*;

    /// A connected output that is switched on.
    #[derive(Clone, Debug, PartialEq)]
    pub struct Output {
        pub name: String,
        pub primary: bool,
        /// Position and size on the desktop.
        pub x: i32,
        pub y: i32,
        pub w: u32,
        pub h: u32,
        pub rotation: String,
        pub mode: String,
        pub rate: String,
    }

    pub fn query() -> Result<Vec<Output>, String> {
        Ok(parse(&run(&["--query".into()])?))
    }

    /// DP-1 connected primary 2560x1440+0+0 left (normal left ...) 597mm x 336mm
    ///    2560x1440     59.95*+  ...
    pub fn parse(text: &str) -> Vec<Output> {
        let mut out: Vec<Output> = vec![];
        let mut on = false;
        for line in text.lines() {
            if !line.starts_with(' ') {
                let head = line.split('(').next().unwrap_or_default();
                let words: Vec<&str> = head.split_whitespace().collect();
                let place = words.iter().find_map(|w| geometry(w));
                on = words.get(1) == Some(&"connected") && place.is_some();
                let Some((w, h, x, y)) = place.filter(|_| on) else { continue };
                let rotation = words.iter().find(|w| ["left", "right", "inverted"].contains(w));
                out.push(Output {
                    name: words[0].into(),
                    primary: words.contains(&"primary"),
                    x, y, w, h,
                    rotation: rotation.unwrap_or(&"normal").to_string(),
                    mode: String::new(),
                    rate: String::new(),
                });
            } else if let (true, Some(o)) = (on, out.last_mut()) {
                let mut words = line.split_whitespace();
                let mode = words.next().unwrap_or_default();
                if let Some(rate) = words.find(|w| w.contains('*')) {
                    o.mode = mode.into();
                    o.rate = rate.trim_end_matches(['*', '+']).into();
                }
            }
        }
        out
    }

    fn geometry(s: &str) -> Option<(u32, u32, i32, i32)> {
        let (size, pos) = s.split_once('+')?;
        let (w, h) = size.split_once('x')?;
        let (x, y) = pos.split_once('+')?;
        Some((w.parse().ok()?, h.parse().ok()?, x.parse().ok()?, y.parse().ok()?))
    }

    fn run(args: &[String]) -> Result<String, String> {
        let r = Command::new("xrandr").args(args).env("LC_ALL", "C").output()
            .map_err(|e| format!("can't run xrandr: {e}"))?;
        if !r.status.success() {
            return Err(String::from_utf8_lossy(&r.stderr).trim().to_string());
        }
        Ok(String::from_utf8_lossy(&r.stdout).into_owned())
    }

    /// The xrandr command that brings the normal screens back. In the runtime
    /// folder, so it outlives us but not the login session.
    fn saved() -> PathBuf {
        std::env::var_os("XDG_RUNTIME_DIR").map_or_else(std::env::temp_dir, PathBuf::from)
            .join("duohelper-screens")
    }

    pub fn restore_args(outputs: &[Output]) -> Vec<String> {
        let mut a: Vec<String> = vec![];
        for o in outputs {
            for s in ["--output", &o.name, "--mode", &o.mode, "--rate", &o.rate, "--rotate", &o.rotation, "--pos"] {
                a.push(s.into());
            }
            a.push(format!("{}x{}", o.x, o.y));
            // As it was, also for a screen the desktop itself scales (125 %).
            let sideways = o.rotation == "left" || o.rotation == "right";
            let (w, h) = if sideways { (o.h, o.w) } else { (o.w, o.h) };
            if o.mode == format!("{w}x{h}") {
                a.extend(["--scale".into(), "1x1".into()]);
            } else {
                a.extend(["--scale-from".into(), format!("{}x{}", o.w, o.h)]);
            }
            if o.primary {
                a.push("--primary".into());
            }
        }
        a
    }

    fn main_index(outputs: &[Output]) -> usize {
        outputs.iter().position(|o| o.primary).unwrap_or(0)
    }

    /// `size` is how the main screen gets there: `--scale-from` or `--mode`.
    pub fn fit_args(outputs: &[Output], size: [&str; 2]) -> Vec<String> {
        let main = main_index(outputs);
        let mut a: Vec<String> = vec![];
        for (i, o) in outputs.iter().enumerate() {
            a.extend(["--output".into(), o.name.clone()]);
            if i == main {
                a.extend(["--rotate", "normal", "--pos", "0x0", "--primary"].map(String::from));
                a.extend(size.map(String::from));
            } else {
                a.push("--off".into());
            }
        }
        a
    }

    /// A mode of up to 60 Hz with the usual short blanking.
    fn new_mode_args(w: u32, h: u32) -> Vec<String> {
        // No more than old virtual screens allow. The rate means nothing to them.
        let clock = (f64::from(w + 160) * f64::from(h + 40) * 60.0 / 1e6).min(240.0);
        let mut a = vec!["--newmode".into(), format!("{w}x{h}"), format!("{clock:.2}")];
        a.extend([w, w + 48, w + 80, w + 160, h, h + 3, h + 9, h + 40].map(|n| n.to_string()));
        a
    }

    pub fn fit(w: u32, h: u32) -> Result<(u32, u32), String> {
        let now = query()?;
        if now.is_empty() {
            return Err("no active screen".into());
        }
        if !saved().exists() {
            std::fs::write(saved(), restore_args(&now).join("\n")).map_err(|e| e.to_string())?;
        }
        let size = format!("{w}x{h}");
        if run(&fit_args(&now, ["--scale-from", &size])).is_err() {
            // Virtual screens can't stretch a picture but take any mode.
            let output = now[main_index(&now)].name.clone();
            let _ = run(&new_mode_args(w, h)); // fails if we made it before
            let made = run(&["--addmode".into(), output, size.clone()]).and_then(|_| {
                // The desktop may be busy with the change before this one.
                let go = || run(&fit_args(&now, ["--mode", &size]));
                go().or_else(|_| {
                    std::thread::sleep(Duration::from_millis(400));
                    go()
                })
            });
            if let Err(e) = made {
                restore()?;
                return Err(e);
            }
        }
        let got = query()?;
        got.first().map(|o| (o.w, o.h)).ok_or("the screen went away".into())
    }

    /// Any other size for a moment.
    pub fn nudge(w: u32, h: u32) {
        let _ = query().and_then(|now| run(&fit_args(&now, ["--scale-from", &format!("{w}x{h}")])));
    }

    pub fn restore() -> Result<(), String> {
        let Ok(args) = std::fs::read_to_string(saved()) else { return Ok(()) };
        run(&args.lines().map(String::from).collect::<Vec<_>>()).or_else(|_| {
            // Virtual screens refuse even "not scaled".
            let plain = args.replace("--scale\n1x1\n", "");
            run(&plain.lines().map(String::from).collect::<Vec<_>>())
        })?;
        std::fs::remove_file(saved()).map_err(|e| e.to_string())
    }

    #[cfg(test)]
    mod tests {
        use super::*;

        const TWO: &str = "Screen 0: minimum 8 x 8, current 4000 x 2560, maximum 32767 x 32767
HDMI-0 connected 1440x2560+2560+0 left (normal left inverted right x axis y axis) 597mm x 336mm
   2560x1440     59.95*+  74.97
   1920x1080     60.00    59.94
DP-0 connected primary 2560x1440+0+0 (normal left inverted right x axis y axis) 597mm x 336mm
   2560x1440     59.95 + 143.91*
DP-1 disconnected (normal left inverted right x axis y axis)
DP-2 connected (normal left inverted right x axis y axis)
   1920x1080     60.00 +
";

        #[test]
        fn reads_the_active_outputs() {
            let o = parse(TWO);
            assert_eq!(o.iter().map(|o| o.name.as_str()).collect::<Vec<_>>(), ["HDMI-0", "DP-0"]);
            assert_eq!((o[0].rotation.as_str(), o[0].x, o[0].rate.as_str()), ("left", 2560, "59.95"));
            assert_eq!((o[1].primary, o[1].mode.as_str(), o[1].rate.as_str()), (true, "2560x1440", "143.91"));
        }

        #[test]
        fn fits_the_main_screen_and_switches_the_rest_off() {
            assert_eq!(
                fit_args(&parse(TWO), ["--scale-from", "1002x1426"]).join(" "),
                "--output HDMI-0 --off --output DP-0 --rotate normal --pos 0x0 --primary --scale-from 1002x1426"
            );
            assert_eq!(
                restore_args(&parse(TWO)[1..]).join(" "),
                "--output DP-0 --mode 2560x1440 --rate 143.91 --rotate normal --pos 0x0 --scale 1x1 --primary"
            );
        }
    }
}
