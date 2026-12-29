//! Where the windows are, for desk.rs.

use super::*;
use crate::desk::{Desk, Rect, Room, Win};
use windows::Win32::Foundation::{HWND, LPARAM, LRESULT, RECT, WPARAM};

fn rect(r: RECT) -> Rect {
    Rect::new(r.left, r.top, r.right - r.left, r.bottom - r.top)
}

/// All of it, and what is seen: Windows gives a window invisible edges to pull at.
pub fn boxes(h: HWND) -> Option<(RECT, RECT)> {
    let mut all = RECT::default();
    unsafe { GetWindowRect(h, &mut all) }.ok()?;
    let mut seen = all;
    let size = size_of::<RECT>() as u32;
    let _ = unsafe { DwmGetWindowAttribute(h, DWMWA_EXTENDED_FRAME_BOUNDS, (&mut seen as *mut RECT).cast(), size) };
    Some((all, seen))
}

pub fn main_screen() -> (HMONITOR, MONITORINFO) {
    let mut m = MONITORINFO { cbSize: size_of::<MONITORINFO>() as u32, ..Default::default() };
    unsafe {
        let screen = MonitorFromPoint(POINT::default(), MONITOR_DEFAULTTOPRIMARY);
        let _ = GetMonitorInfoW(screen, &mut m);
        (screen, m)
    }
}

/// Maximized, and really as big as that. Some only take one size.
fn fills(h: HWND, r: Rect, m: &MONITORINFO) -> bool {
    let (room, all) = (rect(m.rcWork), rect(m.rcMonitor));
    let most = |size: i32, room: i32, all: i32| size >= room * 9 / 10 && size <= all + 40;
    unsafe { IsZoomed(h) }.as_bool() && most(r.w, room.w, all.w) && most(r.h, room.h, all.h)
}

/// The same for the window in front.
pub fn full(h: HWND) -> bool {
    let mut m = MONITORINFO { cbSize: size_of::<MONITORINFO>() as u32, ..Default::default() };
    let there = unsafe { GetMonitorInfoW(MonitorFromWindow(h, MONITOR_DEFAULTTONEAREST), &mut m) }.as_bool();
    boxes(h).filter(|_| there).map_or(unsafe { IsZoomed(h) }.as_bool(), |b| fills(h, rect(b.1), &m))
}

/// Pixels to a point there.
pub fn scale(screen: HMONITOR) -> f64 {
    let (mut x, mut y) = (96, 96);
    let _ = unsafe { GetDpiForMonitor(screen, MDT_EFFECTIVE_DPI, &mut x, &mut y) };
    f64::from(x.max(96)) / 96.0
}

pub fn main_scale() -> i32 {
    scale(main_screen().0).round() as i32
}

/// Every window that can be seen, front to back.
pub fn all() -> Vec<HWND> {
    unsafe extern "system" fn each(h: HWND, out: LPARAM) -> windows::core::BOOL {
        unsafe {
            if IsWindowVisible(h).as_bool() && !IsIconic(h).as_bool() {
                (*(out.0 as *mut Vec<HWND>)).push(h);
            }
        }
        true.into()
    }
    let mut out: Vec<HWND> = vec![];
    let _ = unsafe { EnumWindows(Some(each), LPARAM(&mut out as *mut _ as isize)) };
    out
}

/// A menu, or a dialog of the window behind it.
pub fn pops_up(h: HWND, front: HWND) -> bool {
    unsafe {
        let look = WINDOW_EX_STYLE(GetWindowLongPtrW(h, GWL_EXSTYLE) as u32);
        let mut cloaked = 0u32;
        let _ = DwmGetWindowAttribute(h, DWMWA_CLOAKED, (&mut cloaked as *mut u32).cast(), 4);
        if look.contains(WS_EX_TRANSPARENT) || cloaked != 0 {
            return false;
        }
        let (mut a, mut b) = (0, 0);
        GetWindowThreadProcessId(h, Some(&mut a));
        GetWindowThreadProcessId(front, Some(&mut b));
        let class = class_name(h);
        class == "#32768" || a == b && class != "tooltips_class32"
    }
}

impl Desk for Windows {
    fn room(&mut self) -> Option<Room> {
        let (screen, m) = main_screen();
        let place = rect(m.rcMonitor);
        if place.w <= 0 {
            return None;
        }
        let (mut windows, mut popups, mut above): (Vec<Win>, Vec<Rect>, Vec<HWND>) = Default::default();
        for h in all() {
            if !unsafe { in_alt_tab(h) } {
                if windows.is_empty() {
                    above.push(h);
                }
                continue;
            }
            if unsafe { MonitorFromWindow(h, MONITOR_DEFAULTTONEAREST) } != screen {
                continue;
            }
            let Some((_, seen)) = boxes(h) else { continue };
            if windows.is_empty() {
                let clear = above.iter().filter(|&&p| pops_up(p, h)).filter_map(|&p| boxes(p));
                popups = clear.map(|b| rect(b.1)).filter(|r| r.w > 8 && r.h > 8).collect();
            }
            let style = WINDOW_STYLE(unsafe { GetWindowLongPtrW(h, GWL_STYLE) } as u32);
            let r = rect(seen);
            // A game or a video over everything, too.
            let full = r == place || fills(h, r, &m);
            let sizes = style.contains(WS_THICKFRAME);
            // Those that draw all of it themselves, but not a game.
            let moves = sizes || style.contains(WS_CAPTION) || style.contains(WS_MINIMIZEBOX);
            windows.push(Win { n: number(h), rect: r, full, moves, sizes });
        }
        Some(Room { screen: place, area: rect(m.rcWork), windows, popups })
    }

    fn place(&mut self, n: i64, to: Rect) -> Rect {
        let h = window(n);
        self.filled.retain(|&f| f != h);
        self.seen.insert(h.0 as isize);
        unsafe {
            if IsHungAppWindow(h).as_bool() {
                return boxes(h).map_or(to, |b| rect(b.1));
            }
            if IsZoomed(h).as_bool() {
                // To there at once, without a jump to where it was before.
                let mut p = WINDOWPLACEMENT { length: size_of::<WINDOWPLACEMENT>() as u32, ..Default::default() };
                if GetWindowPlacement(h, &mut p).is_ok() {
                    p.rcNormalPosition = RECT { left: to.x, top: to.y, right: to.x + to.w, bottom: to.y + to.h };
                    p.showCmd = SW_SHOWNOACTIVATE.0 as u32;
                    let _ = SetWindowPlacement(h, &p);
                }
                if IsZoomed(h).as_bool() {
                    let _ = ShowWindow(h, SW_RESTORE);
                }
            }
            let Some((all, seen)) = boxes(h) else { return to };
            let (left, top) = (seen.left - all.left, seen.top - all.top);
            let (w, h_) = (to.w + left + all.right - seen.right, to.h + top + all.bottom - seen.bottom);
            // One that nobody can pull bigger or smaller would only be cut off.
            let sizes = WINDOW_STYLE(GetWindowLongPtrW(h, GWL_STYLE) as u32).contains(WS_THICKFRAME);
            let keep = if sizes { SET_WINDOW_POS_FLAGS(0) } else { SWP_NOSIZE };
            let _ = SetWindowPos(h, None, to.x - left, to.y - top, w, h_, keep | SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOOWNERZORDER);
            boxes(h).map_or(to, |b| rect(b.1))
        }
    }

    fn maximize(&mut self, n: i64) {
        let _ = unsafe { ShowWindowAsync(window(n), SW_MAXIMIZE) };
    }

    fn raise(&mut self, n: i64) {
        self.show_window(n);
    }

    fn outline(&mut self, at: Option<Rect>) {
        let Some(h) = self.outline.get_or_insert_with(outline) else { return };
        let h = window(*h);
        unsafe {
            let Some(r) = at.filter(|r| r.w > 0) else {
                let _ = ShowWindowAsync(h, SW_HIDE);
                return;
            };
            // As on the Mac: a white line with round corners, a little inside.
            let k = main_scale();
            let (gap, line, round) = (6 * k, 3 * k, 28 * k);
            let (w, h_) = (r.w - 2 * gap, r.h - 2 * gap);
            let ring = CreateRoundRectRgn(0, 0, w + 1, h_ + 1, round, round);
            let hole = CreateRoundRectRgn(line, line, w - line + 1, h_ - line + 1, round - 2 * line, round - 2 * line);
            CombineRgn(Some(ring), Some(ring), Some(hole), RGN_DIFF);
            let _ = DeleteObject(hole.into());
            // From here on the ring is the window's.
            SetWindowRgn(h, Some(ring), true);
            let _ = SetWindowPos(h, Some(HWND_TOPMOST), r.x + gap, r.y + gap, w, h_, SWP_NOACTIVATE | SWP_SHOWWINDOW);
        }
    }
}

/// A window of our own, which clicks go through, on a thread that looks after it.
fn outline() -> Option<i64> {
    unsafe extern "system" fn run(h: HWND, m: u32, w: WPARAM, l: LPARAM) -> LRESULT {
        unsafe { DefWindowProcW(h, m, w, l) }
    }
    let (tell, told) = channel();
    std::thread::spawn(move || unsafe {
        let class = WNDCLASSW {
            lpfnWndProc: Some(run),
            hbrBackground: HBRUSH(GetStockObject(WHITE_BRUSH).0),
            lpszClassName: w!("DuoHelperOutline"),
            ..Default::default()
        };
        RegisterClassW(&class);
        let look = WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TOPMOST;
        let made = CreateWindowExW(look, class.lpszClassName, None, WS_POPUP, 0, 0, 1, 1, None, None, None, None);
        if let Ok(h) = &made {
            let _ = SetLayeredWindowAttributes(*h, COLORREF(0), 230, LWA_ALPHA);
        }
        let _ = tell.send(made.map(number).map_err(|e| eprintln!("duohelper: no outline: {e}")).ok());
        let mut m = MSG::default();
        while GetMessageW(&mut m, None, 0, 0).as_bool() {
            DispatchMessageW(&m);
        }
    });
    told.recv().ok().flatten()
}
