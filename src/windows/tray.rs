//! DuoDesk's icon by the clock: hollow while nobody is here, filled while a device
//! is connected. A click says who, and opens DuoDesk if it is on this computer.
//! On a thread of its own, from the first time the server says who is here.

use super::*;
use crate::tray::{part, text, ICONS};
use std::sync::atomic::AtomicIsize;
use windows::Win32::System::Registry::{RegGetValueW, HKEY_CURRENT_USER, RRF_RT_REG_DWORD};

const CLICKED: u32 = WM_APP + 1;
const CHANGED: u32 = WM_APP + 2;
const OPEN: usize = 1;

static WHO: Mutex<Option<Vec<String>>> = Mutex::new(None);
static WINDOW: AtomicIsize = AtomicIsize::new(0);
/// Explorer has started (again) and knows no icons.
static STARTED: AtomicU32 = AtomicU32::new(0);

pub fn devices(names: Vec<String>) {
    let mut who = WHO.lock().unwrap();
    let first = who.is_none();
    if who.as_ref() == Some(&names) {
        return;
    }
    *who = Some(names);
    drop(who);
    if first {
        std::thread::spawn(run);
    }
    // 0 while the thread is starting; then it looks by itself.
    let h = WINDOW.load(Ordering::SeqCst);
    if h != 0 {
        let _ = unsafe { PostMessageW(Some(window(h as i64)), CHANGED, WPARAM(0), LPARAM(0)) };
    }
}

fn now() -> Vec<String> {
    WHO.lock().unwrap().clone().unwrap_or_default()
}

fn run() {
    unsafe {
        let _ = CoInitializeEx(None, COINIT_APARTMENTTHREADED);
        let class = WNDCLASSW { lpfnWndProc: Some(hears), lpszClassName: w!("DuoHelperTray"), ..Default::default() };
        RegisterClassW(&class);
        STARTED.store(RegisterWindowMessageW(w!("TaskbarCreated")), Ordering::SeqCst);
        let h = match CreateWindowExW(WS_EX_TOOLWINDOW, class.lpszClassName, None, WS_POPUP, 0, 0, 0, 0, None, None, None, None) {
            Ok(h) => h,
            Err(e) => return eprintln!("duohelper: no icon by the clock: {e}"),
        };
        // We run as administrator, Explorer doesn't.
        for m in [CLICKED, STARTED.load(Ordering::SeqCst)] {
            let _ = ChangeWindowMessageFilterEx(h, m, MSGFLT_ALLOW, None);
        }
        WINDOW.store(h.0 as isize, Ordering::SeqCst);
        show(h);
        // Right after signing in there may be no taskbar yet.
        SetTimer(Some(h), 1, 5000, None);
        let mut m = MSG::default();
        while GetMessageW(&mut m, None, 0, 0).as_bool() {
            let _ = TranslateMessage(&m);
            DispatchMessageW(&m);
        }
    }
}

unsafe extern "system" fn hears(h: HWND, m: u32, w: WPARAM, l: LPARAM) -> LRESULT {
    match m {
        CLICKED if matches!(l.0 as u32, WM_LBUTTONUP | WM_RBUTTONUP) => menu(h),
        // The taskbar's color, its size, or the whole taskbar.
        CHANGED | WM_SETTINGCHANGE | WM_DISPLAYCHANGE | WM_TIMER => show(h),
        _ if m != 0 && m == STARTED.load(Ordering::SeqCst) => show(h),
        _ => return unsafe { DefWindowProcW(h, m, w, l) },
    }
    LRESULT(0)
}

fn show(h: HWND) {
    let who = now();
    let words = format!("DuoDesk: {}", text(&who));
    let mut n = NOTIFYICONDATAW {
        cbSize: size_of::<NOTIFYICONDATAW>() as u32,
        hWnd: h,
        uID: 1,
        uFlags: NIF_ICON | NIF_TIP | NIF_MESSAGE,
        uCallbackMessage: CLICKED,
        ..Default::default()
    };
    // The last place stays 0. Not half a character.
    let wide: Vec<u16> = words.chars().take(60).collect::<String>().encode_utf16().take(127).collect();
    n.szTip[..wide.len()].copy_from_slice(&wide);
    unsafe {
        let side = GetSystemMetricsForDpi(SM_CXSMICON, (96.0 * desk::scale(desk::main_screen().0)) as u32).max(16);
        let Some(i) = icon(ICONS[usize::from(!who.is_empty())][usize::from(light())], side) else { return };
        n.hIcon = i;
        if !Shell_NotifyIconW(NIM_MODIFY, &n).as_bool() {
            let _ = Shell_NotifyIconW(NIM_ADD, &n);
        }
        let _ = DestroyIcon(i);
        // Nobody sees this one; it is for the tests.
        let _ = SetWindowTextW(h, &HSTRING::from(words));
    }
}

/// Is the taskbar light? Windows' own default is.
pub fn light() -> bool {
    let (mut v, mut n) = (1u32, 4u32);
    let key = w!(r"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
    let out = Some((&mut v as *mut u32).cast());
    let r = unsafe { RegGetValueW(HKEY_CURRENT_USER, key, w!("SystemUsesLightTheme"), RRF_RT_REG_DWORD, None, out, Some(&mut n)) };
    r.is_err() || v != 0
}

fn icon(ico: &[u8], side: i32) -> Option<HICON> {
    unsafe { CreateIconFromResourceEx(part(ico, side)?, true, 0x30000, side, side, LR_DEFAULTCOLOR) }
        .map_err(|e| eprintln!("duohelper: the icon by the clock: {e}"))
        .ok()
}

fn duodesk() -> Option<String> {
    let exe = std::path::Path::new(&std::env::var_os("ProgramFiles")?).join(r"DuoDesk\app\DuoDesk.exe");
    exe.exists().then(|| exe.display().to_string())
}

fn menu(h: HWND) {
    unsafe {
        let Ok(m) = CreatePopupMenu() else { return };
        let _ = AppendMenuW(m, MF_STRING | MF_GRAYED, 0, &HSTRING::from(text(&now()).replace('&', "&&")));
        let _ = AppendMenuW(m, MF_SEPARATOR, 0, None);
        let app = duodesk();
        if app.is_some() {
            let _ = AppendMenuW(m, MF_STRING, OPEN, w!("Open DuoDesk"));
        }
        let _ = AppendMenuW(m, MF_STRING | MF_GRAYED, 0, &HSTRING::from(concat!("DuoHelper ", env!("CARGO_PKG_VERSION"))));
        let mut p = POINT::default();
        let _ = GetCursorPos(&mut p);
        // Otherwise a click elsewhere doesn't close it.
        let _ = SetForegroundWindow(h);
        let picked = TrackPopupMenu(m, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, p.x, p.y, None, h, None);
        let _ = PostMessageW(Some(h), WM_NULL, WPARAM(0), LPARAM(0));
        let _ = DestroyMenu(m);
        if let Some(app) = app.filter(|_| picked.0 as usize == OPEN) {
            // By Explorer, so not as administrator.
            if let Err(e) = start(&app) {
                eprintln!("duohelper: can't open DuoDesk: {e}");
            }
        }
    }
}
