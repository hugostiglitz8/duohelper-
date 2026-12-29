//! Menus as lists for the phone, whose rows are big enough for a finger: the one
//! a right click opened, those of the app in front, and the icons by the clock
//! with theirs. The same on every system, which only has to read and press them
//! (`Menus`). Like DuoDisplay's ContextMenu.swift, AppMenus.swift and
//! StatusItems.swift.
//!
//! A path is a list of positions: [2] is the third row, [2, 5] the sixth one in
//! that row's own menu.

use base64::{engine::general_purpose::STANDARD as BASE64, Engine};
use serde_json::{json, Value};
use std::collections::{HashMap, VecDeque};
use std::sync::mpsc::{channel, Receiver, Sender};
use std::time::{Duration, Instant};

pub use crate::typing::OnAnswer;

/// How long a right click may take to open its menu. The phone waits 1.4 s.
const PATIENCE: Duration = Duration::from_millis(1100);

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Row<I> {
    pub id: I,
    /// Empty: a line between the others.
    pub title: String,
    /// "Ctrl+S"
    pub key: String,
    pub tick: bool,
    pub on: bool,
    /// Has a menu of its own.
    pub sub: bool,
}

pub struct Icon<I> {
    /// Tells it from the others for as long as it is there.
    pub app: String,
    pub name: String,
    /// The program, to know RustDesk.
    pub program: String,
    pub png: Vec<u8>,
    pub size: (f64, f64),
    /// Its menu as if it were in one.
    pub row: Row<I>,
}

/// What a system has to do.
pub trait Menus {
    type Id: Clone;
    /// The menu that is open because of a right click. Looks once.
    fn opened(&mut self) -> Option<Vec<Row<Self::Id>>>;
    /// The row's own menu, and whether it had to be opened on the screen for that.
    fn inside(&mut self, row: &Row<Self::Id>) -> Option<(Vec<Row<Self::Id>>, bool)>;
    /// Only if it still has that title: apps rebuild their menus.
    fn press(&mut self, row: &Row<Self::Id>) -> bool;
    /// Closes what is open.
    fn close(&mut self);
    /// The menus of an app, or of the one in front: its process, name and menus.
    fn bar(&mut self, pid: Option<i64>) -> Option<(i64, String, Vec<Row<Self::Id>>)>;
    /// Clicks an icon, and says whether that worked and what is in the menu that
    /// opened, if it did.
    fn click(&mut self, icon: &Row<Self::Id>, _right: bool) -> (bool, Vec<Row<Self::Id>>) {
        (self.press(icon), vec![])
    }
    /// From left to right.
    fn icons(&mut self) -> Option<Vec<Icon<Self::Id>>>;
}

/// Answers the phone one question after the other, on a thread of its own.
pub fn reader<M: Menus>(menus: impl FnOnce() -> Option<M> + Send + 'static) -> Sender<(Value, OnAnswer)> {
    let (tx, rx) = channel::<(Value, OnAnswer)>();
    std::thread::spawn(move || {
        let Some(m) = menus() else { return };
        let mut r = Reader { m, context: HashMap::new(), icon: None, titles: HashMap::new(), rx, next: VecDeque::new() };
        while let Some((ask, answer)) = r.next.pop_front().or_else(|| r.rx.recv().ok()) {
            answer(r.handle(&ask));
        }
    });
    tx
}

struct Reader<M: Menus> {
    m: M,
    /// What the phone was shown of the menu that is open, by path.
    context: HashMap<Vec<usize>, Vec<Row<M::Id>>>,
    /// The menu that an icon by the clock opened, with the icon's id and program.
    icon: Option<(String, String, Vec<Row<M::Id>>)>,
    /// And the titles of the front app's.
    titles: HashMap<Vec<usize>, String>,
    rx: Receiver<(Value, OnAnswer)>,
    /// What came in while we waited for a menu.
    next: VecDeque<(Value, OnAnswer)>,
}

impl<M: Menus> Reader<M> {
    /// The answer, or null.
    fn handle(&mut self, ask: &Value) -> Value {
        let path: Option<Vec<usize>> = ask["path"].as_array()
            .map(|p| p.iter().filter_map(|i| i.as_u64()).map(|i| i as usize).take(8).collect());
        let title = ask["title"].as_str();
        let at = path.clone().unwrap_or_default();
        match ask["cmd"].as_str() {
            Some("context") if ask["close"] == true => {
                self.context.clear();
                self.m.close();
                Value::Null
            }
            Some("context") => {
                if let Some(title) = title {
                    let row = self.shown(&at).filter(|r| r.title == title && r.on);
                    let ok = row.is_some_and(|r| self.m.press(&r));
                    if !ok {
                        self.m.close();
                    }
                    self.context.clear();
                    return json!({"type": "pressed", "ok": ok});
                }
                let rows = if at.is_empty() { self.find() } else { self.shown(&at).and_then(|r| Some(self.m.inside(&r)?.0)) };
                let rows = rows.filter(|r| !r.is_empty());
                let v = json!({"type": "context", "ok": rows.is_some(), "path": at, "items": rows.as_deref().map(list).unwrap_or_default()});
                if let Some(rows) = rows {
                    self.context.insert(at, rows);
                }
                v
            }
            Some("menu") => {
                let mut opened = false;
                let got = self.m.bar(ask["pid"].as_i64())
                    .and_then(|(pid, app, bar)| Some((pid, app, self.walk(bar, &at, &mut opened)?)));
                if opened {
                    self.m.close();
                }
                let Some((pid, app, rows)) = got.filter(|g| !g.2.is_empty()) else {
                    return json!({"type": "menu", "ok": false, "path": at});
                };
                if at.is_empty() {
                    self.titles.clear();
                }
                for (i, r) in rows.iter().enumerate() {
                    self.titles.insert([&at[..], &[i]].concat(), r.title.clone());
                }
                json!({"type": "menu", "ok": true, "pid": pid, "app": app, "path": at, "items": list(&rows)})
            }
            Some("press") => {
                let mut opened = false;
                let bar = self.m.bar(ask["pid"].as_i64()).map(|b| b.2);
                let ok = at.split_last().is_some_and(|(last, before)| {
                    let rows = bar.and_then(|b| self.walk(b, before, &mut opened));
                    let row = rows.and_then(|r| r.into_iter().nth(*last)).filter(|r| Some(&r.title[..]) == title && r.on && !r.sub);
                    row.is_some_and(|r| self.m.press(&r))
                });
                if opened && !ok {
                    self.m.close();
                }
                json!({"type": "pressed", "ok": ok})
            }
            Some("extras") => {
                let icons = self.m.icons();
                let ok = icons.is_some();
                let items: Vec<Value> = icons.unwrap_or_default().into_iter().map(|i| {
                    let mut v = json!({"app": i.app, "n": 0, "name": i.name, "png": BASE64.encode(&i.png), "w": i.size.0, "h": i.size.1});
                    let menu = self.tree(&i.row, 0);
                    if !menu.is_empty() {
                        v["menu"] = safe(&i.program, menu);
                    }
                    v
                }).collect();
                json!({"type": "extras", "ok": ok, "items": items})
            }
            Some("extra") if ask["close"] == true => {
                if self.icon.take().is_some() {
                    self.m.close();
                }
                Value::Null
            }
            // In the menu that the click opened.
            Some("extra") if title.is_some() && self.icon.as_ref().is_some_and(|i| ask["app"] == i.0[..]) => {
                let Some((_, program, mut rows)) = self.icon.take() else { return Value::Null };
                let ok = at.split_last().filter(|_| !cuts_off(&program, at[0])).is_some_and(|(last, before)| {
                    for i in before {
                        let Some((inside, _)) = rows.get(*i).and_then(|r| self.m.inside(r)) else { return false };
                        rows = inside;
                    }
                    let row = rows.get(*last).filter(|r| Some(&r.title[..]) == title && r.on && !r.sub);
                    row.is_some_and(|r| self.m.press(r))
                });
                if !ok {
                    self.m.close();
                }
                json!({"type": "pressed", "ok": ok})
            }
            Some("extra") => {
                self.icon = None;
                let icon = self.m.icons().and_then(|all| all.into_iter().find(|i| ask["app"] == i.app[..]));
                let (Some(path), Some(title)) = (path, title) else {
                    // Whatever it opens shows on the screen.
                    let mut v = json!({"type": "extra", "app": ask["app"], "n": ask["n"], "ok": false});
                    let Some(icon) = icon else { return v };
                    let (ok, rows) = self.m.click(&icon.row, ask["right"] == true);
                    v["ok"] = ok.into();
                    if rows.iter().any(|r| !r.title.is_empty()) {
                        let mut menu = list(&rows);
                        for m in menu.iter_mut().filter(|m| m["sub"] == true).take(4) {
                            let row = &rows[m["i"].as_u64().unwrap_or(0) as usize];
                            m["items"] = list(&self.m.inside(row).unwrap_or_default().0).into();
                        }
                        v["menu"] = safe(&icon.program, menu);
                        self.icon = Some((icon.app, icon.program, rows));
                    }
                    return v;
                };
                let ok = icon.zip(path.split_last()).is_some_and(|(icon, (last, before))| {
                    if cuts_off(&icon.program, path[0]) {
                        return false;
                    }
                    let mut opened = false;
                    let rows = self.m.inside(&icon.row).and_then(|(top, _)| {
                        before.iter().try_fold(top, |rows, i| {
                            let (rows, o) = self.m.inside(rows.get(*i)?)?;
                            opened |= o;
                            Some(rows)
                        })
                    });
                    let row = rows.and_then(|r| r.into_iter().nth(*last)).filter(|r| r.title == title && r.on);
                    row.is_some_and(|r| self.m.press(&r))
                });
                json!({"type": "pressed", "ok": ok})
            }
            _ => Value::Null,
        }
    }

    /// Waits for the menu of a right click, until something else is asked.
    fn find(&mut self) -> Option<Vec<Row<M::Id>>> {
        self.context.clear();
        let start = Instant::now();
        loop {
            let rows = self.m.opened().filter(|r| r.iter().any(|r| !r.title.is_empty()));
            if rows.is_some() || start.elapsed() > PATIENCE {
                return rows;
            }
            if let Ok(next) = self.rx.recv_timeout(Duration::from_millis(15)) {
                self.next.push_back(next);
                return None;
            }
        }
    }

    fn shown(&self, path: &[usize]) -> Option<Row<M::Id>> {
        let (last, before) = path.split_last()?;
        self.context.get(before)?.get(*last).cloned()
    }

    /// From the front app's menus down to the one at `path`, by the titles that
    /// the phone was shown.
    fn walk(&mut self, bar: Vec<Row<M::Id>>, path: &[usize], opened: &mut bool) -> Option<Vec<Row<M::Id>>> {
        let mut rows = bar;
        for d in 0..path.len() {
            let row = rows.get(path[d])?;
            if self.titles.get(&path[..=d]).is_some_and(|t| *t != row.title) {
                return None;
            }
            let (next, o) = self.m.inside(row)?;
            *opened |= o;
            rows = next;
        }
        Some(rows)
    }

    /// Everything in it: an icon's menu goes to the phone at once.
    fn tree(&mut self, row: &Row<M::Id>, depth: usize) -> Vec<Value> {
        let Some((rows, _)) = self.m.inside(row) else { return vec![] };
        let mut out = list(&rows);
        for v in &mut out {
            if v["sub"] == true && depth < 2 {
                v["items"] = self.tree(&rows[v["i"].as_u64().unwrap_or(0) as usize], depth + 1).into();
            }
        }
        out
    }
}

/// As the phone wants them, without lines at the ends or two in a row.
fn list<I>(rows: &[Row<I>]) -> Vec<Value> {
    let mut out: Vec<Value> = vec![];
    for (i, r) in rows.iter().enumerate() {
        if r.title.is_empty() {
            if out.last().is_some_and(|l| l["sep"].is_null()) {
                out.push(json!({"i": i, "sep": true}));
            }
            continue;
        }
        let mut v = json!({"i": i, "t": r.title, "on": r.on});
        if r.sub {
            v["sub"] = true.into();
        }
        if r.tick {
            v["mark"] = "✓".into();
        }
        if !r.key.is_empty() {
            v["key"] = r.key.clone().into();
        }
        out.push(v);
    }
    if out.last().is_some_and(|l| l["sep"] == true) {
        out.pop();
    }
    out
}

/// RustDesk's own icon can stop its service, which would cut the phone off with
/// nobody at the computer to undo it. Only the first item, Open, stays.
fn cuts_off(program: &str, i: usize) -> bool {
    program.to_lowercase().contains("rustdesk") && i > 0
}

fn safe(program: &str, mut menu: Vec<Value>) -> Value {
    for v in &mut menu {
        if v["sep"].is_null() && cuts_off(program, v["i"].as_u64().unwrap_or(0) as usize) {
            v["on"] = false.into();
        }
    }
    menu.into()
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Its rows are named by their place: "1/2".
    #[derive(Default)]
    struct Fake {
        /// Looks until the menu is there.
        late: usize,
        pressed: Vec<String>,
        closed: usize,
        /// Opening one shows on the screen.
        opens: bool,
        renamed: bool,
        program: String,
    }

    fn row(id: &str, title: &str) -> Row<String> {
        Row { id: id.into(), title: title.into(), on: true, ..Row::default() }
    }

    impl Menus for Fake {
        type Id = String;

        fn opened(&mut self) -> Option<Vec<Row<String>>> {
            if self.late > 0 {
                self.late -= 1;
                return None;
            }
            let grey = Row { on: false, ..row("1", "Paste") };
            Some(vec![row("0", "Copy"), grey, row("2", ""), row("3", ""), Row { sub: true, ..row("4", "More") }, row("5", "")])
        }

        fn inside(&mut self, r: &Row<String>) -> Option<(Vec<Row<String>>, bool)> {
            let rows = vec![
                Row { key: "Ctrl+N".into(), ..row(&format!("{}/0", r.id), "New") },
                Row { sub: true, tick: true, ..row(&format!("{}/1", r.id), "Zoom") },
            ];
            Some((rows, self.opens))
        }

        fn press(&mut self, r: &Row<String>) -> bool {
            self.pressed.push(r.id.clone());
            true
        }

        fn close(&mut self) {
            self.closed += 1;
        }

        fn bar(&mut self, pid: Option<i64>) -> Option<(i64, String, Vec<Row<String>>)> {
            let name = if self.renamed { "Edit" } else { "File" };
            Some((pid.unwrap_or(7), "Mail".into(), vec![Row { sub: true, ..row("f", name) }]))
        }

        fn icons(&mut self) -> Option<Vec<Icon<String>>> {
            let (app, name, program) = ("tray".into(), "Tray".into(), self.program.clone());
            Some(vec![Icon { app, name, program, png: vec![1], size: (24.0, 24.0), row: row("t", "Tray") }])
        }
    }

    fn reader(m: Fake) -> (Reader<Fake>, Sender<(Value, OnAnswer)>) {
        let (tx, rx) = channel();
        (Reader { m, context: HashMap::new(), icon: None, titles: HashMap::new(), rx, next: VecDeque::new() }, tx)
    }

    #[test]
    fn a_right_click() {
        let (mut r, tx) = reader(Fake { late: 3, ..Fake::default() });
        let v = r.handle(&json!({"cmd": "context"}));
        assert_eq!(v["items"], json!([
            {"i": 0, "t": "Copy", "on": true}, {"i": 1, "t": "Paste", "on": false}, {"i": 2, "sep": true},
            {"i": 4, "t": "More", "on": true, "sub": true}]));
        let v = r.handle(&json!({"cmd": "context", "path": [4]}));
        assert_eq!((&v["ok"], &v["path"], &v["items"][0]["key"]), (&json!(true), &json!([4]), &json!("Ctrl+N")));
        // Greyed out, or not what the phone showed.
        for (path, title) in [(json!([1]), "Paste"), (json!([0]), "Cut"), (json!([9]), "Copy")] {
            r.context.insert(vec![], r.m.opened().unwrap());
            assert_eq!(r.handle(&json!({"cmd": "context", "path": path, "title": title}))["ok"], false);
        }
        assert_eq!((r.m.pressed.len(), r.m.closed), (0, 3));
        r.handle(&json!({"cmd": "context"}));
        r.handle(&json!({"cmd": "context", "path": [4]}));
        assert_eq!(r.handle(&json!({"cmd": "context", "path": [4, 0], "title": "New"}))["ok"], true);
        assert_eq!(r.m.pressed, ["4/0"]);
        // Closed on the phone before the menu came.
        r.m.late = 1000;
        tx.send((json!({"cmd": "context", "close": true}), Box::new(|_| {}))).unwrap();
        assert_eq!(r.handle(&json!({"cmd": "context"}))["ok"], false);
        assert_eq!(r.next.len(), 1);
    }

    #[test]
    fn the_front_apps_menus() {
        let (mut r, _tx) = reader(Fake { opens: true, ..Fake::default() });
        let v = r.handle(&json!({"cmd": "menu", "path": []}));
        assert_eq!((&v["pid"], &v["app"], &v["items"][0]["t"]), (&json!(7), &json!("Mail"), &json!("File")));
        assert_eq!(r.m.closed, 0);
        assert_eq!(r.handle(&json!({"cmd": "menu", "path": [0], "pid": 7}))["items"][1]["mark"], "✓");
        assert_eq!(r.m.closed, 1); // it had to open it
        assert_eq!(r.handle(&json!({"cmd": "press", "path": [0, 0], "pid": 7, "title": "New"}))["ok"], true);
        assert_eq!((r.m.pressed.clone(), r.m.closed), (vec!["f/0".to_string()], 1));
        r.m.renamed = true;
        assert_eq!(r.handle(&json!({"cmd": "press", "path": [0, 0], "pid": 7, "title": "New"}))["ok"], false);
    }

    #[test]
    fn the_icons_by_the_clock() {
        let (mut r, _tx) = reader(Fake::default());
        let v = r.handle(&json!({"cmd": "extras"}));
        assert_eq!(v["items"][0]["menu"][1]["items"][0]["t"], "New");
        let press = json!({"cmd": "extra", "app": "tray", "n": 0, "path": [1, 0], "title": "New"});
        assert_eq!(r.handle(&press)["ok"], true);
        assert_eq!(r.m.pressed, ["t/1/0"]);
        r.m.program = "/usr/lib/rustdesk/rustdesk --tray".into();
        assert_eq!(r.handle(&json!({"cmd": "extras"}))["items"][0]["menu"][1]["on"], false);
        assert_eq!(r.handle(&press)["ok"], false);
    }
}
