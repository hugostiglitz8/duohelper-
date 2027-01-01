//! Windows 10 (2004) and 11.
//!
//! - Apps: the same windows Alt+Tab shows, grouped by program.
//! - Auto keyboard: UI Automation, what screen readers use, says which control
//!   has the focus and whether it takes text.
//! - Screen size: a virtual monitor (the open-source Virtual Display Driver).
//!   While the phone is connected it is the only screen, at the phone's size.
//!   That layout is never saved, so Windows itself goes back to the normal one
//!   after a restart, whatever happens to us.
//! - One app at a time: while the phone is folded, windows are maximized as they
//!   come to the front. When it has gone they are where they were.

#[path = "windows/desk.rs"]
mod desk;
#[path = "windows/extras.rs"]
mod extras;
#[path = "windows/fields.rs"]
mod fields;
#[path = "windows/menus.rs"]
mod menus;
#[path = "windows/remote.rs"]
mod remote;
#[path = "windows/taskbar.rs"]
mod taskbar;
#[path = "windows/scrolls.rs"]
mod scrolls;
#[path = "windows/toolbar.rs"]
mod toolbar;
#[path = "windows/touch.rs"]
mod touch;
#[path = "windows/tray.rs"]
mod tray;

use crate::desk::Desk;
use crate::remote::Act;
use crate::server::{App, AppList, Focus, Front, Host, OnPicture, Picture, Posture, Window};
use crate::typing::OnAnswer;
use serde_json::Value;
use std::collections::{HashMap, HashSet};
use std::os::windows::io::IntoRawHandle;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::mpsc::{channel, Sender};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use windows::core::{w, Interface, HSTRING, PWSTR};
use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Dwm::{DwmGetWindowAttribute, DWMWA_CLOAKED, DWMWA_EXTENDED_FRAME_BOUNDS};
use windows::Win32::Graphics::Gdi::*;
use windows::Win32::Storage::EnhancedStorage::{
    PKEY_AppUserModel_ID, PKEY_FileDescription, PKEY_Link_Arguments, PKEY_Link_TargetParsingPath,
};
use windows::Win32::Storage::Xps::{PrintWindow, PRINT_WINDOW_FLAGS};
use windows::Win32::System::Com::*;
use windows::Win32::System::Console::*;
use windows::Win32::System::RemoteDesktop::{ProcessIdToSessionId, WTSGetActiveConsoleSessionId};
use windows::Win32::System::StationsAndDesktops::*;
use windows::Win32::System::Threading::*;
use windows::Win32::System::Variant::VARIANT;
use windows::Win32::UI::Accessibility::*;
use windows::Win32::UI::HiDpi::*;
use windows::Win32::UI::Input::KeyboardAndMouse::*;
use windows::Win32::UI::Shell::PropertiesSystem::{IPropertyStore, SHGetPropertyStoreForWindow};
use windows::Win32::UI::Shell::*;
use windows::Win32::UI::WindowsAndMessaging::*;

pub fn init() {
    unsafe {
        // Real pixels everywhere, also on scaled screens.
        let _ = SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        if std::env::args().len() > 1 {
            // Started from a terminal: a windowless program has to ask for it.
            if GetStdHandle(STD_OUTPUT_HANDLE).map_or(true, |h| h.is_invalid()) {
                let _ = AttachConsole(ATTACH_PARENT_PROCESS);
            }
        } else if let Some(dir) = std::env::var_os("LOCALAPPDATA") {
            let log = std::path::Path::new(&dir).join("DuoHelper.log");
            if let Ok(f) = std::fs::File::create(log) {
                let _ = SetStdHandle(STD_ERROR_HANDLE, HANDLE(f.into_raw_handle()));
            }
        }
    }
}

fn automation() -> Option<IUIAutomation> {
    let uia = unsafe { CoCreateInstance::<_, IUIAutomation>(&CUIAutomation8, None, CLSCTX_INPROC_SERVER) }
        .map_err(|e| eprintln!("duohelper: no UI Automation: {e}"))
        .ok();
    if let Some(u) = uia.as_ref().and_then(|u| u.cast::<IUIAutomation2>().ok()) {
        // A stuck app must not hold up the phone.
        unsafe {
            let _ = u.SetConnectionTimeout(400);
            let _ = u.SetTransactionTimeout(400);
        }
    }
    uia
}

pub fn new() -> Windows {
    let uia = automation();
    let typist = crate::typing::typist(fields::WindowsFields::start);
    let menus = crate::menus::reader(menus::WindowsMenus::start);
    Windows {
        uia,
        typist,
        menus,
        names: HashMap::new(),
        windows: HashMap::new(),
        programs: HashMap::new(),
        posture: Posture::Away,
        homes: vec![],
        filled: vec![],
        seen: HashSet::new(),
        used: vec![],
        put_away: vec![],
        tucked: vec![],
        photos: Arc::default(),
        photographer: photographer(),
        outline: None,
        one_size: HashMap::new(),
        middle: HashMap::new(),
        fit_at: None,
        bar_up: None,
        bar_edge: true,
        bar_called: false,
        pad: remote::Pad::default(),
        taskbar: taskbar::Taskbar::default(),
        toolbars: crate::toolbar::reader(toolbar::WindowsToolbars::start),
        scrolls: scrolls::start(),
        touches: touch::start(),
    }
}

/// Is our user the one at the screen? With fast user switching every signed-in
/// user has a helper, but there is only one port.
pub fn on_screen() -> bool {
    let mut ours = 0;
    unsafe {
        ProcessIdToSessionId(GetCurrentProcessId(), &mut ours).is_err()
            || WTSGetActiveConsoleSessionId() == ours
    }
}

/// `--add-screen path\MttVDD.inf`, for the installer: adds the virtual monitor.
pub fn add_screen(inf: &str) -> Result<(), String> {
    driver::add(inf).map_err(|e| e.message())
}

/// `--screens`: changes nothing.
pub fn screens() -> Result<String, String> {
    screens::list()
}

/// How long a window may take to be minimized.
const LEAVING: Duration = Duration::from_secs(2);

pub struct Windows {
    uia: Option<IUIAutomation>,
    typist: Sender<(Value, OnAnswer)>,
    menus: Sender<(Value, OnAnswer)>,
    names: HashMap<String, String>,
    /// The frontmost window of each app.
    windows: HashMap<String, HWND>,
    /// The program behind each library entry that starts one without arguments.
    programs: HashMap<String, String>,
    posture: Posture,
    /// Where the windows were before the screen became the phone's.
    homes: Vec<(HWND, WINDOWPLACEMENT)>,
    /// The windows we maximized.
    filled: Vec<HWND>,
    /// The windows we have dealt with. One made smaller by hand stays so until
    /// its app is picked again.
    seen: HashSet<isize>,
    /// The windows, the one used last first.
    used: Vec<HWND>,
    /// The windows we minimized to show the desktop, front to back.
    put_away: Vec<HWND>,
    /// The same, and since when, but kept until they are open again: the ones
    /// nobody picked come back when the phone has left.
    tucked: Vec<(HWND, Instant)>,
    /// Of windows that are minimized now, from just before: Windows doesn't draw them.
    photos: Arc<Mutex<HashMap<i64, Photo>>>,
    photographer: Sender<Box<dyn FnOnce() + Send>>,
    /// Our window that shows where another one goes, once there was one.
    outline: Option<Option<i64>>,
    /// Windows with one size only, and that size in points: see `keep_size`.
    one_size: HashMap<isize, (f64, f64)>,
    /// The screen they were put in the middle of.
    middle: HashMap<isize, RECT>,
    fit_at: Option<Instant>,
    /// The hidden taskbar shows, since then.
    bar_up: Option<Instant>,
    /// The pointer is at the screen's lower edge, and somebody moved it there for
    /// the taskbar.
    bar_edge: bool,
    bar_called: bool,
    pad: remote::Pad,
    taskbar: taskbar::Taskbar,
    toolbars: Sender<(Value, OnAnswer)>,
    scrolls: Sender<scrolls::Ask>,
    /// None: no real touches here.
    touches: Option<Sender<Value>>,
}

impl Windows {
    fn to_front(&mut self, h: HWND) {
        self.put_away.clear();
        unsafe {
            if IsIconic(h).as_bool() {
                let _ = ShowWindow(h, SW_RESTORE);
            }
            if self.posture == Posture::Folded {
                self.seen.remove(&(h.0 as isize));
                self.fill_once(h);
            }
            // Windows only lets the program with the latest input change the
            // front window. An empty mouse event makes that us.
            send(&[INPUT { r#type: INPUT_MOUSE, ..Default::default() }]);
            if !SetForegroundWindow(h).as_bool() {
                eprintln!("duohelper: Windows wouldn't bring {} forward", app_id(h).unwrap_or_default());
            }
            // Wine leaves it behind the others.
            let _ = SetWindowPos(h, Some(HWND_TOP), 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_ASYNCWINDOWPOS);
        }
    }

    /// Ahead of minimizing them. A busy app draws itself late or never, so this
    /// waits a moment only, and then goes without.
    fn remember_looks(&self, all: Vec<HWND>) {
        let photos = self.photos.clone();
        let all: Vec<i64> = all.into_iter().map(number).collect();
        let (done, wait) = channel();
        let _ = self.photographer.send(Box::new(move || {
            for n in all {
                let iconic = || unsafe { IsIconic(window(n)) }.as_bool();
                if iconic() {
                    continue;
                }
                let p = photo(window(n), 420);
                if let Some(p) = p.filter(|_| !iconic()) {
                    photos.lock().unwrap().insert(n, p);
                }
            }
            let _ = done.send(());
        }));
        let _ = wait.recv_timeout(Duration::from_millis(800));
    }

    /// Forgets the windows that are open again: they are the user's own business.
    fn tidy_tucked(&mut self) {
        self.tucked.retain(|&(h, since)| unsafe {
            // They take a moment to go.
            IsWindow(Some(h)).as_bool() && (IsIconic(h).as_bool() || since.elapsed() < LEAVING)
        });
    }

    /// Brings back what "show desktop" put away and nobody picked since.
    fn untuck(&mut self) -> Vec<HWND> {
        self.tidy_tucked();
        self.put_away.clear();
        std::mem::take(&mut self.tucked).into_iter().map(|(h, _)| h).collect()
    }

    fn fill_once(&mut self, h: HWND) {
        unsafe {
            let style = WINDOW_STYLE(GetWindowLongPtrW(h, GWL_STYLE) as u32);
            // Not dialogs, games and the desktop.
            if !in_alt_tab(h) || !style.contains(WS_MAXIMIZEBOX) || IsIconic(h).as_bool() {
                return;
            }
            if self.seen.insert(h.0 as isize) && !IsZoomed(h).as_bool() {
                self.filled.push(h);
                let _ = ShowWindowAsync(h, SW_MAXIMIZE);
            }
        }
    }

    /// Its size, unless it is the screen's: then it is a game, or Windows made it so.
    fn note_size(&mut self, h: HWND) {
        self.one_size.retain(|&h, _| unsafe { IsWindow(Some(HWND(h as *mut _))) }.as_bool());
        self.middle.retain(|h, _| self.one_size.contains_key(h));
        let Some((r, screen)) = one_size(h) else { return };
        if r != screen.0 {
            let size = (f64::from(r.right - r.left) / screen.1, f64::from(r.bottom - r.top) / screen.1);
            // Not a few pixels more with every turn.
            let near = |s: &(f64, f64)| (s.0 - size.0).abs() < 4.0 && (s.1 - size.1).abs() < 4.0;
            if !self.one_size.get(&(h.0 as isize)).is_some_and(near) {
                self.one_size.insert(h.0 as isize, size);
            }
        }
    }

    /// A window that only has one size, such as a mixer's. If it once covers the
    /// whole screen, Windows takes it for a game and makes it as big as every
    /// screen that comes: it gets its own size back. On the folded phone it begins
    /// in the middle, after each turn as well.
    fn keep_size(&mut self, h: HWND) {
        let Some((r, (screen, scale))) = one_size(h) else { return };
        let n = h.0 as isize;
        // Windows and the app move it as well while the screen changes.
        let changing = self.fit_at.is_some_and(|t| t.elapsed() < Duration::from_millis(2500));
        if !changing && !self.one_size.contains_key(&n) {
            self.note_size(h);
        }
        let Some(&(w, h_)) = self.one_size.get(&n) else { return };
        // The scaling follows the size, so then it isn't as big as the screen any more.
        let off = |now: i32, own: f64| (f64::from(now) - own * scale).abs() > 4.0 * scale;
        let blown = r == screen || changing && (off(r.right - r.left, w) || off(r.bottom - r.top, h_));
        let (w, h_) = if blown {
            ((w * scale).round() as i32, (h_ * scale).round() as i32)
        } else {
            (r.right - r.left, r.bottom - r.top)
        };
        let begins = self.posture == Posture::Folded && (changing || self.middle.get(&n) != Some(&screen));
        if !blown && !begins {
            return;
        }
        self.middle.insert(n, screen);
        let (x, y) = ((screen.left + screen.right - w) / 2, (screen.top + screen.bottom - h_) / 2);
        if blown || (r.left, r.top) != (x, y) {
            let flags = SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOOWNERZORDER | SWP_ASYNCWINDOWPOS;
            let _ = unsafe { SetWindowPos(h, None, x, y, w, h_, if blown { flags } else { flags | SWP_NOSIZE }) };
        }
    }

    /// The windows we maximized get their own size again, if that is still ours.
    fn unfill(&mut self) {
        for h in std::mem::take(&mut self.filled) {
            unsafe {
                if IsWindow(Some(h)).as_bool() && IsZoomed(h).as_bool() {
                    let _ = ShowWindowAsync(h, SW_RESTORE);
                }
            }
        }
        self.seen.clear();
    }

    fn windows_home(&mut self) {
        let homes = std::mem::take(&mut self.homes);
        self.filled.retain(|h| !homes.iter().any(|(o, _)| o == h));
        let away = self.untuck();
        for &h in away.iter().filter(|h| !homes.iter().any(|(o, _)| o == *h)) {
            unsafe {
                let _ = ShowWindowAsync(h, SW_SHOWNOACTIVATE);
            }
        }
        if homes.is_empty() {
            return;
        }
        // Minimized meanwhile, or then: that stays.
        let homes: Vec<(i64, WINDOWPLACEMENT)> = homes
            .into_iter()
            .filter(|(h, _)| !unsafe { IsIconic(*h) }.as_bool() || away.contains(h))
            .map(|(h, p)| (number(h), p))
            .collect();
        // Twice: a window that is still getting used to the other scaling ends up
        // a few pixels off.
        for _ in 0..2 {
            homes.iter().for_each(|&(n, p)| put_back(n, p));
            std::thread::sleep(Duration::from_millis(700));
        }
        // Seconds later Windows sometimes moves them all once more, to where it
        // thinks they were on this screen. Until somebody uses the computer again
        // they go back.
        let (mine, from, input) = (HOMING.fetch_add(1, Ordering::SeqCst) + 1, Instant::now(), last_input());
        std::thread::spawn(move || {
            let mut tries: HashMap<i64, u8> = HashMap::new();
            while from.elapsed() < Duration::from_secs(12) {
                std::thread::sleep(Duration::from_millis(400));
                if HOMING.load(Ordering::SeqCst) != mine || last_input() != input {
                    return;
                }
                // Some take another place than they are given: those stay there.
                let mut again = |n: i64| {
                    let t = tries.entry(n).or_default();
                    *t += 1;
                    *t <= 4
                };
                let moved: Vec<_> = homes.iter().filter(|(n, p)| strayed(*n, p) && again(*n)).collect();
                if !moved.is_empty() {
                    eprintln!("duohelper: Windows moved {} windows after {:?}, they go back", moved.len(), from.elapsed());
                    moved.into_iter().for_each(|&(n, p)| put_back(n, p));
                }
            }
        });
    }
}

/// The start menu, the search, the panels by the clock, the pictures over the
/// taskbar's icons, and menus.
const BAR_PANELS: &[&str] = &[
    "ControlCenterWindow", "TopLevelWindowForOverflowXamlIsland", "Windows.UI.Core.CoreWindow", "XamlExplorerHostIslandWindow",
    "Shell_InputSwitchTopLevelWindow", "TaskListThumbnailWnd", "#32768",
];

/// It is there again, if `dock_stays_away` took it away: for its icons, once the
/// phone is gone, and when we start after being killed.
fn show_bar() {
    if let Some(b) = taskbar().filter(|b| !unsafe { IsWindowVisible(b.hWnd) }.as_bool()) {
        let _ = unsafe { ShowWindow(b.hWnd, SW_SHOWNA) };
    }
}

/// When a phone last had the taskbar hidden for as long as it is there.
static BAR_GUARDED: Mutex<Option<Instant>> = Mutex::new(None);

/// Its icons have done their work: not half a second later.
fn put_bar_away() {
    if BAR_GUARDED.lock().unwrap().is_some_and(|t| t.elapsed() < Duration::from_secs(1)) {
        if let Some(b) = taskbar() {
            let _ = unsafe { ShowWindow(b.hWnd, SW_HIDE) };
        }
    }
}

fn to_desktop() {
    if let Ok(h) = unsafe { FindWindowW(w!("Progman"), None) } {
        let _ = unsafe { SetForegroundWindow(h) };
    }
}

/// Where a window is that nobody can make bigger or smaller, with its screen and
/// the pixels to a point there.
fn one_size(h: HWND) -> Option<(RECT, (RECT, f64))> {
    unsafe {
        let style = WINDOW_STYLE(GetWindowLongPtrW(h, GWL_STYLE) as u32);
        let movable = style.contains(WS_CAPTION) || style.contains(WS_MINIMIZEBOX);
        if !movable || style.contains(WS_THICKFRAME) || style.contains(WS_MAXIMIZEBOX) || !in_alt_tab(h) {
            return None;
        }
        if IsIconic(h).as_bool() || IsZoomed(h).as_bool() {
            return None;
        }
        let screen = MonitorFromWindow(h, MONITOR_DEFAULTTONEAREST);
        let mut m = MONITORINFO { cbSize: size_of::<MONITORINFO>() as u32, ..Default::default() };
        let mut r = RECT::default();
        (GetMonitorInfoW(screen, &mut m).as_bool() && GetWindowRect(h, &mut r).is_ok()).then(|| (r, (m.rcMonitor, desk::scale(screen))))
    }
}

/// Goes up when the windows' old places don't count any more.
static HOMING: AtomicU32 = AtomicU32::new(0);

fn last_input() -> u32 {
    let mut i = LASTINPUTINFO { cbSize: size_of::<LASTINPUTINFO>() as u32, ..Default::default() };
    let _ = unsafe { GetLastInputInfo(&mut i) };
    i.dwTime
}

fn strayed(n: i64, p: &WINDOWPLACEMENT) -> bool {
    let mut now = WINDOWPLACEMENT { length: size_of::<WINDOWPLACEMENT>() as u32, ..Default::default() };
    let open = unsafe { !IsIconic(window(n)).as_bool() && GetWindowPlacement(window(n), &mut now).is_ok() };
    open && now.rcNormalPosition != p.rcNormalPosition
}

fn put_back(n: i64, mut p: WINDOWPLACEMENT) {
    p.flags |= WPF_ASYNCWINDOWPLACEMENT; // the app may be stuck
    if p.showCmd != SW_SHOWMAXIMIZED.0 as u32 {
        p.showCmd = SW_SHOWNOACTIVATE.0 as u32;
    }
    unsafe {
        if IsWindow(Some(window(n))).as_bool() {
            let _ = SetWindowPlacement(window(n), &p);
        }
    }
}

impl Host for Windows {
    fn features(&mut self) -> Vec<&'static str> {
        let mut f = vec!["apps", "library", "fill", "unfolded", "quit", "windows", "front-windows", "minimize", "desktop", "desktop-shot",
            "frame", "pan", "move", "move-full", "resize", "split", "split-apps", "snap-front", "remote", "open-url", "take-file", "wake"];
        if taskbar().is_some() {
            f.extend(["dock", "dock-while", "dock-peek", "pinned"]);
        }
        if self.touches.is_some() {
            f.push("touch");
        }
        if self.uia.is_some() {
            f.extend(["focus", "enter", "escape", "caret", "arrows", "text", "context", "menus", "toolbar", "scrolls"]);
            if extras::usable() {
                f.push("tray");
            }
        }
        if screens::phone_screen().is_ok() {
            f.push("fit");
        }
        f
    }

    fn notes(&mut self) -> String {
        match screens::phone_screen() {
            Ok(_) if screens::ours() => "everything is ready".into(),
            Ok(_) => "everything is ready; the virtual monitor belongs to another program and is only borrowed".into(),
            Err(e) => format!("phone-sized screen: {e}"),
        }
    }

    fn apps(&mut self) -> Option<AppList> {
        let mut list = AppList::default();
        self.windows.clear();
        // Front to back, which is also most recently used first.
        for h in alt_tab_windows() {
            let Some(id) = app_id(h) else { continue };
            if self.windows.contains_key(&id) {
                continue;
            }
            self.windows.insert(id.clone(), h);
            let name = self.names.entry(id.clone()).or_insert_with(|| app_name(&id)).clone();
            list.apps.push(App { id, name });
        }
        let front = unsafe { GetAncestor(GetForegroundWindow(), GA_ROOTOWNER) };
        list.front = app_id(front).unwrap_or_default();
        Some(list)
    }

    fn taskbar(&mut self) -> Option<Vec<App>> {
        let open = self.windows.iter().map(|(id, h)| {
            (App { id: id.clone(), name: self.names.get(id).cloned().unwrap_or_default() }, *h)
        });
        let line = self.taskbar.read(open.collect())?;
        for p in self.taskbar.pins.iter().filter(|p| !p.program.is_empty() && p.args.is_empty()) {
            self.programs.insert(p.id.clone(), p.program.clone());
        }
        Some(line)
    }

    fn icon(&mut self, id: &str) -> Option<Vec<u8>> {
        icon(id, 96).map_err(|e| eprintln!("duohelper: no icon for {id}: {e}")).ok()
    }

    fn activate(&mut self, id: &str) {
        if let Some(&h) = self.windows.get(id) {
            self.to_front(h);
        }
    }

    fn launcher(&mut self) {
        let key = |flags| INPUT {
            r#type: INPUT_KEYBOARD,
            Anonymous: INPUT_0 { ki: KEYBDINPUT { wVk: VK_LWIN, dwFlags: flags, ..Default::default() } },
        };
        send(&[key(KEYEVENTF_EXTENDEDKEY), key(KEYEVENTF_EXTENDEDKEY | KEYEVENTF_KEYUP)]);
    }

    fn library(&mut self) -> Vec<App> {
        let found = installed().unwrap_or_else(|e| {
            eprintln!("duohelper: can't list the installed apps: {e}");
            vec![]
        });
        self.programs.clear();
        let mut apps = vec![];
        for (app, program) in found {
            if let Some(p) = program {
                self.programs.insert(app.id.clone(), p);
            }
            apps.push(app);
        }
        apps
    }

    fn library_icon(&mut self, id: &str) -> Option<Vec<u8>> {
        icon(id, 176).map_err(|e| eprintln!("duohelper: no icon for {id}: {e}")).ok()
    }

    fn open(&mut self, id: &str) {
        let program = self.programs.get(id).cloned();
        let open = self.apps().unwrap_or_default().apps;
        let same = |a: &&App| a.id == id || program.as_ref().is_some_and(|p| p.eq_ignore_ascii_case(&a.id));
        if let Some(a) = open.iter().find(same) {
            return self.activate(&a.id);
        }
        // Lets the new window come to the front, as in activate().
        send(&[INPUT { r#type: INPUT_MOUSE, ..Default::default() }]);
        let _ = unsafe { AllowSetForegroundWindow(ASFW_ANY) };
        if let Err(e) = start(id) {
            eprintln!("duohelper: can't open {id}: {e}");
        }
    }

    fn downloads(&mut self) -> Option<std::path::PathBuf> {
        unsafe {
            let p = SHGetKnownFolderPath(&FOLDERID_Downloads, KF_FLAG_DEFAULT, None).ok()?;
            let s = p.to_string().ok();
            CoTaskMemFree(Some(p.0.cast()));
            s.map(Into::into)
        }
    }

    fn open_shared(&mut self, what: &str) -> bool {
        if !crate::share::web_address(what) {
            // Windows knows more kinds that can do harm than share.rs, and would ask
            // on the computer first, while we wait.
            let kind = std::path::Path::new(what).extension().unwrap_or_default().to_string_lossy();
            if unsafe { AssocIsDangerous(&HSTRING::from(format!(".{kind}"))) }.as_bool() {
                return false;
            }
        }
        send(&[INPUT { r#type: INPUT_MOUSE, ..Default::default() }]);
        let _ = unsafe { AllowSetForegroundWindow(ASFW_ANY) };
        start(what).map_err(|e| eprintln!("duohelper: can't open what was shared: {e}")).is_ok()
    }

    /// Maximizing is what dragging a window to the top does. Windows remembers
    /// the old size.
    fn fill(&mut self) -> Option<bool> {
        unsafe {
            let h = GetAncestor(GetForegroundWindow(), GA_ROOT);
            let style = WINDOW_STYLE(GetWindowLongPtrW(h, GWL_STYLE) as u32);
            if h.is_invalid() || !style.contains(WS_MAXIMIZEBOX) {
                return None;
            }
            let full = !IsZoomed(h).as_bool();
            // Doesn't wait for the app, which may be stuck.
            let _ = ShowWindowAsync(h, if full { SW_MAXIMIZE } else { SW_RESTORE });
            Some(full)
        }
    }

    fn dock_hidden(&mut self) -> Option<bool> {
        let mut bar = taskbar()?;
        Some(unsafe { SHAppBarMessage(ABM_GETSTATE, &mut bar) } as u32 & ABS_AUTOHIDE != 0)
    }

    fn hide_dock(&mut self, hide: bool) {
        show_bar();
        let Some(mut bar) = taskbar() else { return };
        bar.lParam = LPARAM(if hide { ABS_AUTOHIDE } else { ABS_ALWAYSONTOP } as isize);
        unsafe { SHAppBarMessage(ABM_SETSTATE, &mut bar) };
    }

    fn focus(&mut self) -> Focus {
        if locked() {
            // The only thing to do there is type the password.
            return Focus::Text;
        }
        let Some(el) = self.uia.as_ref().and_then(|u| unsafe { u.GetFocusedElement() }.ok()) else {
            return Focus::Keep;
        };
        if !takes_text(&el) {
            return Focus::None;
        }
        let mut p = POINT::default();
        match unsafe { (el.CurrentBoundingRectangle(), GetCursorPos(&mut p)) } {
            (Ok(r), Ok(())) if r.right > r.left && r.bottom > r.top => {
                let inside = (r.left - 8..=r.right + 8).contains(&p.x)
                    && (r.top - 8..=r.bottom + 8).contains(&p.y);
                if inside { Focus::Text } else { Focus::Keep }
            }
            _ => Focus::Text,
        }
    }

    fn wake_front(&mut self) {
        // Being asked is what wakes them.
        self.focus();
    }

    fn fit(&mut self, w: u32, h: u32) -> Result<(u32, u32), String> {
        HOMING.fetch_add(1, Ordering::SeqCst);
        alt_tab_windows().into_iter().for_each(|h| self.note_size(h));
        self.fit_at = Some(Instant::now());
        if !screens::fitted() && self.homes.is_empty() {
            for h in alt_tab_windows() {
                let mut p = WINDOWPLACEMENT { length: size_of::<WINDOWPLACEMENT>() as u32, ..Default::default() };
                unsafe {
                    if !IsIconic(h).as_bool() && GetWindowPlacement(h, &mut p).is_ok() {
                        // The phone said that it is folded before it asked for a size.
                        if self.filled.contains(&h) {
                            p.showCmd = SW_SHOWNORMAL.0 as u32;
                        }
                        self.homes.push((h, p));
                    }
                }
            }
        }
        let done = screens::fit(w & !1, h & !1);
        self.fit_at = Some(Instant::now());
        done
    }

    fn unfit(&mut self) -> Result<(), String> {
        screens::restore()?;
        self.windows_home();
        Ok(())
    }

    /// Not if the monitor is another program's: DuoDesk for Mac asks for its own
    /// size as soon as it can, and the monitor would lose the one it was given.
    fn fits_computers(&mut self) -> bool {
        screens::ours() || screens::virtual_ones_rest()
    }

    fn devices(&mut self, names: Vec<String>) {
        tray::devices(names);
    }

    fn follow(&mut self, p: Posture) {
        if p != self.posture {
            self.unfill();
            self.posture = p;
        }
        if p == Posture::Away {
            for h in self.untuck() {
                let _ = unsafe { ShowWindowAsync(h, SW_SHOWNOACTIVATE) };
            }
        }
        self.tidy_tucked();
        if p == Posture::Folded {
            self.seen.retain(|&h| unsafe { IsWindow(Some(HWND(h as *mut _))) }.as_bool());
            self.fill_once(unsafe { GetAncestor(GetForegroundWindow(), GA_ROOT) });
        }
        if p != Posture::Away && screens::fitted() {
            self.keep_size(unsafe { GetAncestor(GetForegroundWindow(), GA_ROOT) });
        }
    }

    fn windows(&mut self) -> Vec<Window> {
        // Windows gives old numbers to new windows.
        self.photos.lock().unwrap().retain(|&n, p| {
            unsafe { IsIconic(window(n)) }.as_bool() || p.taken.elapsed() < LEAVING
        });
        let mut all = alt_tab_windows();
        let rank = |h: &HWND| self.used.iter().position(|u| u == h).unwrap_or(usize::MAX);
        all.sort_by_key(rank); // keeps the order front to back for the rest
        all.into_iter()
            .filter_map(|h| {
                let mut title = [0u16; 200];
                unsafe { GetWindowTextW(h, &mut title) };
                let minimized = unsafe { IsIconic(h) }.as_bool();
                Some(Window { n: number(h), app: app_id(h)?, title: wide(&title), minimized })
            })
            .collect()
    }

    fn front(&mut self) -> Option<Front> {
        unsafe {
            let h = GetAncestor(GetForegroundWindow(), GA_ROOTOWNER);
            if !in_alt_tab(h) {
                return Some(Front::default()); // the desktop, the taskbar, a menu
            }
            if self.used.first() != Some(&h) {
                self.used.retain(|&u| u != h && IsWindow(Some(u)).as_bool());
                self.used.insert(0, h);
            }
            Some(Front { app: app_id(h)?, n: number(h), free: !desk::full(h) })
        }
    }

    fn dark(&mut self) -> Option<bool> {
        Some(!tray::light())
    }

    fn show_window(&mut self, n: i64) {
        self.to_front(window(n));
        self.photos.lock().unwrap().remove(&n);
    }

    fn close_window(&mut self, n: i64) {
        // As its X does: an app with unsaved work asks first.
        let _ = unsafe { PostMessageW(Some(window(n)), WM_SYSCOMMAND, WPARAM(SC_CLOSE as usize), LPARAM(0)) };
    }

    fn minimize_front(&mut self) -> bool {
        unsafe {
            let h = GetAncestor(GetForegroundWindow(), GA_ROOTOWNER);
            let style = WINDOW_STYLE(GetWindowLongPtrW(h, GWL_STYLE) as u32);
            if !in_alt_tab(h) || !style.contains(WS_MINIMIZEBOX) {
                return false;
            }
            self.remember_looks(vec![h]);
            let _ = ShowWindowAsync(h, SW_MINIMIZE);
            true
        }
    }

    fn new_window(&mut self, app: &str) {
        // What a middle click in the taskbar does. An app that can only have one
        // window shows that.
        send(&[INPUT { r#type: INPUT_MOUSE, ..Default::default() }]);
        let _ = unsafe { AllowSetForegroundWindow(ASFW_ANY) };
        if let Err(e) = start(app) {
            eprintln!("duohelper: no new window of {app}: {e}");
        }
    }

    fn desktop(&mut self, only: bool) -> bool {
        let open: Vec<HWND> = alt_tab_windows().into_iter().filter(|&h| !unsafe { IsIconic(h) }.as_bool()).collect();
        if open.is_empty() && !self.put_away.is_empty() {
            if only {
                return true;
            }
            let back = std::mem::take(&mut self.put_away);
            for &h in back.iter().rev() {
                let _ = unsafe { ShowWindowAsync(h, SW_SHOWNOACTIVATE) };
            }
            std::thread::sleep(Duration::from_millis(150));
            send(&[INPUT { r#type: INPUT_MOUSE, ..Default::default() }]);
            let _ = unsafe { SetForegroundWindow(back[0]) };
            return false;
        }
        self.remember_looks(open.clone());
        for &h in &open {
            let _ = unsafe { ShowWindowAsync(h, SW_SHOWMINNOACTIVE) };
        }
        self.tidy_tucked();
        self.tucked.retain(|(h, _)| !open.contains(h));
        self.tucked.extend(open.iter().map(|&h| (h, Instant::now())));
        self.put_away = open;
        // Else the taskbar may get the front, and then it shows.
        send(&[INPUT { r#type: INPUT_MOUSE, ..Default::default() }]);
        to_desktop();
        true
    }

    fn desk(&mut self) -> Option<(&mut dyn Desk, i32)> {
        Some((self, desk::main_scale()))
    }

    fn typing(&mut self, ask: Value, answer: OnAnswer) {
        let _ = self.typist.send((ask, answer));
    }

    fn menus(&mut self, ask: Value, answer: OnAnswer) {
        let _ = self.menus.send((ask, answer));
    }

    fn toolbar(&mut self, ask: Value, answer: OnAnswer) {
        let _ = self.toolbars.send((ask, answer));
    }

    fn scrolls(&mut self, x: f64, y: f64, answer: OnAnswer) {
        let _ = self.scrolls.send((x, y, answer));
    }

    fn touch(&mut self, m: Value) {
        if let Some(t) = &self.touches {
            let _ = t.send(m);
        }
    }

    fn remote(&mut self, act: Act) {
        if act != Act::NextWindow {
            return self.pad.act(act);
        }
        // Windows has no key for it. The last one is next, so all have their turn.
        let front = app_id(unsafe { GetAncestor(GetForegroundWindow(), GA_ROOTOWNER) });
        let same = |h: &HWND| front.is_some() && app_id(*h) == front;
        if let [_, .., last] = alt_tab_windows().into_iter().filter(same).collect::<Vec<_>>()[..] {
            self.to_front(last);
        }
    }

    fn locked(&mut self) -> bool {
        locked()
    }

    fn picture(&mut self, what: Picture, out: OnPicture) {
        let photos = self.photos.clone();
        let _ = self.photographer.send(Box::new(move || match what {
            Picture::Desktop => {
                if let Some(p) = photo_of_desktop(900) {
                    out(0, p.width, p.height, p.jpg);
                }
            }
            Picture::Windows(all, side) => {
                for n in all {
                    let h = window(n);
                    let p = if unsafe { IsIconic(h) }.as_bool() {
                        photos.lock().unwrap().get(&n).cloned()
                    } else {
                        photo(h, side)
                    };
                    if let Some(p) = p {
                        out(n, p.width, p.height, p.jpg);
                    }
                }
            }
        }));
    }

    fn peek_dock(&mut self) {
        let r = desk::main_screen().1.rcMonitor;
        let _ = unsafe { SetCursorPos((r.left + r.right) / 2, r.bottom - 1) };
        (self.bar_edge, self.bar_called) = (true, true);
        show_bar();
        // Windows shows it for a mouse that moves, not for a pointer that is there.
        send(&[INPUT { r#type: INPUT_MOUSE, Anonymous: INPUT_0 { mi: MOUSEINPUT { dx: 1, dwFlags: MOUSEEVENTF_MOVE, ..Default::default() } } }]);
    }

    /// Windows shows a hidden taskbar for as long as an app there wants attention,
    /// or while it has the front. Somebody who moves the pointer to the lower edge
    /// wants it, and keeps it until the pointer leaves it.
    fn dock_stays_away(&mut self) {
        *BAR_GUARDED.lock().unwrap() = Some(Instant::now());
        let still = unsafe { windows::Win32::System::SystemInformation::GetTickCount() }.wrapping_sub(last_input());
        let screen = desk::main_screen().1.rcMonitor;
        let mut p = POINT::default();
        let _ = unsafe { GetCursorPos(&mut p) };
        let edge = p.y >= screen.bottom - 1 && p.y < screen.bottom && p.x >= screen.left && p.x < screen.right;
        if edge && !std::mem::replace(&mut self.bar_edge, edge) && still < 1000 {
            self.bar_called = true;
            show_bar();
        }
        self.bar_edge = edge;
        let Some(bar) = taskbar().filter(|b| unsafe { IsWindowVisible(b.hWnd) }.as_bool()) else { return };
        let mut r = RECT::default();
        if unsafe { GetWindowRect(bar.hWnd, &mut r) }.is_err() {
            return;
        }
        if screen.bottom - r.top <= 8 || r.bottom - r.top > r.right - r.left {
            self.bar_up = None; // away, or one at a side
            self.bar_called &= edge;
            return;
        }
        let front = unsafe { GetForegroundWindow() };
        let over = p.y >= r.top && p.x >= r.left && p.x < r.right;
        self.bar_called &= over;
        // Somebody is using it, or something that came out of it.
        let used = menus::bar_wanted()
            || over && (still < 3000 || self.bar_called)
            || BAR_PANELS.contains(&&class_name(front)[..]);
        let since = self.bar_up.filter(|_| !used).unwrap_or_else(Instant::now);
        self.bar_up = Some(since);
        if since.elapsed() < Duration::from_millis(400) {
            return;
        }
        if class_name(front) == "Shell_TrayWnd" {
            send(&[INPUT { r#type: INPUT_MOUSE, ..Default::default() }]);
            match alt_tab_windows().into_iter().find(|&h| !unsafe { IsIconic(h) }.as_bool()) {
                Some(h) => _ = unsafe { SetForegroundWindow(h) },
                None => to_desktop(),
            }
        }
        // Moving it or ending the blinking doesn't help. `show_bar` brings it back.
        let _ = unsafe { ShowWindowAsync(bar.hWnd, SW_HIDE) };
        self.bar_up = None;
    }

    fn dock_note(&self) -> Option<std::path::PathBuf> {
        note("DuoHelper.taskbar")
    }
}

/// A file that is there while something has to be put back.
fn note(name: &str) -> Option<std::path::PathBuf> {
    Some(std::path::Path::new(&std::env::var_os("LOCALAPPDATA")?).join(name))
}

fn send(inputs: &[INPUT]) {
    unsafe { SendInput(inputs, size_of::<INPUT>() as i32) };
}

fn taskbar() -> Option<APPBARDATA> {
    let h = unsafe { FindWindowW(w!("Shell_TrayWnd"), None) }.ok()?;
    Some(APPBARDATA { cbSize: size_of::<APPBARDATA>() as u32, hWnd: h, ..Default::default() })
}

/// Lock screen, sign-in or an administrator prompt.
fn locked() -> bool {
    unsafe {
        let Ok(d) = OpenInputDesktop(Default::default(), false, DESKTOP_READOBJECTS) else { return true };
        let mut name = [0u16; 64];
        let ok = GetUserObjectInformationW(
            HANDLE(d.0), UOI_NAME, Some(name.as_mut_ptr().cast()), size_of_val(&name) as u32, None,
        );
        let _ = CloseDesktop(d);
        ok.is_ok() && wide(&name) != "Default"
    }
}

fn wide(s: &[u16]) -> String {
    let end = s.iter().position(|&c| c == 0).unwrap_or(s.len());
    String::from_utf16_lossy(&s[..end])
}

// -------------------------------------------------------------- auto keyboard

/// Can you type into this control? Never looks at the text in it.
fn takes_text(el: &IUIAutomationElement) -> bool {
    unsafe {
        if !el.CurrentIsEnabled().map_or(true, |b| b.as_bool()) {
            return false;
        }
        let class = el.CurrentClassName().map(|s| s.to_string()).unwrap_or_default();
        // Terminals look like read-only text.
        if fields::is_terminal(&class) {
            return true;
        }
        let has = |id| el.GetCurrentPattern(id).is_ok();
        let writable = el
            .GetCurrentPatternAs::<IUIAutomationValuePattern>(UIA_ValuePatternId)
            .and_then(|v| v.CurrentIsReadOnly())
            .map(|read_only| !read_only.as_bool())
            .ok();
        let kind = el.CurrentControlType().unwrap_or_default();
        let edit = kind == UIA_EditControlTypeId;
        match writable {
            Some(w) if edit => w,
            None if edit => true,
            // Editable documents and web content; not sliders and drop-downs,
            // which have a value but no text.
            Some(true) if has(UIA_TextPatternId) => true,
            // Some editors (Word) offer no value, but do show a text cursor.
            None if has_caret() => true,
            // Browsers claim this for every page.
            _ => kind != UIA_DocumentControlTypeId && has(UIA_TextEditPatternId),
        }
    }
}

fn has_caret() -> bool {
    let mut i = GUITHREADINFO { cbSize: size_of::<GUITHREADINFO>() as u32, ..Default::default() };
    unsafe { GetGUIThreadInfo(0, &mut i) }.is_ok() && !i.hwndCaret.is_invalid()
}

// ------------------------------------------------------------------- pictures

#[derive(Clone)]
struct Photo {
    width: u32,
    height: u32,
    jpg: Vec<u8>,
    taken: Instant,
}

/// Takes the pictures one after the other, so that nothing else waits for them.
fn photographer() -> Sender<Box<dyn FnOnce() + Send>> {
    let (tx, rx) = channel::<Box<dyn FnOnce() + Send>>();
    std::thread::spawn(move || rx.iter().for_each(|job| job()));
    tx
}

/// A window's number: Windows keeps its handles within 32 bits.
fn number(h: HWND) -> i64 {
    h.0 as i64
}

fn window(n: i64) -> HWND {
    HWND(n as isize as *mut _)
}

/// What is in the window, also where another one covers it.
fn photo(h: HWND, side: u32) -> Option<Photo> {
    unsafe {
        if IsHungAppWindow(h).as_bool() {
            return None; // it would have to draw itself
        }
        let mut all = RECT::default();
        GetWindowRect(h, &mut all).ok()?;
        // Without the invisible edges, which a maximized window has beside the screen.
        let mut seen = all;
        let size = size_of::<RECT>() as u32;
        let _ = DwmGetWindowAttribute(h, DWMWA_EXTENDED_FRAME_BOUNDS, (&mut seen as *mut RECT).cast(), size);
        if IsZoomed(h).as_bool() {
            seen = meet(seen, monitor(h)?);
        }
        photo_of(h, all, meet(seen, all), side)
    }
}

/// The wallpaper and the icons.
fn photo_of_desktop(side: u32) -> Option<Photo> {
    unsafe {
        let h = FindWindowW(w!("Progman"), None).ok()?;
        let mut all = RECT::default();
        GetWindowRect(h, &mut all).ok()?;
        let main = RECT { left: 0, top: 0, right: GetSystemMetrics(SM_CXSCREEN), bottom: GetSystemMetrics(SM_CYSCREEN) };
        photo_of(h, all, meet(main, all), side)
    }
}

fn monitor(h: HWND) -> Option<RECT> {
    let mut m = MONITORINFO { cbSize: size_of::<MONITORINFO>() as u32, ..Default::default() };
    unsafe { GetMonitorInfoW(MonitorFromWindow(h, MONITOR_DEFAULTTONEAREST), &mut m) }.as_bool().then_some(m.rcMonitor)
}

fn meet(a: RECT, b: RECT) -> RECT {
    RECT {
        left: a.left.max(b.left),
        top: a.top.max(b.top),
        right: a.right.min(b.right),
        bottom: a.bottom.min(b.bottom),
    }
}

/// `part` of the window that lies at `all`, both on the desktop.
unsafe fn photo_of(h: HWND, all: RECT, part: RECT, side: u32) -> Option<Photo> {
    const FULL_CONTENT: PRINT_WINDOW_FLAGS = PRINT_WINDOW_FLAGS(2); // also what the graphics card draws
    let (w, h_) = (part.right - part.left, part.bottom - part.top);
    if w < 2 || h_ < 2 {
        return None;
    }
    let k = (f64::from(side) / f64::from(w.max(h_))).min(1.0);
    let (sw, sh) = (((f64::from(w) * k) as i32).max(1), ((f64::from(h_) * k) as i32).max(1));
    unsafe {
        let screen = GetDC(None);
        let (big, small) = (CreateCompatibleDC(Some(screen)), CreateCompatibleDC(Some(screen)));
        let big_bmp = CreateCompatibleBitmap(screen, all.right - all.left, all.bottom - all.top);
        let small_bmp = CreateCompatibleBitmap(screen, sw, sh);
        let (old_big, old_small) = (SelectObject(big, big_bmp.into()), SelectObject(small, small_bmp.into()));
        let mut ok = PrintWindow(h, big, FULL_CONTENT).as_bool();
        SetStretchBltMode(small, HALFTONE);
        ok &= StretchBlt(small, 0, 0, sw, sh, Some(big), part.left - all.left, part.top - all.top, w, h_, SRCCOPY).as_bool();
        SelectObject(big, old_big);
        SelectObject(small, old_small);
        let mut info = BITMAPINFO {
            bmiHeader: BITMAPINFOHEADER {
                biSize: size_of::<BITMAPINFOHEADER>() as u32,
                biWidth: sw,
                biHeight: -sh, // top row first
                biPlanes: 1,
                biBitCount: 32,
                ..Default::default()
            },
            ..Default::default()
        };
        let mut px = vec![0u8; (sw * sh * 4) as usize];
        ok &= GetDIBits(screen, small_bmp, 0, sh as u32, Some(px.as_mut_ptr().cast()), &mut info, DIB_RGB_COLORS) != 0;
        let _ = DeleteObject(big_bmp.into());
        let _ = DeleteObject(small_bmp.into());
        let _ = DeleteDC(big);
        let _ = DeleteDC(small);
        ReleaseDC(None, screen);
        if !ok {
            return None;
        }
        let mut jpg = vec![];
        jpeg_encoder::Encoder::new(&mut jpg, 65)
            .encode(&px, sw as u16, sh as u16, jpeg_encoder::ColorType::Bgra)
            .ok()?;
        Some(Photo { width: sw as u32, height: sh as u32, jpg, taken: Instant::now() })
    }
}

// ----------------------------------------------------------------------- apps

fn alt_tab_windows() -> Vec<HWND> {
    unsafe extern "system" fn each(h: HWND, out: LPARAM) -> windows::core::BOOL {
        let out = unsafe { &mut *(out.0 as *mut Vec<HWND>) };
        if unsafe { in_alt_tab(h) } {
            out.push(h);
        }
        true.into()
    }
    let mut out: Vec<HWND> = vec![];
    let _ = unsafe { EnumWindows(Some(each), LPARAM(&mut out as *mut _ as isize)) };
    out
}

unsafe fn in_alt_tab(h: HWND) -> bool {
    unsafe {
        if !IsWindowVisible(h).as_bool() || GetWindowTextLengthW(h) == 0 {
            return false;
        }
        let style = WINDOW_EX_STYLE(GetWindowLongPtrW(h, GWL_EXSTYLE) as u32);
        if style.contains(WS_EX_TOOLWINDOW) || style.contains(WS_EX_NOACTIVATE) {
            return false;
        }
        let owned = GetWindow(h, GW_OWNER).is_ok_and(|o| !o.is_invalid());
        if owned && !style.contains(WS_EX_APPWINDOW) {
            return false;
        }
        // Suspended store apps and windows on other virtual desktops.
        let mut cloaked = 0u32;
        let _ = DwmGetWindowAttribute(h, DWMWA_CLOAKED, (&mut cloaked as *mut u32).cast(), 4);
        cloaked == 0 && class_name(h) != "Progman"
    }
}

fn class_name(h: HWND) -> String {
    let mut buf = [0u16; 128];
    unsafe { GetClassNameW(h, &mut buf) };
    wide(&buf)
}

const STORE_APP: &str = r"shell:AppsFolder\";

/// The program's path, or `shell:AppsFolder\...` for store apps, whose windows
/// all belong to the same program. Both are names the shell understands.
fn app_id(h: HWND) -> Option<String> {
    if h.is_invalid() {
        return None;
    }
    unsafe {
        if class_name(h) == "ApplicationFrameWindow" {
            let store: IPropertyStore = SHGetPropertyStoreForWindow(h).ok()?;
            let id = store.GetValue(&PKEY_AppUserModel_ID).ok()?.to_string();
            return (!id.is_empty()).then(|| format!("{STORE_APP}{id}"));
        }
        let mut pid = 0;
        GetWindowThreadProcessId(h, Some(&mut pid));
        program_of(pid)
    }
}

pub fn program_of(pid: u32) -> Option<String> {
    unsafe {
        let p = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid).ok()?;
        let mut buf = [0u16; 1024];
        let mut len = buf.len() as u32;
        let ok = QueryFullProcessImageNameW(p, PROCESS_NAME_WIN32, PWSTR(buf.as_mut_ptr()), &mut len);
        let _ = CloseHandle(p);
        ok.ok()?;
        Some(String::from_utf16_lossy(&buf[..len as usize]))
    }
}

fn app_name(id: &str) -> String {
    let from_shell = || unsafe {
        let item: IShellItem2 = SHCreateItemFromParsingName(&HSTRING::from(id), None).ok()?;
        let s = if id.starts_with(STORE_APP) {
            item.GetDisplayName(SIGDN_NORMALDISPLAY).ok()?
        } else {
            item.GetString(&PKEY_FileDescription).ok()?
        };
        let name = s.to_string().ok();
        CoTaskMemFree(Some(s.0.cast()));
        name.filter(|n| !n.trim().is_empty())
    };
    from_shell().unwrap_or_else(|| {
        let file = id.rsplit('\\').next().unwrap_or(id);
        file.strip_suffix(".exe").unwrap_or(file).to_string()
    })
}

/// What the Start menu calls "All apps", with the program each one starts.
fn installed() -> windows::core::Result<Vec<(App, Option<String>)>> {
    let take = |s: PWSTR| unsafe {
        let out = s.to_string().unwrap_or_default();
        CoTaskMemFree(Some(s.0.cast()));
        out
    };
    let mut out = vec![];
    unsafe {
        let folder: IShellItem = SHGetKnownFolderItem(&FOLDERID_AppsFolder, KF_FLAG_DEFAULT, None)?;
        let all: IEnumShellItems = folder.BindToHandler(None, &BHID_EnumItems)?;
        loop {
            let mut next = [None];
            let _ = all.Next(&mut next, None);
            let [Some(item)] = next else { return Ok(out) };
            let Ok(name) = item.GetDisplayName(SIGDN_NORMALDISPLAY).map(take) else { continue };
            let Ok(id) = item.GetDisplayName(SIGDN_PARENTRELATIVEPARSING).map(take) else { continue };
            let item: IShellItem2 = item.cast()?;
            let text = |key| item.GetString(key).map(take).unwrap_or_default();
            // Empty for store apps.
            let target = text(&PKEY_Link_TargetParsingPath);
            if !is_app(&name, &id, &target) {
                continue;
            }
            // With arguments it is one of several things that program does.
            let plain = !target.is_empty() && text(&PKEY_Link_Arguments).is_empty();
            out.push((App { id: format!("{STORE_APP}{id}"), name }, plain.then_some(target)));
        }
    }
}

/// Programs also put manuals, web links and uninstallers in the Start menu.
fn is_app(name: &str, id: &str, target: &str) -> bool {
    let target = target.to_lowercase();
    let runs = [".exe", ".msc", ".bat", ".cmd", ".com", ".cpl"].iter().any(|e| target.ends_with(e));
    let web = ["http://", "https://"].iter().any(|p| id.starts_with(p) || target.starts_with(p));
    !web && (runs || target.is_empty()) && !name.to_lowercase().starts_with("uninstall")
}

/// Has the desktop start the app, as a click in the Start menu would. Started by
/// us it would get our administrator rights.
fn start(id: &str) -> windows::core::Result<()> {
    unsafe {
        let shells: IShellWindows = CoCreateInstance(&ShellWindows, None, CLSCTX_LOCAL_SERVER)?;
        let none = VARIANT::default();
        let mut hwnd = 0;
        let desktop = shells.FindWindowSW(&none, &none, SWC_DESKTOP, &mut hwnd, SWFO_NEEDDISPATCH)?;
        let browser: IShellBrowser = desktop.cast::<IServiceProvider>()?.QueryService(&SID_STopLevelBrowser)?;
        let view: IDispatch = browser.QueryActiveShellView()?.GetItemObject(SVGIO_BACKGROUND)?;
        let shell: IShellDispatch2 = view.cast::<IShellFolderViewDual>()?.Application()?.cast()?;
        shell.ShellExecute(&id.into(), &none, &none, &none, &none)
    }
}

fn icon(id: &str, side: i32) -> Result<Vec<u8>, Box<dyn std::error::Error>> {
    let (w, h, mut px) = unsafe {
        let item: IShellItemImageFactory = SHCreateItemFromParsingName(&HSTRING::from(id), None)?;
        let bmp = item.GetImage(SIZE { cx: side, cy: side }, SIIGBF_ICONONLY)?;
        let mut b = BITMAP::default();
        GetObjectW(bmp.into(), size_of::<BITMAP>() as i32, Some((&mut b as *mut BITMAP).cast()));
        let mut info = BITMAPINFO::default();
        info.bmiHeader = BITMAPINFOHEADER {
            biSize: size_of::<BITMAPINFOHEADER>() as u32,
            biWidth: b.bmWidth,
            biHeight: -b.bmHeight, // top row first
            biPlanes: 1,
            biBitCount: 32,
            ..Default::default()
        };
        let mut px = vec![0u8; (b.bmWidth * b.bmHeight * 4) as usize];
        let dc = GetDC(None);
        let rows = GetDIBits(dc, bmp, 0, b.bmHeight as u32, Some(px.as_mut_ptr().cast()), &mut info, DIB_RGB_COLORS);
        ReleaseDC(None, dc);
        let _ = DeleteObject(bmp.into());
        if rows == 0 {
            return Err("no pixels".into());
        }
        (b.bmWidth as u32, b.bmHeight as u32, px)
    };
    let opaque = px.chunks_exact(4).all(|p| p[3] == 0); // no alpha channel at all
    for p in px.chunks_exact_mut(4) {
        p.swap(0, 2); // BGRA to RGBA
        if opaque {
            p[3] = 255;
        } else if p[3] > 0 {
            let a = u32::from(p[3]);
            for c in &mut p[..3] {
                *c = (u32::from(*c) * 255 / a).min(255) as u8; // was premultiplied
            }
        }
    }
    to_png(&px, w, h)
}

fn to_png(px: &[u8], w: u32, h: u32) -> Result<Vec<u8>, Box<dyn std::error::Error>> {
    let mut out = Vec::new();
    let mut e = png::Encoder::new(&mut out, w, h);
    e.set_color(png::ColorType::Rgba);
    e.set_depth(png::BitDepth::Eight);
    e.write_header()?.write_image_data(px)?;
    Ok(out)
}

// -------------------------------------------------------------------- screens

mod screens {
    use super::*;
    use std::io::Write;
    use std::os::windows::process::CommandExt;
    use std::sync::Mutex;
    use std::time::{Duration, Instant};
    use windows::Win32::Devices::Display::*;
    use windows::Win32::NetworkManagement::IpHelper::{GetExtendedUdpTable, UDP_TABLE_BASIC};
    use windows::Win32::Networking::WinSock::AF_INET;

    type Path = DISPLAYCONFIG_PATH_INFO;
    type Mode = DISPLAYCONFIG_MODE_INFO;

    const PIPE: &str = r"\\.\pipe\MTTVirtualDisplayPipe";
    const DRIVER_ID: &str = r"Root\MttVDD";
    /// There while the screen is the phone's.
    const NOTE: &str = "DuoHelper.screen";
    /// Pixels to a point.
    const DENSITY: u32 = 2;
    const HZ: u32 = 120;

    fn query(flags: QUERY_DISPLAY_CONFIG_FLAGS) -> Result<(Vec<Path>, Vec<Mode>), String> {
        loop {
            let (mut np, mut nm) = (0, 0);
            unsafe {
                GetDisplayConfigBufferSizes(flags, &mut np, &mut nm).ok().map_err(text)?;
                let mut p = vec![Path::default(); np as usize];
                let mut m = vec![Mode::default(); nm as usize];
                match QueryDisplayConfig(flags, &mut np, p.as_mut_ptr(), &mut nm, m.as_mut_ptr(), None) {
                    ERROR_SUCCESS => {
                        p.truncate(np as usize);
                        m.truncate(nm as usize);
                        return Ok((p, m));
                    }
                    ERROR_INSUFFICIENT_BUFFER => continue, // a screen was just plugged in
                    e => return Err(text(e.into())),
                }
            }
        }
    }

    fn text(e: windows::core::Error) -> String {
        e.message()
    }

    fn apply(paths: &[Path], modes: &[Mode], flags: SET_DISPLAY_CONFIG_FLAGS) -> Result<(), String> {
        let r = unsafe {
            SetDisplayConfig(
                (!paths.is_empty()).then_some(paths),
                (!modes.is_empty()).then_some(modes),
                SDC_APPLY | flags,
            )
        };
        WIN32_ERROR(r as u32).ok().map_err(text)
    }

    /// How Windows names a monitor. It keeps the name when the driver restarts.
    fn device(p: &Path) -> (String, String) {
        let mut n = DISPLAYCONFIG_TARGET_DEVICE_NAME::default();
        n.header.r#type = DISPLAYCONFIG_DEVICE_INFO_GET_TARGET_NAME;
        n.header.size = size_of_val(&n) as u32;
        n.header.adapterId = p.targetInfo.adapterId;
        n.header.id = p.targetInfo.id;
        unsafe { DisplayConfigGetDeviceInfo(&mut n.header) };
        (wide(&n.monitorDevicePath).to_uppercase(), wide(&n.monitorFriendlyDeviceName))
    }

    fn is_virtual(p: &Path) -> bool {
        let (path, name) = device(p);
        path.contains("#MTT") || name.starts_with("VDD by MTT")
    }

    /// While the screen is the phone's.
    struct Fitted {
        device: String,
        /// The scaling this monitor had, in Windows' steps.
        scale: Option<i32>,
        before: Layout,
        /// Was one of the virtual monitors on?
        virtual_on: bool,
    }
    static FITTED: Mutex<Option<Fitted>> = Mutex::new(None);

    /// One line for each monitor in use, then the one a phone would get.
    pub fn list() -> Result<String, String> {
        let mut lines: Vec<String> = Layout::now()?.screens.iter().map(|s| format!("{s:?}")).collect();
        lines.sort();
        lines.push(match phone_screen() {
            Ok(p) => format!("phone: {}{}", device(&p).0, if ours() { "" } else { " (borrowed)" }),
            Err(e) => format!("phone: {e}"),
        });
        Ok(lines.join("\n"))
    }

    /// For the next start, if we are killed: which monitor, and its scaling.
    fn write_note(f: &Fitted) {
        let step = f.scale.map(|s| s.to_string()).unwrap_or_default();
        if let Some(n) = note(NOTE) {
            let _ = std::fs::write(n, format!("{}\n{step}", f.device));
        }
    }

    fn read_note() -> Option<(String, Option<i32>)> {
        let s = std::fs::read_to_string(note(NOTE)?).ok()?;
        let mut l = s.lines();
        Some((l.next()?.into(), l.next().and_then(|n| n.parse().ok())))
    }

    pub fn fitted() -> bool {
        FITTED.lock().unwrap().is_some()
    }

    /// Did our installer add the virtual monitor? Otherwise another program did,
    /// for a purpose of its own: then we only borrow it, and never save a layout
    /// or restart its driver.
    pub fn ours() -> bool {
        std::env::current_exe().is_ok_and(|e| e.with_file_name("our-monitor").exists())
    }

    /// None of the virtual monitors is on, or was before the visit that is going
    /// on: then no other program needs one, and a computer may borrow it too.
    pub fn virtual_ones_rest() -> bool {
        if let Some(f) = FITTED.lock().unwrap().as_ref() {
            return !f.virtual_on;
        }
        query(QDC_ONLY_ACTIVE_PATHS).is_ok_and(|(on, _)| !on.iter().any(is_virtual))
    }

    /// The desktop as it was, to compare and to go back to.
    struct Layout {
        paths: Vec<Path>,
        modes: Vec<Mode>,
        /// For each path.
        screens: Vec<Screen>,
        /// All that are plugged in, on or off.
        there: Vec<String>,
    }

    fn plugged_in() -> Result<Vec<String>, String> {
        let all = query(QDC_ALL_PATHS)?.0;
        let mut v: Vec<String> = all.iter().filter(|p| p.targetInfo.targetAvailable.as_bool()).map(|p| device(p).0).collect();
        v.sort();
        v.dedup();
        Ok(v)
    }

    #[derive(Clone, Debug, PartialEq)]
    struct Screen {
        device: String,
        at: (i32, i32),
        size: (u32, u32),
        hz: u32,
        percent: Option<u32>,
    }

    impl Layout {
        fn now() -> Result<Self, String> {
            let (paths, modes) = query(QDC_ONLY_ACTIVE_PATHS)?;
            let screens = paths
                .iter()
                .map(|p| {
                    let m = modes.get(unsafe { p.sourceInfo.Anonymous.modeInfoIdx } as usize);
                    let m = m.map(|m| unsafe { m.Anonymous.sourceMode }).unwrap_or_default();
                    let r = p.targetInfo.refreshRate;
                    Screen {
                        device: device(p).0,
                        at: (m.position.x, m.position.y),
                        size: (m.width, m.height),
                        hz: (f64::from(r.Numerator) / f64::from(r.Denominator.max(1))).round() as u32,
                        percent: scale(p).map(|s| s.percent()),
                    }
                })
                .collect();
            Ok(Layout { paths, modes, screens, there: plugged_in()? })
        }

        /// The same monitors in the same places, whatever their scaling.
        fn same_places(&self, o: &Layout) -> bool {
            let sorted = |l: &Layout| {
                let mut s: Vec<_> = l.screens.iter().cloned().map(|s| Screen { percent: None, ..s }).collect();
                s.sort_by(|a, b| a.device.cmp(&b.device));
                s
            };
            sorted(self) == sorted(o)
        }

        /// Windows' own memory brings the layout back. This is for what it didn't
        /// know, such as a refresh rate that was never saved.
        fn bring_back(&self) -> Result<(), String> {
            let now = Layout::now()?;
            if now.there != self.there {
                // Ours would switch the new one off. Windows has a layout for each
                // set of monitors.
                eprintln!("duohelper: a monitor came or went meanwhile, so Windows' own layout stays");
            } else if !self.same_places(&now) {
                eprintln!("duohelper: Windows' layout {:?} isn't the one from before {:?}", now.screens, self.screens);
                // A driver that restarted has new numbers.
                let all = query(QDC_ALL_PATHS)?.0;
                let (mut paths, mut modes) = (self.paths.clone(), self.modes.clone());
                for (p, s) in paths.iter_mut().zip(&self.screens) {
                    let there = all.iter().find(|a| a.targetInfo.targetAvailable.as_bool() && device(a).0 == s.device);
                    let there = there.ok_or("a monitor is gone")?;
                    let (old, new) = (p.targetInfo.adapterId, there.targetInfo.adapterId);
                    p.sourceInfo.adapterId = new;
                    p.targetInfo.adapterId = new;
                    for m in modes.iter_mut().filter(|m| m.adapterId == old) {
                        m.adapterId = new;
                    }
                }
                apply(&paths, &modes, SDC_USE_SUPPLIED_DISPLAY_CONFIG | SDC_ALLOW_CHANGES)?;
            }
            for p in query(QDC_ONLY_ACTIVE_PATHS)?.0 {
                let name = device(&p).0;
                let was = self.screens.iter().find(|s| s.device == name).and_then(|s| s.percent);
                if let (Some(was), Some(now)) = (was, scale(&p)) {
                    if now.percent() != was {
                        set_scale(&p, now.step_for(was));
                    }
                }
            }
            Ok(())
        }
    }

    // Windows' Settings changes the scaling with these two, which Microsoft
    // doesn't document. Steps count from the one it recommends for the monitor.
    const PERCENTS: [u32; 12] = [100, 125, 150, 175, 200, 225, 250, 300, 350, 400, 450, 500];

    #[repr(C)]
    #[derive(Default)]
    struct Scale {
        header: DISPLAYCONFIG_DEVICE_INFO_HEADER,
        min: i32,
        now: i32,
        max: i32,
    }

    #[repr(C)]
    struct SetScale {
        header: DISPLAYCONFIG_DEVICE_INFO_HEADER,
        step: i32,
    }

    impl Scale {
        fn percent(&self) -> u32 {
            PERCENTS[((self.now - self.min).max(0) as usize).min(PERCENTS.len() - 1)]
        }

        /// The nearest one that Windows allows here.
        fn step_for(&self, percent: u32) -> i32 {
            let i = PERCENTS.iter().rposition(|&p| p <= percent).unwrap_or(0) as i32;
            (i + self.min).clamp(self.min, self.max)
        }
    }

    fn header<T>(kind: i32, p: &Path) -> DISPLAYCONFIG_DEVICE_INFO_HEADER {
        DISPLAYCONFIG_DEVICE_INFO_HEADER {
            r#type: DISPLAYCONFIG_DEVICE_INFO_TYPE(kind),
            size: size_of::<T>() as u32,
            adapterId: p.sourceInfo.adapterId,
            id: p.sourceInfo.id,
        }
    }

    fn scale(p: &Path) -> Option<Scale> {
        let mut s = Scale { header: header::<Scale>(-3, p), ..Default::default() };
        (unsafe { DisplayConfigGetDeviceInfo(&mut s.header) } == 0).then_some(s)
    }

    fn set_scale(p: &Path, step: i32) {
        let s = SetScale { header: header::<SetScale>(-4, p), step };
        let r = unsafe { DisplayConfigSetDeviceInfo(&s.header) };
        if r != 0 {
            eprintln!("duohelper: can't set the scaling: {r}");
        }
    }

    /// The monitor for the phone: the one it has, or a virtual one that isn't
    /// part of the desktop, or else the one that is.
    pub fn phone_screen() -> Result<Path, String> {
        let have = FITTED.lock().unwrap().as_ref().map(|f| f.device.clone());
        let there = |p: &Path| p.targetInfo.targetAvailable.as_bool();
        let all: Vec<Path> = query(QDC_ALL_PATHS)?.0.into_iter().filter(|p| there(p) && is_virtual(p)).collect();
        if let Some(have) = have {
            return all.into_iter().find(|p| device(p).0 == have).ok_or("the phone's screen is gone".into());
        }
        let used: Vec<String> = query(QDC_ONLY_ACTIVE_PATHS)?.0.iter().map(|p| device(p).0).collect();
        let free = all.iter().find(|p| !used.contains(&device(p).0));
        free.or(all.first()).copied().ok_or("the Virtual Display Driver isn't installed or is switched off".into())
    }

    /// The phone's screen, if it is the only one.
    fn phone_only() -> Option<(Path, (u32, u32))> {
        let (paths, modes) = query(QDC_ONLY_ACTIVE_PATHS).ok()?;
        let [p] = &paths[..] else { return None };
        if FITTED.lock().unwrap().as_ref().is_none_or(|f| f.device != device(p).0) {
            return None;
        }
        let m = modes.get(unsafe { p.sourceInfo.Anonymous.modeInfoIdx } as usize)?;
        let s = unsafe { m.Anonymous.sourceMode };
        Some((*p, (s.width, s.height)))
    }

    fn show(w: u32, h: u32) -> Result<(u32, u32), String> {
        let mut p = phone_screen()?;
        p.flags = DISPLAYCONFIG_PATH_ACTIVE;
        p.sourceInfo.Anonymous.modeInfoIdx = 0;
        p.targetInfo.Anonymous.modeInfoIdx = DISPLAYCONFIG_PATH_MODE_IDX_INVALID;
        p.targetInfo.rotation = DISPLAYCONFIG_ROTATION_IDENTITY;
        p.targetInfo.scaling = DISPLAYCONFIG_SCALING_IDENTITY;
        p.targetInfo.refreshRate = DISPLAYCONFIG_RATIONAL { Numerator: HZ, Denominator: 1 };
        p.targetInfo.scanLineOrdering = DISPLAYCONFIG_SCANLINE_ORDERING_PROGRESSIVE;
        let mode = Mode {
            infoType: DISPLAYCONFIG_MODE_INFO_TYPE_SOURCE,
            id: p.sourceInfo.id,
            adapterId: p.sourceInfo.adapterId,
            Anonymous: DISPLAYCONFIG_MODE_INFO_0 {
                sourceMode: DISPLAYCONFIG_SOURCE_MODE {
                    width: w,
                    height: h,
                    pixelFormat: DISPLAYCONFIG_PIXELFORMAT_32BPP,
                    position: POINTL { x: 0, y: 0 },
                },
            },
        };
        // Not saved: see the top of this file.
        apply(&[p], &[mode], SDC_USE_SUPPLIED_DISPLAY_CONFIG | SDC_ALLOW_CHANGES | SDC_FORCE_MODE_ENUMERATION)?;
        phone_only().map(|p| p.1).ok_or("Windows didn't switch to the phone's screen".into())
    }

    /// `w` and `h` in points. Like a Mac, the screen gets two pixels for each, and
    /// Windows makes everything twice as big: sharp text in the same size.
    pub fn fit(w: u32, h: u32) -> Result<(u32, u32), String> {
        let first = !fitted();
        if first {
            if other_stream() {
                return Err("Sunshine is showing the screen to another device".into());
            }
            let device = device(&phone_screen()?).0;
            let before = Layout::now()?;
            eprintln!("duohelper: the phone gets {device}; before: {:?}", before.screens);
            let virtual_on = before.paths.iter().any(is_virtual);
            let f = Fitted { device, scale: None, before, virtual_on };
            write_note(&f);
            *FITTED.lock().unwrap() = Some(f);
        }
        let size = show_exactly(w * DENSITY, h * DENSITY)?;
        let Some((p, _)) = phone_only() else { return Ok(size) };
        if let Some(s) = scale(&p) {
            if let Some(f) = FITTED.lock().unwrap().as_mut() {
                if f.scale.is_none() {
                    f.scale = Some(s.now);
                    write_note(f);
                }
            }
            let step = s.step_for(100 * DENSITY);
            if step != s.now {
                set_scale(&p, step);
            }
            let hz = Layout::now().map_or(0, |l| l.screens.first().map_or(0, |s| s.hz));
            eprintln!("duohelper: {}x{} at {hz} Hz, {}%", size.0, size.1, scale(&p).map_or(0, |s| s.percent()));
        }
        Ok(size)
    }

    fn show_exactly(w: u32, h: u32) -> Result<(u32, u32), String> {
        if add_size(w, h)? {
            reload_driver();
            // The virtual monitor goes away for a moment and comes back.
            let start = Instant::now();
            // Another program's driver we don't start anew, so it gets more time.
            while start.elapsed() < Duration::from_secs(if ours() { 4 } else { 8 }) {
                std::thread::sleep(Duration::from_millis(250));
                if show(w, h) == Ok((w, h)) {
                    return Ok((w, h));
                }
            }
            if ours() {
                restart_driver();
                std::thread::sleep(Duration::from_secs(2));
            }
        }
        // Without the exact size Windows picks a near one, which still beats a
        // widescreen monitor squeezed onto a phone.
        show(w, h)
    }

    /// Puts back only what we changed, so a helper that starts or stops while no
    /// phone was here leaves the screens alone.
    pub fn restore() -> Result<(), String> {
        let now = FITTED.lock().unwrap().as_ref().map(|f| (f.device.clone(), f.scale));
        // Without the first, we were killed.
        if let Some((phone, step)) = now.or_else(read_note) {
            let used = query(QDC_ONLY_ACTIVE_PATHS)?.0;
            if let (Some(p), Some(step)) = (used.iter().find(|p| device(p).0 == phone), step) {
                set_scale(p, step);
            }
            if !ours() || real_monitor()? {
                apply(&[], &[], SDC_USE_DATABASE_CURRENT)?;
            }
            if let Some(f) = FITTED.lock().unwrap().take() {
                if let Err(e) = f.before.bring_back() {
                    eprintln!("duohelper: the screens aren't quite as before: {e}");
                }
            }
            if let Some(f) = note(NOTE) {
                let _ = std::fs::remove_file(f);
            }
        }
        if ours() && real_monitor()? { park() } else { Ok(()) }
    }

    fn real_monitor() -> Result<bool, String> {
        Ok(query(QDC_ALL_PATHS)?.0.iter().any(|p| p.targetInfo.targetAvailable.as_bool() && !is_virtual(p)))
    }

    /// Windows adds any new monitor to the desktop. Take our own virtual one off
    /// it, for good, so no window or pointer gets lost there.
    fn park() -> Result<(), String> {
        let (mut paths, modes) = query(QDC_ONLY_ACTIVE_PATHS)?;
        let before = paths.len();
        paths.retain(|p| !is_virtual(p));
        if paths.is_empty() || paths.len() == before {
            return Ok(());
        }
        apply(&paths, &modes, SDC_USE_SUPPLIED_DISPLAY_CONFIG | SDC_ALLOW_CHANGES | SDC_SAVE_TO_DATABASE)
    }

    /// Is the user's own Sunshine streaming to somebody? It sets the size of the
    /// main screen itself. Its picture port is only open while it does.
    fn other_stream() -> bool {
        const PICTURE: u16 = 47998;
        let mut size = 0;
        unsafe {
            GetExtendedUdpTable(None, &mut size, false, AF_INET.0 as u32, UDP_TABLE_BASIC, 0);
            // Room for sockets opened meanwhile. Each row is two numbers.
            let mut t = vec![0u32; size as usize / 4 + 64];
            size = t.len() as u32 * 4;
            if GetExtendedUdpTable(Some(t.as_mut_ptr().cast()), &mut size, false, AF_INET.0 as u32, UDP_TABLE_BASIC, 0) != 0 {
                return false;
            }
            t[1..].chunks_exact(2).take(t[0] as usize).any(|r| u16::from_be(r[1] as u16) == PICTURE)
        }
    }

    /// Adds the size to the driver's list. False if it was there already.
    fn add_size(w: u32, h: u32) -> Result<bool, String> {
        let file = r"C:\VirtualDisplayDriver\vdd_settings.xml";
        let xml = std::fs::read_to_string(file).map_err(|e| format!("{file}: {e}"))?;
        let Some(new) = with_size(&xml, w, h) else { return Ok(false) };
        let copy = std::path::Path::new(file).with_file_name("vdd_settings.before-duohelper.xml");
        if !copy.exists() {
            std::fs::write(&copy, &xml).map_err(|e| format!("{}: {e}", copy.display()))?;
        }
        std::fs::write(file, new).map_err(|e| format!("{file}: {e}"))?;
        Ok(true)
    }

    fn with_size(xml: &str, w: u32, h: u32) -> Option<String> {
        let squeezed: String = xml.chars().filter(|c| !c.is_whitespace()).collect();
        let size = format!("<width>{w}</width><height>{h}</height><refresh_rate>{HZ}</refresh_rate>");
        if squeezed.contains(&size) {
            return None;
        }
        let entry = format!("    <resolution>{size}</resolution>\n    </resolutions>");
        Some(xml.replacen("</resolutions>", &entry, 1))
    }

    fn reload_driver() {
        let cmd: Vec<u8> = "RELOAD_DRIVER".encode_utf16().flat_map(u16::to_le_bytes).collect();
        let sent = std::fs::OpenOptions::new().read(true).write(true).open(PIPE)
            .and_then(|mut p| p.write_all(&cmd));
        if let Err(e) = sent {
            eprintln!("duohelper: can't reach the display driver: {e}");
        }
    }

    /// Slower, and needs administrator rights, but always works.
    fn restart_driver() {
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        let r = std::process::Command::new("pnputil")
            .args(["/restart-device", "/deviceid", DRIVER_ID])
            .creation_flags(CREATE_NO_WINDOW)
            .output();
        eprintln!("duohelper: restarted the display driver: {r:?}");
    }

    #[cfg(test)]
    mod tests {
        use super::{with_size, Scale};

        #[test]
        fn adds_a_size_once() {
            let xml = "<vdd_settings><resolutions>\n<resolution>\n <width>800</width>\n <height>600</height>\n<refresh_rate>120</refresh_rate></resolution>\n</resolutions></vdd_settings>";
            assert_eq!(with_size(xml, 800, 600), None);
            let new = with_size(xml, 1002, 1426).unwrap();
            assert!(new.contains("<width>800</width>") && new.ends_with("</resolutions></vdd_settings>"));
            assert_eq!(with_size(&new, 1002, 1426), None);
            // The same size, but slower.
            assert!(with_size(&xml.replace("120", "60"), 800, 600).is_some());
        }

        #[test]
        fn counts_scaling_from_the_recommended_step() {
            // Recommended 150%, allowed 100 to 225%, now 125%.
            let s = Scale { min: -2, now: -1, max: 3, ..Default::default() };
            assert_eq!(s.percent(), 125);
            assert_eq!(s.step_for(200), 2);
            assert_eq!(s.step_for(100), -2);
            assert_eq!(s.step_for(300), 3);
        }
    }
}

// --------------------------------------------------------------------- driver

mod driver {
    use super::*;
    use windows::core::{w, GUID};
    use windows::Win32::Devices::DeviceAndDriverInstallation::*;

    const DISPLAY_CLASS: GUID = GUID::from_u128(0x4d36e968_e325_11ce_bfc1_08002be10318);

    /// What "Add legacy hardware" in Device Manager does.
    pub fn add(inf: &str) -> windows::core::Result<()> {
        let id = w!("Root\\MttVDD");
        unsafe {
            let set = SetupDiCreateDeviceInfoList(Some(&DISPLAY_CLASS), None)?;
            let mut dev = SP_DEVINFO_DATA { cbSize: size_of::<SP_DEVINFO_DATA>() as u32, ..Default::default() };
            let made = (|| {
                SetupDiCreateDeviceInfoW(set, w!("Display"), &DISPLAY_CLASS, None, None, DICD_GENERATE_ID, Some(&mut dev))?;
                // A list of strings, so it ends with two zeros.
                let ids: Vec<u8> = "Root\\MttVDD\0\0".encode_utf16().flat_map(u16::to_le_bytes).collect();
                SetupDiSetDeviceRegistryPropertyW(set, &mut dev, SPDRP_HARDWAREID, Some(&ids))?;
                SetupDiCallClassInstaller(DIF_REGISTERDEVICE, set, Some(&dev))?;
                UpdateDriverForPlugAndPlayDevicesW(None, id, &HSTRING::from(inf), INSTALLFLAG_FORCE, None)
                    .inspect_err(|_| {
                        let _ = SetupDiCallClassInstaller(DIF_REMOVE, set, Some(&dev));
                    })
            })();
            let _ = SetupDiDestroyDeviceInfoList(set);
            made
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn leaves_out_what_is_not_an_app() {
        assert!(is_app("Calculator", "Microsoft.WindowsCalculator_8wekyb3d8bbwe!App", ""));
        assert!(is_app("Steam", "Valve.Steam", r"C:\Steam\Steam.exe"));
        assert!(!is_app("Uninstall Steam", "x", r"C:\Steam\uninstall.exe"));
        assert!(!is_app("Manual", "x", r"C:\App\manual.pdf"));
        assert!(!is_app("Website", "https://example.com/", ""));
    }
}
