//! Where the toolbar of the front window is, and what is in it: the phone shows
//! that part of the picture bigger. Like DuoDisplay's Toolbar.swift. The apps
//! don't say what their toolbar is, so it is found from the controls at the top
//! of the window: the rows of them there, one right below the other.

use crate::desk::Rect;
pub use crate::typing::OnAnswer;
use serde_json::{json, Value};
use std::sync::mpsc::{channel, Sender};
use std::time::{Duration, Instant};

/// How far down from the top of a window its toolbar can go, in points. The
/// highest are the File Explorer's: tabs, address and commands.
pub const STRIP: f64 = 140.0;
/// More room than this between two rows, and the second isn't the toolbar's.
const GAP: f64 = 16.0;

#[derive(Clone, Debug, PartialEq)]
pub enum Kind {
    Button,
    Menu,
    Toggle,
    Field,
}

#[derive(Clone, Debug)]
pub struct Tool<I> {
    pub id: I,
    /// Never what was typed into it.
    pub name: String,
    pub kind: Kind,
    pub on: bool,
    pub picked: bool,
    pub at: Rect,
    /// We can press it; else the phone clicks there.
    pub press: bool,
    /// It is in a page: an app that is one from top to bottom, such as Discord.
    pub web: bool,
}

/// The window in front.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Win {
    pub n: i64,
    pub at: Rect,
    pub screen: Rect,
    /// Pixels to a point.
    pub k: f64,
}

/// What a system has to do.
pub trait Toolbars {
    type Id: Clone;
    fn front(&mut self) -> Option<Win>;
    /// The controls in the upper part of it, in any order. Not the window's own.
    fn tools(&mut self, w: &Win) -> Vec<Tool<Self::Id>>;
    /// Only if it still has that name and is there.
    fn press(&mut self, t: &Tool<Self::Id>) -> bool;
}

fn middle(r: &Rect) -> f64 {
    f64::from(r.y) + f64::from(r.h) / 2.0
}

/// The rows that make up the toolbar, each from left to right.
fn rows<I: Clone>(mut all: Vec<Tool<I>>, w: &Win) -> Vec<Vec<Tool<I>>> {
    let k = w.k;
    let top = f64::from(w.at.y);
    // Slivers are for screen readers only.
    all.retain(|t| f64::from(t.at.w.min(t.at.h)) > 8.0 * k && f64::from(t.at.h) < 70.0 * k);
    all.sort_by(|a, b| middle(&a.at).total_cmp(&middle(&b.at)).then(a.at.x.cmp(&b.at.x)));
    let mut rows: Vec<Vec<Tool<I>>> = vec![];
    for t in all {
        match rows.last_mut() {
            Some(r) if middle(&t.at) - middle(&r[0].at) < 12.0 * k => r.push(t),
            _ => rows.push(vec![t]),
        }
    }
    let mut out: Vec<Vec<Tool<I>>> = vec![];
    let mut end = 0.0;
    for mut r in rows {
        let from = f64::from(r.iter().map(|t| t.at.y).min().unwrap_or(0));
        let to = f64::from(r.iter().map(|t| t.at.y + t.at.h).max().unwrap_or(0));
        // Below its first row a page is the app's content: nothing says where
        // the toolbar ends.
        let content = out.first().is_some_and(|f| f[0].web) && r.iter().all(|t| t.web);
        let start = if out.is_empty() { top + 60.0 * k } else { end + GAP * k };
        if from > start || to - top > STRIP * k || content {
            break;
        }
        end = to.max(end);
        r.sort_by_key(|t| t.at.x);
        out.push(r);
    }
    out
}

/// All of it, from one side of the window to the other. A title above it stays
/// out: that only costs height.
fn area<I>(rows: &[Vec<Tool<I>>], w: &Win) -> Option<Rect> {
    let all = || rows.iter().flatten().map(|t| t.at);
    let (first, last) = (all().map(|r| r.y).min()?, all().map(|r| r.y + r.h).max()?);
    let pt = |n: f64| (n * w.k).round() as i32;
    let from = if first - w.at.y > pt(20.0) { first - pt(4.0) } else { w.at.y };
    let to = (last + (first - from).clamp(pt(2.0), pt(8.0))).min(w.at.y + w.at.h);
    Some(Rect::new(w.at.x, from, w.at.w, to - from))
}

fn part(r: Rect, s: Rect) -> Value {
    let p = |a: i32, b: i32| (f64::from(a) / f64::from(b.max(1)) * 100_000.0).round() / 100_000.0;
    json!([p(r.x - s.x, s.w), p(r.y - s.y, s.h), p(r.w, s.w), p(r.h, s.h)])
}

fn place<I: Clone>(tools: Vec<Tool<I>>, w: &Win) -> Value {
    let rows = rows(tools, w);
    let Some(at) = area(&rows, w) else { return json!({"type": "toolbar-at", "n": w.n}) };
    let all = || rows.iter().flatten();
    // Big enough to hit as they are.
    let wide = all().filter(|t| t.kind == Kind::Field && f64::from(t.at.w) >= 90.0 * w.k);
    json!({
        "type": "toolbar-at", "n": w.n, "at": part(at, w.screen), "read": true,
        "skip": wide.map(|t| part(t.at, w.screen)).collect::<Vec<_>>(),
        "count": all().filter(|t| t.kind != Kind::Field).count(),
    })
}

/// Answers the phone one question after the other, on a thread of its own.
pub fn reader<T: Toolbars>(new: impl FnOnce() -> Option<T> + Send + 'static) -> Sender<(Value, OnAnswer)> {
    let (tx, rx) = channel::<(Value, OnAnswer)>();
    std::thread::spawn(move || {
        let Some(t) = new() else { return };
        let mut r = Reader::new(t);
        let mut next = rx.recv().ok();
        while let Some((ask, answer)) = next.take() {
            next = rx.try_recv().ok();
            // A slow app: those looks have piled up.
            let late = ask["cmd"] == "look" && next.as_ref().is_some_and(|n| n.0["cmd"] == "look");
            answer(if late { Value::Null } else { r.handle(&ask) });
            next = next.or_else(|| rx.recv().ok());
        }
    });
    tx
}

struct Reader<T: Toolbars> {
    t: T,
    /// The window and its toolbar, and when that was read.
    known: (Win, Value),
    read: Instant,
    /// When the window came or changed its size.
    changed: Instant,
    misses: u32,
    /// What the phone was sent last.
    last: (u64, Vec<Tool<T::Id>>),
}

impl<T: Toolbars> Reader<T> {
    fn new(t: T) -> Self {
        let now = Instant::now();
        Reader { t, known: Default::default(), read: now, changed: now, misses: 0, last: (0, vec![]) }
    }

    fn handle(&mut self, ask: &Value) -> Value {
        if ask["cmd"] == "look" {
            return self.look();
        }
        if let Some(i) = ask["i"].as_u64() {
            let tool = self.last.1.get(i as usize).filter(|t| {
                ask["id"].as_u64() == Some(self.last.0) && ask["title"] == t.name[..] && t.press
            });
            return json!({"type": "toolbar-press", "ok": tool.cloned().is_some_and(|t| self.t.press(&t))});
        }
        let w = self.t.front();
        let all: Vec<_> = w.map(|w| rows(self.t.tools(&w), &w).into_iter().flatten().collect()).unwrap_or_default();
        let w = w.unwrap_or_default();
        self.last = (self.last.0 + 1, all);
        let items: Vec<Value> = self.last.1.iter().enumerate().map(|(i, t)| {
            let kind = match t.kind {
                Kind::Button => "button",
                Kind::Menu => "menu",
                Kind::Toggle => "toggle",
                Kind::Field => "field",
            };
            let mut v = json!({"i": i, "t": t.name, "k": kind, "on": t.on, "at": part(t.at, w.screen)});
            if t.picked {
                v["sel"] = true.into();
            }
            if !t.press {
                v["click"] = true.into();
            }
            v
        }).collect();
        json!({"type": "toolbar", "ok": !items.is_empty(), "id": self.last.0, "n": w.n, "items": items})
    }

    /// Asked twice a second. The controls are only read when the window is another
    /// one or has another size, a few times after that, and every few seconds.
    fn look(&mut self) -> Value {
        let Some(w) = self.t.front() else {
            self.known = Default::default();
            return json!({"type": "toolbar-at", "n": 0});
        };
        let (was, at) = &self.known;
        let same = was.n == w.n && (was.at.w, was.at.h, was.screen) == (w.at.w, w.at.h, w.screen);
        if same {
            let often = if self.changed.elapsed() < Duration::from_millis(2500) { 900 } else { 4000 };
            if was.at == w.at && self.read.elapsed() < Duration::from_millis(often) {
                return at.clone();
            }
        } else {
            self.changed = Instant::now();
        }
        let now = place(self.t.tools(&w), &w);
        self.read = Instant::now();
        // A busy app answers late or not at all: only believed the third time.
        if same && now["at"].is_null() && !at["at"].is_null() && self.misses < 2 {
            self.misses += 1;
            return at.clone();
        }
        self.misses = 0;
        self.known = (w, now.clone());
        now
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tool(name: &str, kind: Kind, at: [i32; 4]) -> Tool<u8> {
        let [x, y, w, h] = at.map(|n| n * 2);
        Tool { id: 0, name: name.into(), kind, on: true, picked: false, at: Rect::new(x, y, w, h), press: true, web: false }
    }

    /// Of 700 by 1000 points, two pixels each.
    fn win() -> Win {
        Win { n: 7, at: Rect::new(0, 0, 1400, 2000), screen: Rect::new(0, 0, 1400, 2000), k: 2.0 }
    }

    fn high(all: Vec<Tool<u8>>) -> (i32, i32) {
        let a = area(&rows(all, &win()), &win()).unwrap();
        (a.y / 2, (a.y + a.h) / 2)
    }

    #[test]
    fn a_browser() {
        let all = vec![
            tool("Tab", Kind::Toggle, [40, 8, 200, 32]),
            tool("Back", Kind::Button, [8, 46, 32, 32]),
            tool("Address", Kind::Field, [120, 46, 400, 32]),
            tool("Settings", Kind::Menu, [660, 46, 32, 32]),
            tool("A link on the page", Kind::Button, [30, 130, 200, 20]),
        ];
        assert_eq!(high(all.clone()), (0, 86));
        let v = place(all, &win());
        assert_eq!((&v["count"], &v["read"], &v["skip"]), (&json!(3), &json!(true), &json!([[0.17143, 0.046, 0.57143, 0.032]])));
        assert_eq!(v["at"], json!([0.0, 0.0, 1.0, 0.086]));
    }

    #[test]
    fn the_file_explorer_and_an_old_app() {
        let row = |y, h| (0..4).map(move |i| tool("x", Kind::Button, [10 + i * 50, y, 40, h]));
        assert_eq!(high(row(6, 32).chain(row(48, 40)).chain(row(94, 38)).chain(row(136, 25)).collect()), (0, 138));
        // Below its title, without that.
        assert_eq!(high(row(31, 19).collect()), (27, 54));
        // Too far down to be one.
        assert!(rows(row(90, 30).collect(), &win()).is_empty());
    }

    #[test]
    fn an_app_that_is_a_page() {
        let web = |t: Tool<u8>| Tool { web: true, ..t };
        let all = vec![web(tool("Search", Kind::Button, [300, 8, 200, 24])), web(tool("A chat", Kind::Button, [80, 40, 200, 30]))];
        assert_eq!(high(all), (0, 40));
    }

    struct Fake(Vec<Tool<u8>>, i64);
    impl Toolbars for Fake {
        type Id = u8;
        fn front(&mut self) -> Option<Win> {
            (self.1 > 0).then(|| Win { n: self.1, ..win() })
        }
        fn tools(&mut self, _: &Win) -> Vec<Tool<u8>> {
            self.0.clone()
        }
        fn press(&mut self, t: &Tool<u8>) -> bool {
            t.on
        }
    }

    #[test]
    fn asking_and_pressing() {
        let more = tool("More", Kind::Menu, [600, 8, 32, 32]);
        let mut r = Reader::new(Fake(vec![more.clone()], 7));
        assert_eq!(r.handle(&json!({"cmd": "look"}))["n"], 7);
        let v = r.handle(&json!({"cmd": "toolbar"}));
        assert_eq!((&v["ok"], &v["items"][0]["k"], &v["items"][0]["click"]), (&json!(true), &json!("menu"), &Value::Null));
        let mut press = |id: u64, title: &str| r.handle(&json!({"cmd": "toolbar", "id": id, "i": 0, "title": title}))["ok"].clone();
        assert_eq!([press(1, "More"), press(1, "Less"), press(2, "More")], [json!(true), json!(false), json!(false)]);
        // Busy for a moment, or really gone.
        r.t.0.clear();
        r.changed = Instant::now() - Duration::from_secs(60);
        for seen in [true, true, false] {
            r.read = Instant::now() - Duration::from_secs(60);
            assert_eq!(r.look()["at"].is_array(), seen);
        }
        r.t.1 = 0;
        assert_eq!(r.look(), json!({"type": "toolbar-at", "n": 0}));
    }
}
