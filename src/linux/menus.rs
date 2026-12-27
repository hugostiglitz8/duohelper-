//! Menus of apps through accessibility, those of GNOME itself (window menus, the
//! desktop, the Dock, the icons by the clock) through our extension.
//!
//! Where an open menu is differs. In GTK 3 and Chromium it is a window of the app
//! that nothing tells about, in GTK 4 it hangs somewhere in the window it belongs
//! to, and one drawn by a web page is in the page. In the last two, one of its
//! items has the focus.

use super::*;
use crate::menus::{Icon, Menus, Row};
use base64::{engine::general_purpose::STANDARD as BASE64, Engine};
use std::collections::{HashSet, VecDeque};

const ACTION: &str = "org.a11y.atspi.Action";
const LABELLED_BY: u32 = 2;

const CHECK_ITEM: u32 = 8;
const MENU: u32 = 33;
const MENU_BAR: u32 = 34;
const ITEM: u32 = 35;
const POPUP: u32 = 41;
const RADIO_ITEM: u32 = 45;
const SEPARATOR: u32 = 50;
const BUTTONS: [u32; 3] = [43, 62, 129];
/// A web page can have menus too, but not the app's.
const DOCUMENTS: [u32; 3] = [82, 94, 95];

const CHECKED: u32 = 4;
const SENSITIVE: u32 = 24;
const HAS_POPUP: u32 = 42;

const MOST_ROWS: usize = 300;
const ESCAPE: u32 = 0xff1b;
const SHIFT: u32 = 0xffe1;

type Node = (String, OwnedObjectPath);

#[derive(Clone, Debug, PartialEq)]
pub enum Id {
    App(Node),
    /// "open" is the menu GNOME shows now, "app/12" the one we make for process
    /// 12, "icon/.." that of an icon; then the rows, as in "open/2/1".
    Shell(String),
}

type Rows = Vec<Row<Id>>;

pub struct LinuxMenus {
    pub fields: LinuxFields,
    /// What the right click opened, or we did.
    pub open: Option<Node>,
    /// The way back on each page of a GTK 4 menu we went into.
    pub back: Vec<Node>,
    /// Buttons that turned out to open something else: app and title.
    pub others: HashSet<(String, String)>,
}

impl LinuxMenus {
    fn ask<B, R>(&self, n: &Node, iface: &str, method: &str, body: &B) -> Option<R>
    where
        B: serde::Serialize + DynamicType,
        R: serde::de::DeserializeOwned + Type,
    {
        call(&self.fields.a11y.bus, &n.0, n.1.as_str(), iface, method, body).ok()
    }

    fn role(&self, n: &Node) -> u32 {
        self.ask(n, A11Y_ACCESSIBLE, "GetRole", &()).unwrap_or(0)
    }

    fn state(&self, n: &Node) -> u64 {
        let s: Vec<u32> = self.ask(n, A11Y_ACCESSIBLE, "GetState", &()).unwrap_or_default();
        s.iter().take(2).rev().fold(0, |all, s| all << 32 | u64::from(*s))
    }

    fn property(&self, n: &Node, what: &str) -> Option<OwnedValue> {
        self.ask(n, "org.freedesktop.DBus.Properties", "Get", &(A11Y_ACCESSIBLE, what))
    }

    fn parent(&self, n: &Node) -> Option<Node> {
        self.property(n, "Parent")?.try_into().ok()
    }

    fn name(&self, n: &Node) -> String {
        let name = self.property(n, "Name").and_then(|v| String::try_from(v).ok()).unwrap_or_default();
        if !name.is_empty() {
            return name;
        }
        // GTK 4 only says which label it has, and that one only its text.
        let to: Vec<(u32, Vec<Node>)> = self.ask(n, A11Y_ACCESSIBLE, "GetRelationSet", &()).unwrap_or_default();
        let label = to.into_iter().find(|r| r.0 == LABELLED_BY).and_then(|r| r.1.into_iter().next());
        label.and_then(|l| self.ask(&l, A11Y_TEXT, "GetText", &(0i32, 200i32))).unwrap_or_default()
    }

    fn children(&self, n: &Node) -> Vec<Node> {
        self.fields.a11y.children(n)
    }

    fn row(&self, n: Node, role: u32) -> Row<Id> {
        let state = self.state(&n);
        let on = |bit: u32| state & (1 << bit) != 0;
        let sub = role == MENU || on(HAS_POPUP);
        let (mut title, mut key) = apart(self.name(&n));
        if title.is_empty() && sub {
            let about = self.property(&n, "Description").and_then(|v| String::try_from(v).ok());
            title = about.filter(|a| !a.is_empty()).unwrap_or("Menu".into());
        }
        if key.is_empty() && !sub {
            // "C;;Ctrl+C": to press while the menu is open, all the way, at any time.
            let all: Option<String> = self.ask(&n, ACTION, "GetKeyBinding", &(0i32,));
            key = tidy(all.unwrap_or_default().splitn(3, ';').nth(2).unwrap_or(""));
        }
        Row { id: Id::App(n), title, key, tick: on(CHECKED), on: on(SENSITIVE), sub }
    }

    /// What is in a menu, however deep the app has put it.
    fn rows(&self, menu: &Node) -> Rows {
        let (mut out, mut look) = (vec![], self.children(menu));
        let end = Instant::now() + Duration::from_millis(1500);
        look.reverse();
        let mut seen = 0;
        while let Some(n) = look.pop() {
            seen += 1;
            if out.len() >= MOST_ROWS || seen > 4 * MOST_ROWS || Instant::now() > end {
                break;
            }
            match self.role(&n) {
                role @ (ITEM | CHECK_ITEM | RADIO_ITEM | MENU) => {
                    // GTK 3 leaves out what doesn't suit now without taking it away.
                    if self.state(&n) & (1 << STATE_VISIBLE) != 0 {
                        out.push(self.row(n, role));
                    }
                }
                SEPARATOR => out.push(line(n)),
                _ => look.extend(self.children(&n).into_iter().rev()),
            }
        }
        out
    }

    /// The outermost menu this is in, if it shows.
    fn menu_of(&self, n: &Node) -> Option<Node> {
        let (mut at, mut found) = (n.clone(), None);
        for _ in 0..24 {
            match self.role(&at) {
                MENU | POPUP => found = Some(at.clone()),
                0 | MENU_BAR => break,
                _ => {}
            }
            let Some(up) = self.parent(&at) else { break };
            at = up;
        }
        found.filter(|m| self.state(m) & (1 << STATE_SHOWING) != 0)
    }

    fn app(&self, pid: i32) -> Option<Node> {
        let root = OwnedObjectPath::try_from(A11Y_ROOT).unwrap();
        let apps = self.children(&("org.a11y.atspi.Registry".into(), root));
        apps.into_iter().find(|a| self.fields.a11y.pid(&a.0) == Some(pid))
    }

    /// The open menus that are windows of the app; the one opened last at the end.
    fn windows(&self, app: &Node) -> Vec<Node> {
        let mut out = vec![];
        let mut look: VecDeque<_> = self.children(app).into_iter().map(|w| (w, 0)).collect();
        while let Some((n, depth)) = look.pop_front() {
            let mut kids = self.children(&n);
            kids.truncate(20);
            kids.retain(|k| self.state(k) & (1 << STATE_SHOWING) != 0);
            // A menu's window has only that in it.
            if kids.len() > 2 {
                continue;
            }
            let bar = self.role(&n) == MENU_BAR;
            for k in kids {
                let menu = matches!(self.role(&k), MENU | POPUP);
                if menu && !bar {
                    out.push(k);
                } else if !menu && depth < 3 {
                    look.push_back((k, depth + 1));
                }
            }
        }
        out
    }

    fn focused(&self) -> Option<Node> {
        let (bus, path) = self.fields.a11y.last.lock().unwrap().clone()?;
        let n = (bus, OwnedObjectPath::try_from(path).ok()?);
        (self.state(&n) & (1 << STATE_FOCUSED) != 0).then_some(n)
    }

    /// The menus open now.
    fn all_open(&self, app: Option<&Node>) -> Vec<Node> {
        let mut all = app.map(|a| self.windows(a)).unwrap_or_default();
        all.extend(self.focused().and_then(|f| self.menu_of(&f)).filter(|m| !all.contains(m)));
        all
    }

    /// Its process and name; 0: the one in front.
    fn about(&self, pid: i32) -> Option<(i32, String)> {
        self.fields.shell("App", &pid).filter(|a: &(i32, String)| a.0 > 0)
    }

    fn shell_rows(&self, id: &str) -> Option<Rows> {
        let s: String = self.fields.shell("MenuRows", &id)?;
        let rows: Vec<serde_json::Value> = serde_json::from_str(&s).ok()?;
        Some(rows.iter().enumerate().map(|(i, r)| Row {
            id: Id::Shell(format!("{id}/{i}")),
            title: r["t"].as_str().unwrap_or("").into(),
            key: String::new(),
            tick: r["mark"] == true,
            on: r["on"] == true,
            sub: r["sub"] == true,
        }).collect())
    }

    /// What a click does. A control can have more actions, and the first one of a
    /// text field may delete something.
    fn click(&self, n: &Node) -> Option<i32> {
        const CLICKS: [&str; 9] = ["click", "press", "activate", "open", "select", "check", "uncheck", "toggle", "showmenu"];
        let all: Vec<(String, String, String)> = self.ask(n, ACTION, "GetActions", &())?;
        let named = all.iter().position(|a| CLICKS.contains(&a.0.to_lowercase().as_str()));
        // The names can be translated.
        named.or_else(|| (all.len() == 1).then_some(0)).map(|i| i as i32)
    }

    /// False if the app says so. One that opens a dialog may not answer in time.
    fn act(&self, n: &Node) -> bool {
        let Some(i) = self.click(n) else { return false };
        let r: zbus::Result<bool> = call(&self.fields.a11y.bus, &n.0, n.1.as_str(), ACTION, "DoAction", &(i,));
        r.unwrap_or_else(|e| matches!(e, zbus::Error::InputOutput(_)))
    }

    /// The menu bar of the app's window, or else the buttons in it that open menus.
    fn menus_in(&self, app: &Node) -> Rows {
        let windows = self.children(app);
        let is = |bit: u32| move |w: &&Node| self.state(w) & (1 << bit) != 0;
        let Some(w) = windows.iter().find(is(STATE_ACTIVE)).or_else(|| windows.iter().find(is(STATE_SHOWING))) else {
            return vec![];
        };
        let (mut buttons, mut look, mut seen) = (vec![], VecDeque::from([w.clone()]), 0);
        while let Some(n) = look.pop_front() {
            seen += 1;
            if seen > 250 {
                break;
            }
            let (role, state) = (self.role(&n), self.state(&n));
            if role == MENU_BAR {
                // Hidden or not: some apps only hide it.
                let rows: Rows = self.rows(&n).into_iter().filter(|r| r.sub).collect();
                if !rows.is_empty() {
                    return rows;
                }
            } else if role == 0 || state & (1 << STATE_SHOWING) == 0 || DOCUMENTS.contains(&role) {
                continue;
            } else if BUTTONS.contains(&role) && state & (1 << HAS_POPUP) != 0 && state & (1 << SENSITIVE) != 0 {
                // Chromium also says so of buttons that open a small window.
                let more: HashMap<String, String> = self.ask(&n, A11Y_ACCESSIBLE, "GetAttributes", &()).unwrap_or_default();
                if more.get("haspopup").is_none_or(|p| p == "menu") && more.get("class").is_none_or(|c| c != "AvatarToolbarButton") {
                    let mut row = self.row(n.clone(), role);
                    if self.click(&n).is_none() {
                        // GTK 4 has the button to press inside it.
                        let Some(inner) = self.children(&n).into_iter().find(|k| self.click(k).is_some()) else { continue };
                        row.id = Id::App(inner);
                    }
                    row.sub = !self.others.contains(&(n.0.clone(), row.title.clone()));
                    buttons.push(row);
                }
            } else {
                look.extend(self.children(&n));
            }
        }
        buttons.truncate(6);
        buttons
    }
}

impl Menus for LinuxMenus {
    type Id = Id;

    fn opened(&mut self) -> Option<Rows> {
        self.open = None;
        self.back.clear();
        if let Some(rows) = self.shell_rows("open").filter(|r| !r.is_empty()) {
            return Some(rows);
        }
        let app = self.about(0).and_then(|a| self.app(a.0));
        let menu = self.all_open(app.as_ref()).pop()?;
        let rows = self.rows(&menu);
        self.open = Some(menu);
        Some(rows)
    }

    fn inside(&mut self, row: &Row<Id>) -> Option<(Rows, bool)> {
        let n = match &row.id {
            Id::Shell(id) => return Some((self.shell_rows(id)?, false)),
            Id::App(n) => n,
        };
        // GTK 3 and Qt know what is in it before it opens.
        let there = self.rows(n);
        if !there.is_empty() {
            return Some((there, false));
        }
        let app = self.app(self.fields.a11y.pid(&n.0)?);
        let (before, page) = (self.all_open(app.as_ref()), self.menu_of(n));
        if !self.fields.x11 && page.is_none() {
            // On Wayland a menu closes at once if nobody pressed anything before it.
            self.fields.key(SHIFT, Held::default(), 1);
            std::thread::sleep(Duration::from_millis(60));
        }
        if !self.act(n) {
            return None;
        }
        let button = page.is_none().then(|| self.parent(n)).flatten();
        // GTK 4 shows its button pressed for a moment first.
        let end = Instant::now() + Duration::from_millis(2500);
        while Instant::now() < end {
            std::thread::sleep(Duration::from_millis(30));
            // GTK 4 goes to another page in the same menu, with the way back on top.
            if let Some(mut rows) = page.as_ref().map(|p| self.rows(p)).filter(|r| r.len() > 1) {
                if rows[0].title == row.title && rows[0].id != row.id {
                    if let Id::App(back) = rows.remove(0).id {
                        self.back.push(back);
                    }
                    return Some((rows, true));
                }
            }
            // That of a GTK 4 button is next to what we pressed.
            let beside = button.iter().flat_map(|b| self.children(b)).find(|k| self.role(k) == MENU && self.state(k) & (1 << STATE_SHOWING) != 0);
            if let Some(new) = beside.or_else(|| self.all_open(app.as_ref()).into_iter().rfind(|m| !before.contains(m))) {
                let rows = self.rows(&new);
                if !rows.is_empty() {
                    self.open = self.open.take().or(Some(new));
                    return Some((rows, true));
                }
            }
        }
        // It opened something else. Next time it is a row to choose instead.
        self.others.insert((n.0.clone(), row.title.clone()));
        self.fields.key(ESCAPE, Held::default(), 1);
        None
    }

    fn press(&mut self, row: &Row<Id>) -> bool {
        match &row.id {
            Id::Shell(id) => self.fields.shell("MenuPress", &(id, &row.title)).unwrap_or(false),
            Id::App(n) => apart(self.name(n)).0 == row.title && self.state(n) & (1 << SENSITIVE) != 0 && {
                self.open = None;
                self.act(n)
            },
        }
    }

    fn close(&mut self) {
        let _: Option<()> = self.fields.shell("MenuClose", &());
        // Closed on another page, GTK 4 leaves the window without a focus.
        while let Some(b) = self.back.pop() {
            self.act(&b);
        }
        let Some(menu) = self.open.take() else { return };
        // One for each menu in a menu.
        for _ in 0..4 {
            if self.state(&menu) & (1 << STATE_SHOWING) == 0 {
                break;
            }
            self.fields.key(ESCAPE, Held::default(), 1);
            std::thread::sleep(Duration::from_millis(120));
        }
    }

    fn bar(&mut self, pid: Option<i64>) -> Option<(i64, String, Rows)> {
        let (pid, name) = self.about(pid.unwrap_or(0) as i32).filter(|a| !a.1.is_empty())?;
        // What GNOME knows to do with it comes first, as on a Mac.
        let own = Row { id: Id::Shell(format!("app/{pid}")), title: name.clone(), key: String::new(), tick: false, on: true, sub: true };
        let mut rows = vec![own];
        rows.extend(self.app(pid).map(|a| self.menus_in(&a)).unwrap_or_default());
        Some((pid.into(), name, rows))
    }

    fn icons(&mut self) -> Option<Vec<Icon<Id>>> {
        let s: String = self.fields.shell("Icons", &())?;
        let all: Vec<serde_json::Value> = serde_json::from_str(&s).ok()?;
        Some(all.iter().map(|v| {
            let s = |k: &str| v[k].as_str().unwrap_or("").to_string();
            let (app, name) = (s("app"), s("name"));
            let row = Row { id: Id::Shell(format!("icon/{app}")), title: name.clone(), key: String::new(), tick: false, on: true, sub: true };
            let size = (v["w"].as_f64().unwrap_or(24.0), v["h"].as_f64().unwrap_or(24.0));
            Icon { app, name, program: s("program"), png: BASE64.decode(s("png")).unwrap_or_default(), size, row }
        }).collect())
    }
}

fn line(n: Node) -> Row<Id> {
    Row { id: Id::App(n), title: String::new(), key: String::new(), tick: false, on: false, sub: false }
}

/// Chromium puts the keys behind the name: "Copy Ctrl+C".
fn apart(name: String) -> (String, String) {
    let first = [" Ctrl+", " Shift+", " Alt+", " Super+", " Meta+"].iter().filter_map(|h| name.find(h)).min();
    match first.filter(|at| *at > 0) {
        Some(at) => (name[..at].into(), tidy(&name[at + 1..])),
        None => (name, String::new()),
    }
}

/// "<Primary><Shift>c" is how older GTK writes "Ctrl+Shift+C".
fn tidy(key: &str) -> String {
    let key = key.replace("plus", "+").replace("minus", "-");
    if !key.contains('<') {
        return key;
    }
    let k = key.replace("<Primary>", "Ctrl+").replace("<Control>", "Ctrl+").replace('<', "").replace('>', "+");
    match k.rsplit_once('+') {
        Some((held, last)) if last.len() == 1 => format!("{held}+{}", last.to_uppercase()),
        _ => k,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keys() {
        let a = |s: &str| apart(s.into());
        assert_eq!(a("Paste as plain text Ctrl+Shift+V"), ("Paste as plain text".into(), "Ctrl+Shift+V".into()));
        assert_eq!(a("Back Alt+Left Arrow"), ("Back".into(), "Alt+Left Arrow".into()));
        assert_eq!(a("Search for a + b"), ("Search for a + b".into(), String::new()));
        assert_eq!(tidy("<Primary><Shift>c"), "Ctrl+Shift+C");
        assert_eq!((tidy("F11"), tidy("Ctrl+plus")), ("F11".into(), "Ctrl++".into()));
    }
}
