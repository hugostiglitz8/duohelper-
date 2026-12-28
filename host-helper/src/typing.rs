//! Typing from the phone: its text editor, the space bar cursor, and whether
//! Enter or Escape ends the typing. The same on every system, which only has to
//! say what is in a text field and press keys (`Fields`). Same rules as
//! DuoDisplay's FieldText.swift, without formatting.
//!
//! Text is only read when the phone's editor opens, and forgotten when it
//! closes. A password is never read.

use serde_json::{json, Value};
use std::sync::mpsc::{channel, RecvTimeoutError, Sender};
use std::time::{Duration, Instant};

/// In UTF-16 units, which the phone counts in.
const LONGEST: usize = 60_000;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Kind {
    /// It takes text.
    pub text: bool,
    pub line: bool,
    pub secret: bool,
    /// Its text is what programs printed, and its cursor isn't ours to set.
    pub terminal: bool,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Key {
    Enter,
    Delete,
    Backspace,
    SelectAll,
    Arrow(i32, i32),
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Held {
    pub shift: bool,
    pub alt: bool,
    pub ctrl: bool,
    pub cmd: bool,
}

/// What a system has to do. Places in a text are counted in letters (chars).
pub trait Fields {
    type Id: Clone + PartialEq;
    fn locked(&mut self) -> bool;
    /// The control that has the focus, and what it is. No Id: it is known to take
    /// text (or not), but not which one it is.
    fn focused(&mut self) -> (Option<Self::Id>, Kind);
    /// Name of the app in front, and something that differs for each window.
    fn place(&mut self) -> (String, String);
    fn text(&mut self, id: &Self::Id) -> Option<String>;
    fn length(&mut self, id: &Self::Id) -> Option<usize>;
    /// Only the cursor: both are the same.
    fn selection(&mut self, id: &Self::Id) -> Option<(usize, usize)>;
    fn select(&mut self, id: &Self::Id, from: usize, to: usize) -> bool;
    /// False if the app can't. It may also say it did and do nothing.
    fn replace(&mut self, id: &Self::Id, from: usize, to: usize, with: &str) -> bool;
    fn set(&mut self, id: &Self::Id, text: &str);
    fn refocus(&mut self, id: &Self::Id);
    /// Of the text cursor, in parts of the main screen.
    fn caret(&mut self, id: &Self::Id) -> Option<[f64; 4]>;
    fn press(&mut self, key: Key, held: Held);
    /// Letter by letter.
    fn write(&mut self, text: &str);
    /// Through the clipboard, which gets back what it had.
    fn paste(&mut self, text: &str, terminal: bool);
}

pub type OnAnswer = Box<dyn FnOnce(Value) + Send>;

/// Does what the phone asks one after the other, on a thread of its own, because
/// apps can take their time.
pub fn typist<F: Fields>(fields: impl FnOnce() -> Option<F> + Send + 'static) -> Sender<(Value, OnAnswer)> {
    let (tx, rx) = channel::<(Value, OnAnswer)>();
    std::thread::spawn(move || {
        let Some(f) = fields() else { return };
        let mut t = Typist::new(f);
        loop {
            // The key can beat the question, and take the field with it. So look
            // twice a second for as long as somebody asks things.
            match rx.recv_timeout(Duration::from_millis(500)) {
                Ok((ask, answer)) => {
                    t.asked = Some(Instant::now());
                    if ask["cmd"] != "watch" {
                        answer(t.handle(&ask));
                    }
                }
                Err(RecvTimeoutError::Timeout) => {}
                Err(RecvTimeoutError::Disconnected) => return,
            }
            if t.asked.is_some_and(|a| a.elapsed() < Duration::from_secs(5)) && t.is_line() {
                t.last_line = Some(Instant::now());
            }
        }
    });
    tx
}

struct Open<I> {
    id: u64,
    /// None: it can't be read.
    field: Option<I>,
    secret: bool,
    line: bool,
    terminal: bool,
    /// As it was read.
    text: String,
    place: (String, String),
    /// What went in there already, unchecked.
    put: Option<String>,
}

struct Typist<F: Fields> {
    f: F,
    open: Option<Open<F::Id>>,
    /// The reading before: it still counts, should the field not be readable now.
    before: Option<Open<F::Id>>,
    count: u64,
    asked: Option<Instant>,
    last_line: Option<Instant>,
}

fn pause(ms: u64) {
    std::thread::sleep(Duration::from_millis(ms));
}

fn units(text: &str) -> usize {
    text.encode_utf16().count()
}

fn units_at(text: &str, chars: usize) -> usize {
    text.chars().take(chars).map(char::len_utf16).sum()
}

fn chars_at(text: &str, units: usize) -> usize {
    let mut left = units;
    text.chars().take_while(|c| {
        let ok = left >= c.len_utf16();
        left = left.saturating_sub(c.len_utf16());
        ok
    }).count()
}

/// Pages trade spaces for ones that don't break, and count empty lines and
/// spaces at the end their own way.
fn bare(text: &str) -> String {
    let t = text.replace('\u{a0}', " ").replace("\r\n", "\n");
    let mut out = String::new();
    for c in t.trim_end().chars() {
        if !(c == '\n' && out.ends_with('\n')) {
            out.push(c);
        }
    }
    out
}

/// Whether the letter before goes on here: an emoji can be several chars.
fn joins(t: &[char], i: usize) -> bool {
    let tail = |c: char| matches!(c as u32, 0x300..=0x36f | 0x200d | 0xfe00..=0xfe0f | 0x1f3fb..=0x1f3ff | 0x20e3);
    t.get(i).is_some_and(|c| tail(*c)) || i > 0 && t.get(i - 1).is_some_and(|c| *c == '\u{200d}')
}

/// The part that changed: from, to (in the old one), and what comes there.
fn change(old: &str, new: &str) -> (usize, usize, String) {
    let (o, n): (Vec<char>, Vec<char>) = (old.chars().collect(), new.chars().collect());
    let mut a = o.iter().zip(&n).take_while(|(x, y)| x == y).count();
    let most = o.len().min(n.len()) - a;
    let mut z = o.iter().rev().zip(n.iter().rev()).take(most).take_while(|(x, y)| x == y).count();
    // Whole letters only.
    while a > 0 && (joins(&o, a) || joins(&n, a)) {
        a -= 1;
    }
    while z > 0 && (joins(&o, o.len() - z) || joins(&n, n.len() - z)) {
        z -= 1;
    }
    (a, o.len() - z, n[a..n.len() - z].iter().collect())
}

type Fail = Result<(), &'static str>;

impl<F: Fields> Typist<F> {
    fn new(f: F) -> Self {
        Typist { f, open: None, before: None, count: 0, asked: None, last_line: None }
    }

    fn handle(&mut self, v: &Value) -> Value {
        match v["cmd"].as_str().unwrap_or_default() {
            "enter" => json!({"type": "enter", "done": self.line_lately()}),
            "escape" => json!({"type": "escape", "done": self.escape()}),
            "caret" => {
                let at = self.f.focused().0.and_then(|id| self.f.caret(&id));
                at.map_or(json!({"type": "caret"}), |at| json!({"type": "caret", "at": at}))
            }
            "arrows" => {
                let n = |k: &str| v[k].as_i64().unwrap_or_default().clamp(-100, 100) as i32;
                let held = |k: &str| v["held"].as_array().is_some_and(|h| h.iter().any(|h| h == k));
                let held = Held { shift: held("shift"), alt: held("alt"), ctrl: held("ctrl"), cmd: held("cmd") };
                // Up and down are the old commands there.
                let y = if n("y") != 0 && self.f.focused().1.terminal { 0 } else { n("y") };
                self.f.press(Key::Arrow(n("x"), y), held);
                Value::Null
            }
            "text" => {
                let again = v["again"].as_u64();
                self.before = [self.open.take(), self.before.take()].into_iter().flatten().find(|o| Some(o.id) == again);
                self.read().unwrap_or_else(|why| json!({"type": "text", "ok": false, "why": why}))
            }
            "text-put" => match self.put(v) {
                Ok(()) => {
                    self.open = None;
                    self.before = None;
                    json!({"type": "text-put", "ok": true})
                }
                Err(why) => json!({"type": "text-put", "ok": false, "why": why}),
            },
            _ => Value::Null,
        }
    }

    fn is_line(&mut self) -> bool {
        self.f.locked() || self.f.focused().1.line
    }

    fn line_lately(&mut self) -> bool {
        let now = self.is_line();
        now | self.last_line.take().is_some_and(|t| t.elapsed() < Duration::from_millis(800))
    }

    /// Is the typing over? Yes in a field of one line and in an empty one; else if
    /// there is nothing to type in left.
    fn escape(&mut self) -> bool {
        if self.line_lately() {
            return true;
        }
        let (id, kind) = self.f.focused();
        if id.is_some_and(|id| kind.text && !kind.terminal && self.f.length(&id) == Some(0)) {
            return true;
        }
        pause(350);
        !self.f.focused().1.text
    }

    fn read(&mut self) -> Result<Value, &'static str> {
        if self.f.locked() {
            return Err("locked");
        }
        self.count += 1;
        let place = self.f.place();
        let (id, kind) = self.f.focused();
        let mut m = json!({"type": "text", "ok": true, "id": self.count, "app": place.0});
        if kind.line {
            m["line"] = true.into();
            m["enter"] = true.into();
        }
        let mut open = Open {
            id: self.count, field: None, secret: kind.secret, line: kind.line, terminal: kind.terminal,
            text: String::new(), place, put: None,
        };
        let id = id.filter(|_| kind.text && !kind.terminal);
        if kind.secret && id.is_some() {
            m["secret"] = true.into();
            open.field = id;
            self.open = Some(open);
            return Ok(m);
        }
        let text = id.as_ref().and_then(|id| self.f.text(id));
        // This stands for something that isn't text, such as a picture or a
        // paragraph of its own.
        let Some(text) = text.filter(|t| !t.contains('\u{fffc}')) else {
            m["blind"] = true.into();
            open.secret = false;
            self.open = Some(open);
            return Ok(m);
        };
        let n = units(&text);
        if n > LONGEST {
            return Err("long");
        }
        let sel = id.as_ref().and_then(|id| self.f.selection(id));
        m["sel"] = sel.map_or(json!([n, n]), |(a, b)| json!([units_at(&text, a), units_at(&text, b)]));
        m["text"] = text.as_str().into();
        open.text = text;
        open.field = id;
        self.open = Some(open);
        Ok(m)
    }

    /// Nothing is written if the field isn't as it was when the editor opened,
    /// unless the phone asked and says `over`. Enter is only pressed once the text
    /// is seen in the field and the field still has the focus.
    fn put(&mut self, v: &Value) -> Fail {
        let id = v["id"].as_u64();
        let now = self.open.as_ref().is_some_and(|o| Some(o.id) == id);
        let o = if now { self.open.take() } else { self.before.take_if(|o| Some(o.id) == id) };
        let mut o = o.ok_or("gone")?;
        let r = self.put_it(&mut o, v);
        if now {
            self.open = Some(o);
        } else {
            self.before = Some(o);
        }
        r
    }

    fn put_it(&mut self, o: &mut Open<F::Id>, v: &Value) -> Fail {
        let text = v["text"].as_str().filter(|t| units(t) <= LONGEST * 2).ok_or("gone")?;
        let (over, enter) = (v["over"] == true, v["enter"] == true);
        if self.f.locked() {
            return Err("locked");
        }
        let Some(id) = o.field.clone() else { return self.put_blind(o, text, over, enter) };
        self.back(&id)?;
        if o.secret {
            self.secret(&id, text)?;
        } else {
            self.replace(&id, o, text, over)?;
            // Enter ends it anyway, and moving the cursor would unselect what an
            // address bar adds a moment later.
            if o.line {
                self.holds_only(&id, text, None);
            }
            if let Some(at) = v["at"].as_u64().filter(|_| !(o.line && enter)) {
                let at = chars_at(text, at as usize);
                self.cursor(&id, text, at);
            }
        }
        if !enter {
            return Ok(());
        }
        if o.line && !o.secret {
            return self.send(&id, text);
        }
        pause(60);
        if !o.secret && !self.holds(&id, text) {
            return Err("unsure");
        }
        if !self.here(&id) {
            return Err("enter");
        }
        self.f.press(Key::Enter, Held::default());
        Ok(())
    }

    /// Only the person looking can tell what is in there.
    fn put_blind(&mut self, o: &mut Open<F::Id>, text: &str, over: bool, enter: bool) -> Fail {
        if text.is_empty() && !enter {
            return Ok(());
        }
        if o.put.as_deref() == Some(text) {
            // Only Enter is missing.
            if !over && enter {
                return Err("enter");
            }
        } else {
            if !over && o.put.is_some() {
                return Err("again");
            }
            if !over && o.place != self.f.place() {
                return Err("place");
            }
            if !text.is_empty() {
                self.f.paste(text, o.terminal);
                pause(400);
                o.put = Some(text.into());
                o.place = self.f.place();
                return if enter { Err("enter") } else { Ok(()) };
            }
        }
        if enter {
            pause(60);
            if self.f.locked() || o.place != self.f.place() {
                return Err("moved");
            }
            self.f.press(Key::Enter, Held::default());
        }
        Ok(())
    }

    /// Some apps don't let us set it: then with the arrow keys.
    fn cursor(&mut self, id: &F::Id, text: &str, at: usize) {
        self.f.select(id, at, at);
        // An app may be busy with the text, and not answer.
        let start = Instant::now();
        let text: Vec<char> = text.chars().collect();
        let mut seen = false;
        while start.elapsed() < Duration::from_millis(1500) {
            let Some(now) = self.f.selection(id) else {
                pause(40);
                continue;
            };
            // A slow app may still move it after that, so look twice.
            if now == (at, at) {
                if seen {
                    return;
                }
                seen = true;
                pause(80);
                continue;
            }
            seen = false;
            let now = now.1;
            let (a, b) = (now.min(at), now.max(at).min(text.len()));
            // One press for a whole letter.
            let n = (a..b).filter(|i| !joins(&text, *i)).count().clamp(1, 100) as i32;
            if !self.here(id) {
                return;
            }
            self.f.press(Key::Arrow(if at < now { -n } else { n }, 0), Held::default());
            pause(40);
        }
    }

    fn here(&mut self, id: &F::Id) -> bool {
        self.f.focused().0.as_ref() == Some(id)
    }

    /// It has to have the focus still, or get it back: keys go there.
    fn back(&mut self, id: &F::Id) -> Fail {
        for i in 0..3 {
            if self.here(id) {
                return Ok(());
            }
            if i == 0 {
                self.f.refocus(id);
            }
            pause(100);
        }
        Err("moved")
    }

    fn holds(&mut self, id: &F::Id, text: &str) -> bool {
        self.f.text(id).is_some_and(|t| bare(&t) == bare(text))
    }

    /// The same for one line, where an address bar may have added an ending: it is
    /// taken out if it is all that is selected. `was`: from before, not an ending.
    fn holds_only(&mut self, id: &F::Id, text: &str, was: Option<&str>) -> bool {
        let n = text.chars().count();
        for i in 0..4 {
            if i > 0 {
                pause(25);
            }
            let Some(t) = self.f.text(id) else { return false };
            if bare(&t) == bare(text) {
                return true;
            }
            let ending = n > 0 && Some(t.as_str()) != was && t.starts_with(text)
                && self.f.selection(id) == Some((n, t.chars().count()));
            if ending && self.here(id) {
                self.f.press(Key::Delete, Held::default());
                return self.settled(id, text, 500);
            }
        }
        false
    }

    fn settled(&mut self, id: &F::Id, text: &str, ms: u64) -> bool {
        let start = Instant::now();
        loop {
            if self.f.text(id).as_deref() == Some(text) {
                return true;
            }
            if start.elapsed() > Duration::from_millis(ms) {
                return false;
            }
            pause(30);
        }
    }

    /// Enter in a field of one line, once it has shown the text for a while: an
    /// address bar adds its ending some time after the last letter.
    fn send(&mut self, id: &F::Id, text: &str) -> Fail {
        let start = Instant::now();
        let mut since = start;
        while start.elapsed() < Duration::from_millis(1500) {
            if !self.here(id) {
                return Err("enter");
            }
            // The text last: nothing slow comes between it and Enter.
            if !self.holds(id, text) {
                if !self.holds_only(id, text, None) {
                    return Err("unsure");
                }
                since = Instant::now();
            } else if since.elapsed() >= Duration::from_millis(150) {
                self.f.press(Key::Enter, Held::default());
                return Ok(());
            }
            pause(15);
        }
        Err("unsure")
    }

    /// Never read: only how much is in there.
    fn secret(&mut self, id: &F::Id, text: &str) -> Fail {
        if text.is_empty() {
            return Ok(());
        }
        let n = text.chars().count();
        self.f.set(id, text);
        pause(60);
        if self.f.length(id) == Some(n) {
            return Ok(());
        }
        if !self.here(id) {
            return Err("moved");
        }
        self.f.press(Key::SelectAll, Held::default());
        pause(60);
        self.f.write(text);
        pause(150);
        if self.f.length(id).is_none_or(|l| l == n) { Ok(()) } else { Err("unsure") }
    }

    /// Only the part that changed. Apps differ in what they let us do, so each way
    /// is checked by reading the field again.
    fn replace(&mut self, id: &F::Id, o: &Open<F::Id>, text: &str, over: bool) -> Fail {
        let was = self.f.text(id).ok_or("gone")?;
        if was == text {
            return Ok(());
        }
        if !over && was != o.text {
            return Err("changed");
        }
        let (from, to, part) = change(&was, text);
        if self.f.replace(id, from, to, &part) && self.settled(id, text, 500) {
            return Ok(());
        }
        // It went in, only not letter for letter: a page has its own idea of an
        // empty line. Never put it in twice.
        if self.f.text(id).as_deref() != Some(&was) {
            return self.landed(id, o, text, &was);
        }
        // As if pasted by hand. Without a way to select a part: all of it.
        if !self.here(id) {
            return Err("moved");
        }
        // Chrome takes a moment.
        let part_only = self.f.select(id, from, to) && (0..5).any(|i| {
            pause(i * 15);
            self.f.selection(id) == Some((from, to))
        });
        if !part_only {
            self.f.press(Key::SelectAll, Held::default());
            pause(80);
        }
        let put = if part_only { &part } else { text };
        if put.is_empty() {
            self.f.press(Key::Backspace, Held::default());
        } else {
            self.f.paste(put, false);
        }
        if self.settled(id, text, 1200) {
            return Ok(());
        }
        if self.f.text(id).as_deref() == Some(&was) {
            self.f.set(id, text);
            if self.settled(id, text, 500) {
                return Ok(());
            }
            if self.f.text(id).as_deref() == Some(&was) {
                return Err("refused");
            }
        }
        self.landed(id, o, text, &was)
    }

    fn landed(&mut self, id: &F::Id, o: &Open<F::Id>, text: &str, was: &str) -> Fail {
        let ok = if o.line { self.holds_only(id, text, Some(was)) } else { self.holds(id, text) };
        if ok { Ok(()) } else { Err("unsure") }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// One field. `stubborn`: only takes what is pasted.
    #[derive(Default)]
    struct Fake {
        text: String,
        sel: (usize, usize),
        kind: Kind,
        stubborn: bool,
        elsewhere: bool,
        keys: Vec<Key>,
    }

    impl Fake {
        fn put(&mut self, from: usize, to: usize, with: &str) {
            let c: Vec<char> = self.text.chars().collect();
            self.text = c[..from].iter().collect::<String>() + with + &c[to..].iter().collect::<String>();
            self.sel = (from + with.chars().count(), from + with.chars().count());
        }
    }

    impl Fields for Fake {
        type Id = u8;
        fn locked(&mut self) -> bool {
            false
        }
        fn focused(&mut self) -> (Option<u8>, Kind) {
            (Some(if self.elsewhere { 2 } else { 1 }), self.kind)
        }
        fn place(&mut self) -> (String, String) {
            ("App".into(), self.elsewhere.to_string())
        }
        fn text(&mut self, _: &u8) -> Option<String> {
            assert!(!self.kind.secret);
            Some(self.text.clone())
        }
        fn length(&mut self, _: &u8) -> Option<usize> {
            Some(self.text.chars().count())
        }
        fn selection(&mut self, _: &u8) -> Option<(usize, usize)> {
            Some(self.sel)
        }
        fn select(&mut self, _: &u8, from: usize, to: usize) -> bool {
            self.sel = (from, to);
            true
        }
        fn replace(&mut self, _: &u8, from: usize, to: usize, with: &str) -> bool {
            if !self.stubborn {
                self.put(from, to, with);
            }
            true
        }
        fn set(&mut self, _: &u8, text: &str) {
            if !self.stubborn {
                self.text = text.into();
            }
        }
        fn refocus(&mut self, _: &u8) {}
        fn caret(&mut self, _: &u8) -> Option<[f64; 4]> {
            None
        }
        fn press(&mut self, key: Key, _: Held) {
            match key {
                Key::Delete => self.put(self.sel.0, self.sel.1, ""),
                Key::SelectAll => self.sel = (0, self.text.chars().count()),
                _ => {}
            }
            self.keys.push(key);
        }
        fn write(&mut self, text: &str) {
            self.put(self.sel.0, self.sel.1, text);
        }
        fn paste(&mut self, text: &str, _: bool) {
            self.put(self.sel.0, self.sel.1, text);
        }
    }

    fn typist(text: &str, kind: Kind) -> Typist<Fake> {
        Typist::new(Fake { text: text.into(), kind, ..Fake::default() })
    }

    const AREA: Kind = Kind { text: true, line: false, secret: false, terminal: false };

    #[test]
    fn only_what_changed() {
        assert_eq!(change("one two three", "one 2 three"), (4, 7, "2".into()));
        assert_eq!(change("aa", "aaa"), (2, 2, "a".into()));
        assert_eq!(change("aaa", "a"), (1, 3, "".into()));
        assert_eq!(change("ok 👍🏻!", "ok 👍🏿!"), (3, 5, "👍🏿".into()));
    }

    #[test]
    fn the_editor() {
        for stubborn in [false, true] {
            let mut t = typist("hi 😀 there", AREA);
            t.f.stubborn = stubborn;
            t.f.sel = (4, 4);
            let m = t.handle(&json!({"cmd": "text"}));
            assert_eq!((m["text"].as_str(), &m["sel"]), (Some("hi 😀 there"), &json!([5, 5])));
            let r = t.handle(&json!({"cmd": "text-put", "id": m["id"], "text": "hi 😀 you", "at": 5}));
            assert_eq!((r["ok"].as_bool(), t.f.text.as_str(), t.f.sel), (Some(true), "hi 😀 you", (4, 4)));
            assert_eq!(t.handle(&json!({"cmd": "text-put", "id": m["id"], "text": "x"}))["why"], "gone");
        }
    }

    #[test]
    fn a_conflict_waits_for_the_person() {
        let mut t = typist("mine", AREA);
        let m = t.handle(&json!({"cmd": "text"}));
        t.f.text = "theirs".into();
        let put = json!({"cmd": "text-put", "id": m["id"], "text": "mine too"});
        assert_eq!(t.handle(&put)["why"], "changed");
        // The phone reads it again, and may still write the first one.
        assert_eq!(t.handle(&json!({"cmd": "text", "again": m["id"]}))["text"], "theirs");
        let mut over = put;
        over["over"] = true.into();
        assert_eq!(t.handle(&over)["ok"], true);
        assert_eq!(t.f.text, "mine too");
        // Another field.
        let m = t.handle(&json!({"cmd": "text"}));
        t.f.elsewhere = true;
        assert_eq!(t.handle(&json!({"cmd": "text-put", "id": m["id"], "text": "x"}))["why"], "moved");
    }

    #[test]
    fn one_line_and_enter() {
        let mut t = typist("exam", Kind { line: true, ..AREA });
        let m = t.handle(&json!({"cmd": "text"}));
        assert_eq!((m["line"].as_bool(), m["enter"].as_bool()), (Some(true), Some(true)));
        // The bar's own ending.
        t.f.text = "example.com".into();
        t.f.sel = (4, 11);
        let r = t.handle(&json!({"cmd": "text-put", "id": m["id"], "text": "exam", "enter": true, "over": true}));
        assert_eq!((r["ok"].as_bool(), t.f.text.as_str()), (Some(true), "exam"));
        assert_eq!(t.f.keys.last(), Some(&Key::Enter));
        assert_eq!(t.handle(&json!({"cmd": "enter"}))["done"], true);
        t.f.kind = AREA;
        assert_eq!(t.handle(&json!({"cmd": "enter"}))["done"], false);
        assert_eq!(t.handle(&json!({"cmd": "escape"}))["done"], false);
        t.f.text.clear();
        assert_eq!(t.handle(&json!({"cmd": "escape"}))["done"], true);
    }

    #[test]
    fn a_password_is_never_read() {
        let mut t = typist("old", Kind { line: true, secret: true, ..AREA });
        let m = t.handle(&json!({"cmd": "text"}));
        assert_eq!((m["secret"].as_bool(), m.get("text")), (Some(true), None));
        t.f.stubborn = true;
        assert_eq!(t.handle(&json!({"cmd": "text-put", "id": m["id"], "text": "new one"}))["ok"], true);
        assert_eq!(t.f.text, "new one");
    }

    #[test]
    fn a_terminal_gets_it_at_the_cursor() {
        let mut t = typist("", Kind { terminal: true, ..AREA });
        let m = t.handle(&json!({"cmd": "text"}));
        assert_eq!((m["blind"].as_bool(), m.get("text")), (Some(true), None));
        let mut put = json!({"cmd": "text-put", "id": m["id"], "text": "ls", "enter": true});
        assert_eq!(t.handle(&put)["why"], "enter");
        put["over"] = true.into();
        assert_eq!(t.handle(&put)["ok"], true);
        assert_eq!((t.f.text.as_str(), t.f.keys.last()), ("ls", Some(&Key::Enter)));
        t.handle(&json!({"cmd": "arrows", "x": -2, "y": 5}));
        assert_eq!(t.f.keys.last(), Some(&Key::Arrow(-2, 0)));
    }
}
