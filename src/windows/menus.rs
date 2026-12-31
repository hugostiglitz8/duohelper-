//! Menus, for menus.rs. The classic bar under a title can be read and pressed
//! without opening it. All others are read through UI Automation.

use super::fields::{Control, WindowsFields};
use super::remote::tap;
use super::*;
use crate::menus::{Icon, Menus, Row};
use crate::remote::Mods;
use std::collections::VecDeque;

const MOST_ROWS: usize = 120;
/// Until then the hidden taskbar shows because we need it.
static BAR_WANTED: Mutex<Option<Instant>> = Mutex::new(None);

pub fn bar_wanted() -> bool {
    BAR_WANTED.lock().unwrap().is_some_and(|t| Instant::now() < t)
}

/// An open menu of the old kind.
fn classic_menu(h: HWND) -> bool {
    unsafe { IsWindowVisible(h) }.as_bool() && class_name(h) == "#32768"
}

/// Some apps open the menu of their icon without coming to the front. Then no key
/// reaches it and no click beside it closes it, so we tell the app.
fn end_menus() -> bool {
    let mut any = false;
    let front = unsafe { GetWindowThreadProcessId(GetForegroundWindow(), None) };
    for h in desk::all().into_iter().filter(|&h| classic_menu(h)) {
        let thread = unsafe { GetWindowThreadProcessId(h, None) };
        let mut i = GUITHREADINFO { cbSize: size_of::<GUITHREADINFO>() as u32, ..Default::default() };
        if thread == front || unsafe { GetGUIThreadInfo(thread, &mut i) }.is_err() || i.hwndMenuOwner.is_invalid() {
            continue;
        }
        any |= tell_menu(i.hwndMenuOwner, WM_CANCELMODE, 0).is_some();
    }
    any
}

fn menu_of(h: HWND) -> Option<isize> {
    const MN_GETHMENU: u32 = 0x1E1;
    tell_menu(h, MN_GETHMENU, 0).map(|m| m as isize).filter(|m| *m != 0)
}

fn tell_menu(h: HWND, m: u32, w: usize) -> Option<usize> {
    let mut out = 0;
    let r = unsafe { SendMessageTimeoutW(h, m, WPARAM(w), LPARAM(0), SMTO_ABORTIFHUNG, 300, Some(&mut out)) };
    (r.0 != 0).then_some(out)
}

#[derive(Clone)]
pub enum Id {
    /// Its window, menu, and place in it.
    Classic(i64, isize, u32),
    Ui(Control),
    /// What any window can do.
    Own(i64, Own),
    /// One by the clock.
    Icon(extras::Spot),
    /// Windows' own there: its class, and the first word of its name.
    System(String, String),
    Line,
}

#[derive(Clone, Copy, PartialEq)]
pub enum Own {
    All,
    Minimize,
    Size,
    New,
    Close,
    /// The app's settings, by the key that such apps have for it.
    Settings,
    /// Those of the computer.
    Windows,
}

/// Apps made like a web page (Claude, Discord) and Windows' Terminal open their
/// settings with Ctrl and a comma, wherever they have put the button.
fn comma(id: &str) -> bool {
    let p = std::path::Path::new(id);
    p.with_file_name("resources").join("app.asar").exists()
        || p.file_name().is_some_and(|f| f.eq_ignore_ascii_case("WindowsTerminal.exe"))
}

type Rows = Vec<Row<Id>>;

struct TrayButton {
    /// An app's; else one of Windows' own.
    app: bool,
    /// The one that shows those that are hidden.
    arrow: bool,
    name: String,
    class: String,
    el: IUIAutomationElement,
}

pub struct WindowsMenus {
    uia: IUIAutomation,
    fields: WindowsFields,
    /// Something is open on the screen because of us or a right click.
    open: bool,
    /// Buttons that turned out to open something else than a menu.
    others: HashSet<(String, String)>,
    /// Windows' own icons by the clock, from when the taskbar could be seen.
    system: Vec<(String, String)>,
    /// What was in front before we went to the taskbar.
    from: Option<i64>,
    /// The phone shows an icon's menu, and the real one is below the screen.
    below: bool,
}

/// "&Save\tCtrl+S"
fn split(text: &str) -> (String, String) {
    let (title, key) = text.split_once('\t').unwrap_or((text, ""));
    let title = title.replace("&&", "\u{1}").replace('&', "").replace('\u{1}', "&");
    (title.trim().to_string(), key.trim().to_string())
}

fn line() -> Row<Id> {
    Row { id: Id::Line, title: String::new(), key: String::new(), tick: false, on: false, sub: false }
}

fn plain(id: Id, title: &str) -> Row<Id> {
    Row { id, title: title.into(), key: String::new(), tick: false, on: true, sub: false }
}

// ---------------------------------------------------------------- the classic bar

fn classic_row(h: i64, menu: isize, i: u32) -> Option<Row<Id>> {
    let mut text = [0u16; 260];
    let mut m = MENUITEMINFOW {
        cbSize: size_of::<MENUITEMINFOW>() as u32,
        fMask: MIIM_FTYPE | MIIM_STATE | MIIM_STRING | MIIM_SUBMENU,
        dwTypeData: PWSTR(text.as_mut_ptr()),
        cch: text.len() as u32,
        ..Default::default()
    };
    unsafe { GetMenuItemInfoW(HMENU(menu as *mut _), i, true, &mut m) }.ok()?;
    if m.fType.contains(MFT_SEPARATOR) {
        return Some(line());
    }
    let (title, key) = split(&wide(&text));
    let state = m.fState;
    // Those that the app draws have no text we could read.
    (!title.is_empty()).then(|| Row {
        id: Id::Classic(h, menu, i),
        title, key,
        tick: state.contains(MFS_CHECKED),
        on: !state.contains(MFS_DISABLED),
        sub: !m.hSubMenu.is_invalid(),
    })
}

fn classic_rows(h: i64, menu: isize) -> Rows {
    let n = unsafe { GetMenuItemCount(Some(HMENU(menu as *mut _))) }.max(0) as u32;
    (0..n.min(MOST_ROWS as u32)).filter_map(|i| classic_row(h, menu, i)).collect()
}

/// Apps only bring a menu up to date when it opens, so we say that it does.
fn classic_inside(h: i64, menu: isize, i: u32) -> Option<Rows> {
    let sub = unsafe { GetSubMenu(HMENU(menu as *mut _), i as i32) };
    if sub.is_invalid() {
        return None;
    }
    let tell = |m, w: usize, l: isize| unsafe {
        SendMessageTimeoutW(window(h), m, WPARAM(w), LPARAM(l), SMTO_ABORTIFHUNG, 300, None);
    };
    tell(WM_INITMENU, unsafe { GetMenu(window(h)) }.0 as usize, 0);
    tell(WM_INITMENUPOPUP, sub.0 as usize, i as isize);
    let rows = classic_rows(h, sub.0 as isize);
    tell(WM_UNINITMENUPOPUP, sub.0 as usize, 0);
    Some(rows)
}

fn classic_press(h: i64, menu: isize, i: u32) -> bool {
    let m = HMENU(menu as *mut _);
    unsafe {
        let mut about = MENUINFO { cbSize: size_of::<MENUINFO>() as u32, fMask: MIM_STYLE, ..Default::default() };
        let by_place = GetMenuInfo(m, &mut about).is_ok() && about.dwStyle.contains(MNS_NOTIFYBYPOS);
        let id = GetMenuItemID(m, i as i32);
        // Doesn't wait: it may open a dialog.
        if by_place {
            PostMessageW(Some(window(h)), WM_MENUCOMMAND, WPARAM(i as usize), LPARAM(menu)).is_ok()
        } else {
            id != u32::MAX && PostMessageW(Some(window(h)), WM_COMMAND, WPARAM(id as usize & 0xffff), LPARAM(0)).is_ok()
        }
    }
}

// ----------------------------------------------------------------------- the rest

impl WindowsMenus {
    pub fn start() -> Option<WindowsMenus> {
        let fields = WindowsFields::start()?;
        Some(WindowsMenus { uia: automation()?, fields, open: false, others: HashSet::new(), system: vec![], from: None, below: false })
    }

    /// With everything we ask of a row, all at once.
    fn children(&self, el: &IUIAutomationElement) -> Vec<IUIAutomationElement> {
        let all = || unsafe {
            let cache = self.uia.CreateCacheRequest().ok()?;
            for p in [UIA_ControlTypePropertyId, UIA_NamePropertyId, UIA_AcceleratorKeyPropertyId, UIA_IsEnabledPropertyId,
                UIA_IsOffscreenPropertyId, UIA_IsExpandCollapsePatternAvailablePropertyId, UIA_ExpandCollapseExpandCollapseStatePropertyId,
                UIA_ToggleToggleStatePropertyId, UIA_LegacyIAccessibleStatePropertyId, UIA_AutomationIdPropertyId] {
                cache.AddProperty(p).ok()?;
            }
            let all = el.FindAllBuildCache(TreeScope_Children, &self.uia.ControlViewCondition().ok()?, &cache).ok()?;
            Some((0..all.Length().ok()?.min(400)).filter_map(|i| all.GetElement(i).ok()).collect())
        };
        all().unwrap_or_default()
    }

    fn expands(el: &IUIAutomationElement) -> bool {
        let has = unsafe { el.GetCachedPropertyValue(UIA_IsExpandCollapsePatternAvailablePropertyId) };
        has.is_ok_and(|h| bool::try_from(&h).unwrap_or(false))
    }

    fn leaf(el: &IUIAutomationElement) -> bool {
        let state = unsafe { el.GetCachedPropertyValue(UIA_ExpandCollapseExpandCollapseStatePropertyId) };
        !state.is_ok_and(|s| i32::try_from(&s).unwrap_or(3) != ExpandCollapseState_LeafNode.0)
    }

    /// Whether another menu opens from there.
    fn opens(el: &IUIAutomationElement) -> bool {
        Self::expands(el) && !Self::leaf(el)
    }

    fn row(&self, el: IUIAutomationElement) -> Option<Row<Id>> {
        unsafe {
            let (title, mut key) = split(&el.CachedName().ok()?.to_string());
            if key.is_empty() {
                key = el.CachedAcceleratorKey().map(|k| k.to_string()).unwrap_or_default();
            }
            let number = |p| el.GetCachedPropertyValue(p).ok().and_then(|v| i32::try_from(&v).ok()).unwrap_or(0);
            const CHECKED: i32 = 0x10;
            let tick = number(UIA_ToggleToggleStatePropertyId) == ToggleState_On.0
                || number(UIA_LegacyIAccessibleStatePropertyId) & CHECKED != 0;
            let on = el.CachedIsEnabled().map_or(true, |b| b.as_bool());
            let sub = Self::opens(&el);
            (!title.is_empty()).then_some(())?;
            Some(Row { id: Id::Ui(self.fields.control(el)?), title, key, tick, on, sub })
        }
    }

    /// What is in a menu, however deep the app has put it.
    fn rows(&self, menu: &IUIAutomationElement) -> Rows {
        let end = Instant::now() + Duration::from_millis(1500);
        let (mut out, mut look) = (vec![], self.children(menu));
        look.reverse();
        while let Some(el) = look.pop() {
            if out.len() >= MOST_ROWS || Instant::now() > end {
                break;
            }
            match unsafe { el.CachedControlType() }.unwrap_or_default() {
                t if t == UIA_MenuItemControlTypeId => out.extend(self.row(el)),
                t if t == UIA_SeparatorControlTypeId => out.push(line()),
                _ => look.extend(self.children(&el).into_iter().rev()),
            }
        }
        out
    }

    /// The menus open now, each in a window of its own, the newest first.
    fn all_open(&self) -> Vec<Control> {
        self.open_now().into_iter().map(|m| m.0).collect()
    }

    /// With what is in them.
    fn open_now(&self) -> Vec<(Control, Rows)> {
        let front = unsafe { GetForegroundWindow() };
        let mut out: Vec<(Control, Rows)> = vec![];
        for h in desk::all() {
            if ["Shell_TrayWnd", "Progman", "WorkerW", "DuoHelperOutline"].contains(&class_name(h).as_str())
                || unsafe { in_alt_tab(h) } || !desk::pops_up(h, front) {
                continue;
            }
            let Ok(el) = (unsafe { self.uia.ElementFromHandle(h) }) else { continue };
            let rows = self.rows(&el);
            if rows.iter().any(|r| !r.title.is_empty()) {
                out.extend(self.fields.control(el).map(|c| (c, rows)));
            }
        }
        if out.is_empty() {
            out.extend(self.focused_menu().map(|m| {
                let rows = self.rows(&m.el);
                (m, rows)
            }));
        }
        out
    }

    /// Its own menu is open.
    fn expanded(el: &IUIAutomationElement) -> bool {
        let state = unsafe { el.GetCurrentPropertyValue(UIA_ExpandCollapseExpandCollapseStatePropertyId) };
        state.is_ok_and(|s| i32::try_from(&s).unwrap_or(-1) == ExpandCollapseState_Expanded.0)
    }

    /// The menu that opened from this row. It lies on top of the one with the row.
    /// It may have been open before: the pointer rests on the row. And Windows
    /// takes the same window again for the next one. `was`: one that was there
    /// before counts too, else it may be the last row's, which is about to go.
    fn from_row(&self, c: &Control, before: &[(Control, Rows)], was: bool) -> Option<Rows> {
        let titles = |r: &Rows| r.iter().map(|r| r.title.clone()).collect::<Vec<_>>();
        let has = |r: &Rows| r.iter().any(|r| matches!(&r.id, Id::Ui(o) if o == c));
        let mut now = self.open_now();
        if let Some(i) = now.iter().position(|m| has(&m.1)) {
            now.truncate(i);
        }
        let open = was && Self::expanded(&c.el);
        let i = now.iter().position(|(m, rows)| {
            open || before.iter().find(|b| b.0 == *m).is_none_or(|b| titles(&b.1) != titles(rows))
        })?;
        Some(now.swap_remove(i).1)
    }

    /// Some apps draw theirs in their own window.
    fn focused_menu(&self) -> Option<Control> {
        unsafe {
            let up = self.uia.ControlViewWalker().ok()?;
            let mut at = self.uia.GetFocusedElement().ok()?;
            let mut found = None;
            for _ in 0..12 {
                let kind = at.CurrentControlType().ok()?;
                if kind == UIA_MenuControlTypeId {
                    found = Some(at.clone());
                } else if kind == UIA_WindowControlTypeId || kind == UIA_MenuBarControlTypeId {
                    break;
                }
                let Ok(next) = up.GetParentElement(&at) else { break };
                at = next;
            }
            self.fields.control(found?)
        }
    }

    /// Like a click on it. False if it can't be clicked.
    fn act(&self, el: &IUIAutomationElement) -> bool {
        // One that opens a dialog may not answer in time.
        let done = |r: windows::core::Result<()>| r.map_or_else(|e| e.code().0 as u32 == 0x8013_1505, |_| true);
        unsafe {
            if let Ok(p) = el.GetCurrentPatternAs::<IUIAutomationInvokePattern>(UIA_InvokePatternId) {
                return done(p.Invoke());
            }
            if let Ok(p) = el.GetCurrentPatternAs::<IUIAutomationTogglePattern>(UIA_TogglePatternId) {
                return done(p.Toggle());
            }
            if let Ok(p) = el.GetCurrentPatternAs::<IUIAutomationSelectionItemPattern>(UIA_SelectionItemPatternId) {
                return done(p.Select());
            }
            el.GetCurrentPatternAs::<IUIAutomationLegacyIAccessiblePattern>(UIA_LegacyIAccessiblePatternId)
                .is_ok_and(|p| done(p.DoDefaultAction()))
        }
    }

    fn expand(&self, el: &IUIAutomationElement) -> bool {
        let p = unsafe { el.GetCurrentPatternAs::<IUIAutomationExpandCollapsePattern>(UIA_ExpandCollapsePatternId) };
        p.is_ok_and(|p| unsafe { p.Expand() }.is_ok()) || self.act(el)
    }

    /// The menu bar in the window, or else the buttons in it that open menus.
    fn bar_in(&self, h: HWND, program: &str) -> Rows {
        let Ok(w) = (unsafe { self.uia.ElementFromHandle(h) }) else { return vec![] };
        let end = Instant::now() + Duration::from_millis(1200);
        let (mut buttons, mut look): (Vec<(bool, Row<Id>)>, _) = (vec![], VecDeque::from(self.children(&w)));
        while let Some(el) = look.pop_front() {
            if Instant::now() > end {
                break;
            }
            let kind = unsafe { el.CachedControlType() }.unwrap_or_default();
            let on = unsafe { el.CachedIsEnabled() }.is_ok_and(|b| b.as_bool());
            let off_screen = unsafe { el.CachedIsOffscreen() }.is_ok_and(|b| b.as_bool());
            if kind == UIA_MenuBarControlTypeId {
                // Not the one behind the icon in the title bar.
                let id = unsafe { el.CachedAutomationId() }.map(|s| s.to_string()).unwrap_or_default();
                let rows = if id == "SystemMenuBar" { vec![] } else { self.rows(&el) };
                if rows.iter().any(|r| !r.title.is_empty()) {
                    return rows.into_iter().filter(|r| !r.title.is_empty()).map(|r| Row { sub: true, ..r }).collect();
                }
            } else if kind == UIA_DocumentControlTypeId || kind == UIA_TitleBarControlTypeId || off_screen {
                continue;
            } else if [UIA_ButtonControlTypeId, UIA_SplitButtonControlTypeId, UIA_MenuItemControlTypeId].contains(&kind) {
                if on && Self::expands(&el) {
                    // Browsers call a button with a real menu a leaf, and one with a bubble not.
                    let bubble = !Self::leaf(&el);
                    let row = self.row(el).map(|r| Row { sub: !self.others.contains(&(program.into(), r.title.clone())), ..r });
                    buttons.extend(row.map(|r| (bubble, r)));
                }
            } else {
                look.extend(self.children(&el));
            }
        }
        buttons.sort_by_key(|(bubble, _)| *bubble);
        buttons.truncate(8);
        buttons.into_iter().map(|(_, r)| r).collect()
    }

    /// The same, and the taskbar comes up if it hides: only then it has them.
    fn tray_shown(&self) -> Vec<TrayButton> {
        *BAR_WANTED.lock().unwrap() = Some(Instant::now() + Duration::from_secs(6));
        show_bar();
        let seen = |all: &Vec<TrayButton>| {
            let foot = desk::main_screen().1.rcMonitor.bottom;
            let at = |b: &TrayButton| unsafe { b.el.CurrentBoundingRectangle() };
            all.first().is_some_and(|b| at(b).is_ok_and(|r| r.right > r.left && r.bottom <= foot + 2))
        };
        let mut all = self.tray_buttons();
        if !seen(&all) {
            // Windows' own way to these icons.
            tap(VK_B, Mods { win: true, ..Default::default() });
            let end = Instant::now() + Duration::from_millis(2000);
            while !seen(&all) && Instant::now() < end {
                std::thread::sleep(Duration::from_millis(50));
                all = self.tray_buttons();
            }
            // It slides up.
            std::thread::sleep(Duration::from_millis(200));
        }
        all
    }

    /// Those at the right end of the taskbar.
    fn tray_buttons(&self) -> Vec<TrayButton> {
        let all = || unsafe {
            let bar = self.uia.ElementFromHandle(taskbar()?.hWnd).ok()?;
            let id = |v: &str| self.uia.CreatePropertyCondition(UIA_AutomationIdPropertyId, &VARIANT::from(windows::core::BSTR::from(v)));
            let either = self.uia.CreateOrCondition(&id("SystemTrayIcon").ok()?, &id("NotifyItemIcon").ok()?).ok()?;
            let all = bar.FindAll(TreeScope_Descendants, &either).ok()?;
            let one = |i| {
                let el = all.GetElement(i).ok()?;
                let class = el.CurrentClassName().ok()?.to_string();
                let app = el.CurrentAutomationId().ok()? == "NotifyItemIcon";
                Some(TrayButton { app, arrow: !app && class == "SystemTray.NormalButton", name: el.CurrentName().ok()?.to_string(), class, el })
            };
            Some((0..all.Length().ok()?).filter_map(one).filter(|b| b.class != "SystemTray.ShowDesktopButton").collect())
        };
        all().unwrap_or_default()
    }

    fn click_icon(&self, s: &extras::Spot, right: bool) -> bool {
        let buttons = self.tray_shown();
        let Some(mut at) = extras::place(s) else { return false };
        let arrow = buttons.into_iter().find(|b| b.arrow);
        let of_arrow = arrow.as_ref().and_then(|a| unsafe { a.el.CurrentBoundingRectangle() }.ok());
        let hidden = |r: &RECT| of_arrow.is_some_and(|a| ((r.left + r.right) / 2 - (a.left + a.right) / 2).abs() < 4 && (r.top - a.top).abs() < 4);
        if hidden(&at) {
            if extras::flyout().is_none() && !arrow.is_some_and(|a| self.act(&a.el)) {
                return false;
            }
            let end = Instant::now() + Duration::from_millis(2000);
            while hidden(&at) {
                if Instant::now() > end {
                    eprintln!("duohelper: the icons behind the arrow don't show");
                    return false;
                }
                std::thread::sleep(Duration::from_millis(40));
                at = extras::place(s).unwrap_or(at);
            }
            // It slides in.
            std::thread::sleep(Duration::from_millis(200));
            at = extras::place(s).unwrap_or(at);
        }
        let p = POINT { x: (at.left + at.right) / 2, y: (at.top + at.bottom) / 2 };
        let mut el = unsafe { self.uia.ElementFromPoint(p) }.ok();
        // The picture in it, maybe.
        for _ in 0..3 {
            let Some(e) = &el else { break };
            if unsafe { e.CurrentAutomationId() }.is_ok_and(|i| i == "NotifyItemIcon") {
                return if right { self.right_click(e) } else { self.act(e) };
            }
            el = unsafe { self.uia.ControlViewWalker().and_then(|w| w.GetParentElement(e)) }.ok();
        }
        eprintln!("duohelper: no icon at {}, {}", p.x, p.y);
        false
    }

    /// With the pointer, which goes back to where it was.
    fn right_click(&self, el: &IUIAutomationElement) -> bool {
        unsafe {
            let Ok(r) = el.CurrentBoundingRectangle() else { return false };
            let mut was = POINT::default();
            let _ = GetCursorPos(&mut was);
            if SetCursorPos((r.left + r.right) / 2, (r.top + r.bottom) / 2).is_err() {
                return false;
            }
            std::thread::sleep(Duration::from_millis(60));
            let button = |f| INPUT { r#type: INPUT_MOUSE, Anonymous: INPUT_0 { mi: MOUSEINPUT { dwFlags: f, ..Default::default() } } };
            send(&[button(MOUSEEVENTF_RIGHTDOWN), button(MOUSEEVENTF_RIGHTUP)]);
            std::thread::sleep(Duration::from_millis(250));
            let _ = SetCursorPos(was.x, was.y);
            true
        }
    }

    /// Closes what is behind the arrow, if that is still open. Whoever was in front is there again, unless something came.
    fn shut(&mut self) {
        self.leave_icons();
        *BAR_WANTED.lock().unwrap() = None;
        put_bar_away();
    }

    fn leave_icons(&mut self) {
        let from = self.from.take();
        let ours = || ["Shell_TrayWnd", "TopLevelWindowForOverflowXamlIsland"].contains(&&class_name(unsafe { GetForegroundWindow() })[..]);
        // The flyout goes with that. No Escape at first: it may go by itself just
        // now, and then the window before would get the key.
        for i in 0..6 {
            if let Some(h) = from.filter(|_| ours() || unsafe { GetForegroundWindow() }.is_invalid()) {
                send(&[INPUT { r#type: INPUT_MOUSE, ..Default::default() }]);
                let _ = unsafe { SetForegroundWindow(window(h)) };
            }
            if !ours() && i > 1 {
                return;
            }
            // It takes a moment to go, and gives way to the taskbar.
            std::thread::sleep(Duration::from_millis(80));
        }
        self.escape();
    }

    /// The phone shows this menu itself, so the real one waits below the screen.
    fn aside(&self, rows: Rows) -> Rows {
        if !self.below {
            return rows;
        }
        let foot = unsafe { GetSystemMetrics(SM_YVIRTUALSCREEN) + GetSystemMetrics(SM_CYVIRTUALSCREEN) };
        for h in desk::all().into_iter().filter(|&h| classic_menu(h)) {
            let mut r = RECT::default();
            if unsafe { GetWindowRect(h, &mut r) }.is_ok() {
                let flags = SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOOWNERZORDER | SWP_ASYNCWINDOWPOS;
                let _ = unsafe { SetWindowPos(h, None, r.left, foot + 40, 0, 0, flags) };
            }
        }
        std::thread::sleep(Duration::from_millis(60));
        // Where a row is belongs to what Windows knows it by.
        let titles = |r: &Rows| r.iter().map(|r| r.title.clone()).collect::<Vec<_>>();
        self.open_now().into_iter().map(|m| m.1).find(|r| titles(r) == titles(&rows)).unwrap_or(rows)
    }

    /// Chooses a row of a menu below the screen, which no pointer reaches, as with
    /// the arrow keys. Its menu.
    fn choose(&self, c: &Control, title: &str) -> Option<HWND> {
        const MN_CLOSEHIERARCHY: u32 = 0x1E4;
        const MN_SELECTITEM: u32 = 0x1E5;
        if !self.below {
            return None;
        }
        let open: Vec<(HWND, Rows)> = desk::all().into_iter().filter(|&h| classic_menu(h))
            .filter_map(|h| Some((h, self.rows(&unsafe { self.uia.ElementFromHandle(h) }.ok()?)))).collect();
        let same = |r: &Row<Id>| matches!(&r.id, Id::Ui(o) if o == c);
        let (h, _) = open.iter().find(|m| m.1.iter().any(same)).or_else(|| open.iter().find(|m| m.1.iter().any(|r| r.title == title)))?;
        let m = menu_of(*h)?;
        let n = unsafe { GetMenuItemCount(Some(HMENU(m as *mut _))) }.max(0) as u32;
        let at = (0..n).find(|&i| classic_row(0, m, i).is_some_and(|r| r.title == title && r.on))?;
        // A menu open inside this one would get the keys.
        tell_menu(*h, MN_CLOSEHIERARCHY, 0)?;
        tell_menu(*h, MN_SELECTITEM, at as usize)?;
        std::thread::sleep(Duration::from_millis(60));
        Some(*h)
    }

    fn program(&self) -> String {
        app_id(unsafe { GetAncestor(GetForegroundWindow(), GA_ROOTOWNER) }).unwrap_or_default()
    }

    fn escape(&self) {
        tap(VK_ESCAPE, Mods::default());
    }
}

/// The window in front. The taskbar keeps the front after something it opened, then it's the first window behind it.
fn app_in_front() -> Option<HWND> {
    let h = unsafe { GetForegroundWindow() };
    let shell = ["Shell_TrayWnd", "Shell_SecondaryTrayWnd", "TopLevelWindowForOverflowXamlIsland", "ControlCenterWindow"];
    if !h.is_invalid() && !shell.contains(&&class_name(h)[..]) {
        return Some(h);
    }
    alt_tab_windows().into_iter().find(|&h| !unsafe { IsIconic(h) }.as_bool())
}

impl Menus for WindowsMenus {
    type Id = Id;

    fn opened(&mut self) -> Option<Rows> {
        let menu = self.all_open().into_iter().next()?;
        self.open = true;
        Some(self.rows(&menu.el))
    }

    fn inside(&mut self, row: &Row<Id>) -> Option<(Rows, bool)> {
        let c = match &row.id {
            Id::Classic(h, menu, i) => return Some((classic_inside(*h, *menu, *i)?, false)),
            Id::Own(h, Own::All) => {
                let big = unsafe { IsZoomed(window(*h)) }.as_bool();
                let row = |what, title| plain(Id::Own(*h, what), title);
                let mut rows = vec![
                    row(Own::Minimize, "Minimize"), row(Own::Size, if big { "Restore" } else { "Maximize" }),
                    line(), row(Own::New, "New window"), row(Own::Close, "Close"),
                ];
                if app_id(window(*h)).is_some_and(|id| comma(&id)) {
                    rows.extend([line(), Row { key: "Ctrl+,".into(), ..row(Own::Settings, "Settings") }]);
                }
                return Some((rows, false));
            }
            Id::Own(..) | Id::Icon(_) | Id::System(..) | Id::Line => return None,
            Id::Ui(c) => c,
        };
        let before = self.open_now();
        if Self::expanded(&c.el) {
            if let Some(rows) = self.from_row(c, &before, true) {
                self.open = true;
                return Some((self.aside(rows), true));
            }
        }
        const MN_OPENHIERARCHY: u32 = 0x1E3;
        let chosen = self.choose(c, &row.title).and_then(|h| tell_menu(h, MN_OPENHIERARCHY, 0));
        if chosen.is_none() && !self.expand(&c.el) {
            eprintln!("duohelper: a menu in a menu can't be opened");
            return None;
        }
        // In a menu it can take a while: Windows looks for the apps that open a file.
        let start = Instant::now();
        let end = start + Duration::from_millis(if before.is_empty() { 1500 } else { 4000 });
        while Instant::now() < end {
            std::thread::sleep(Duration::from_millis(30));
            if let Some(rows) = self.from_row(c, &before, start.elapsed() > Duration::from_millis(900)) {
                self.open = true;
                return Some((self.aside(rows), true));
            }
            // Or below the row itself.
            let rows = self.rows(&c.el);
            if rows.iter().any(|r| !r.title.is_empty()) {
                self.open = true;
                return Some((self.aside(rows), true));
            }
        }
        if !before.is_empty() {
            let now: Vec<_> = self.open_now().iter().map(|m| m.1.len()).collect();
            eprintln!("duohelper: no menu came from a row in a menu; open: {now:?}, before: {}, expanded: {}", before.len(), Self::expanded(&c.el));
            return None;
        }
        // It opened something else. Next time it is a row to choose instead.
        self.others.insert((self.program(), row.title.clone()));
        self.escape();
        None
    }

    fn press(&mut self, row: &Row<Id>) -> bool {
        match &row.id {
            Id::Classic(h, menu, i) => {
                let same = classic_row(*h, *menu, *i).is_some_and(|r| r.title == row.title && r.on && !r.sub);
                same && classic_press(*h, *menu, *i)
            }
            Id::Ui(c) => {
                let name = unsafe { c.el.CurrentName() }.map(|n| split(&n.to_string()).0).unwrap_or_default();
                let on = unsafe { c.el.CurrentIsEnabled() }.map_or(true, |b| b.as_bool());
                let enter = |h| unsafe {
                    PostMessageW(Some(h), WM_KEYDOWN, WPARAM(VK_RETURN.0 as usize), LPARAM(1)).is_ok()
                };
                let ok = name == row.title && on && self.choose(c, &name).map_or_else(|| self.act(&c.el), enter);
                self.open &= !ok;
                self.below &= !ok;
                ok
            }
            Id::Own(n, what) => unsafe {
                let h = window(*n);
                match what {
                    Own::Minimize => ShowWindowAsync(h, SW_MINIMIZE).as_bool(),
                    Own::Size => ShowWindowAsync(h, if IsZoomed(h).as_bool() { SW_RESTORE } else { SW_MAXIMIZE }).as_bool(),
                    Own::Close => PostMessageW(Some(h), WM_SYSCOMMAND, WPARAM(SC_CLOSE as usize), LPARAM(0)).is_ok(),
                    Own::New => app_id(h).is_some_and(|id| {
                        send(&[INPUT { r#type: INPUT_MOUSE, ..Default::default() }]);
                        let _ = AllowSetForegroundWindow(ASFW_ANY);
                        start(&id).is_ok()
                    }),
                    Own::Settings => {
                        tap(VK_OEM_COMMA, Mods { ctrl: true, ..Default::default() });
                        true
                    }
                    Own::Windows => {
                        send(&[INPUT { r#type: INPUT_MOUSE, ..Default::default() }]);
                        let _ = AllowSetForegroundWindow(ASFW_ANY);
                        start("ms-settings:").is_ok()
                    }
                    Own::All => false,
                }
            },
            Id::Icon(_) | Id::System(..) => self.click(row, false).0,
            Id::Line => false,
        }
    }

    fn close(&mut self) {
        self.below = false;
        if !std::mem::take(&mut self.open) {
            return;
        }
        if end_menus() {
            std::thread::sleep(Duration::from_millis(150));
        }
        // One for each menu in a menu.
        for _ in 0..4 {
            if self.all_open().is_empty() {
                break;
            }
            self.escape();
            std::thread::sleep(Duration::from_millis(120));
        }
        self.shut();
    }

    fn bar(&mut self, pid: Option<i64>) -> Option<(i64, String, Rows)> {
        let process = |h: HWND| {
            let mut p = 0;
            unsafe { GetWindowThreadProcessId(h, Some(&mut p)) };
            i64::from(p)
        };
        let front = unsafe { GetAncestor(GetForegroundWindow(), GA_ROOTOWNER) };
        let here = |h: &HWND| pid.is_none_or(|p| p == process(*h)) && unsafe { in_alt_tab(*h) };
        let h = Some(front).filter(here).or_else(|| alt_tab_windows().into_iter().find(|h| pid.is_some() && here(h)))?;
        let id = app_id(h)?;
        let name = app_name(&id);
        let own = Row { sub: true, ..plain(Id::Own(number(h), Own::All), &name) };
        let mut rows = vec![own];
        let classic = unsafe { GetMenu(h) };
        let bar = if classic.is_invalid() { vec![] } else { classic_rows(number(h), classic.0 as isize) };
        rows.extend(if bar.is_empty() { self.bar_in(h, &id) } else { bar });
        rows.extend([line(), plain(Id::Own(number(h), Own::Windows), "Windows Settings")]);
        Some((process(h), name, rows))
    }

    fn icons(&mut self) -> Option<Vec<Icon<Id>>> {
        let mut out = extras::apps();
        let start = Instant::now();
        let word = |b: TrayButton| (b.class, b.name.split_whitespace().next().unwrap_or("").to_string());
        let mut all = self.tray_buttons();
        if all.is_empty() && self.system.is_empty() {
            self.from = app_in_front().map(number);
            all = self.tray_shown();
            self.shut();
        }
        let seen: Vec<_> = all.into_iter().filter(|b| !b.app && !b.arrow).map(word).collect();
        if !seen.is_empty() {
            self.system = seen;
        }
        if start.elapsed() > Duration::from_millis(1000) {
            eprintln!("duohelper: the taskbar took {:?} for its icons", start.elapsed());
        }
        for (class, first) in self.system.clone() {
            // The first word says what it is, in Windows' language; the class
            // helps where that isn't English.
            let sign = match (&first[..], &class[..]) {
                ("Volume", _) => 0xE767,
                ("Network", _) | (_, "SystemTray.AccentButton") => 0xE701,
                ("Clock", _) | (_, "SystemTray.OmniButtonLeft") => 0xE823,
                ("Battery" | "Power", _) => 0xE83F,
                ("Notifications", _) => 0xEA8F,
                _ => 0xE712,
            };
            let row = Row { id: Id::System(class.clone(), first.clone()), title: first.clone(), key: String::new(), tick: false, on: true, sub: false };
            out.push(Icon { app: format!("{class} {first}"), name: first, program: String::new(), png: extras::sign(sign), size: (24.0, 24.0), row });
        }
        Some(out)
    }

    fn click(&mut self, icon: &Row<Id>, right: bool) -> (bool, Rows) {
        self.below = false;
        let before = self.all_open();
        self.from = app_in_front().map(number);
        let ok = match &icon.id {
            Id::Icon(s) => self.click_icon(s, right),
            Id::System(class, first) => {
                let same = |b: &TrayButton| b.class == *class && b.name.split_whitespace().next().unwrap_or("") == first;
                let b = self.tray_shown().into_iter().find(same);
                b.is_some_and(|b| if right { self.right_click(&b.el) } else { self.act(&b.el) })
            }
            _ => false,
        };
        if !ok {
            self.shut();
            return (false, vec![]);
        }
        let end = Instant::now() + Duration::from_millis(if right { 1500 } else { 700 });
        while Instant::now() < end {
            std::thread::sleep(Duration::from_millis(40));
            if let Some(new) = self.all_open().into_iter().find(|m| !before.contains(m)) {
                let rows = self.rows(&new.el);
                if !rows.is_empty() {
                    self.open = true;
                    if matches!(icon.id, Id::Icon(_)) && unsafe { new.el.CurrentNativeWindowHandle() }.is_ok_and(|h| classic_menu(h) && {
                        let own = menu_of(h).map(|m| classic_rows(0, m)).unwrap_or_default();
                        // Else its app draws them, and only the pointer can choose.
                        self.below = rows.iter().all(|r| own.iter().any(|o| o.title == r.title));
                        true
                    }) {
                        // The phone has it now. Its app, not Windows, keeps it open.
                        self.shut();
                        return (true, self.aside(rows));
                    }
                    return (true, rows);
                }
            }
        }
        self.shut();
        (true, vec![])
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn titles_and_keys() {
        let s = |t| super::split(t);
        assert_eq!(s("&Save\tCtrl+S"), ("Save".into(), "Ctrl+S".into()));
        assert_eq!(s("Drag && drop"), ("Drag & drop".into(), String::new()));
    }
}
