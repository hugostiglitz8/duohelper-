//! The phone as a trackpad and keyboard, for remote.rs.

use super::*;
use crate::remote::{Act, Media, Mods};
use windows::Win32::Foundation::POINT;

/// Of the wheel, for a point a finger moves: about as far as a page goes with it.
const WHEEL: f64 = 1.2;

#[derive(Default)]
pub struct Pad {
    /// Where we put the pointer, also between two pixels, and when.
    at: Option<(f64, f64, Instant)>,
    /// What is left of the wheel, across and down.
    rolled: (f64, f64),
}

fn mouse(flags: MOUSE_EVENT_FLAGS, data: i32) -> INPUT {
    INPUT {
        r#type: INPUT_MOUSE,
        Anonymous: INPUT_0 { mi: MOUSEINPUT { dwFlags: flags, mouseData: data as u32, ..Default::default() } },
    }
}

fn button(b: u8, down: bool) -> INPUT {
    // For left-handed people Windows swaps them once more.
    let b = if b < 2 && unsafe { GetSystemMetrics(SM_SWAPBUTTON) } != 0 { 1 - b } else { b };
    mouse(match (b, down) {
        (0, true) => MOUSEEVENTF_LEFTDOWN,
        (0, false) => MOUSEEVENTF_LEFTUP,
        (1, true) => MOUSEEVENTF_RIGHTDOWN,
        (1, false) => MOUSEEVENTF_RIGHTUP,
        (_, true) => MOUSEEVENTF_MIDDLEDOWN,
        (_, false) => MOUSEEVENTF_MIDDLEUP,
    }, 0)
}

pub fn key(k: VIRTUAL_KEY, down: bool) -> INPUT {
    // Without it these are the ones of the number pad, and Shift does nothing.
    let far = [
        VK_LEFT, VK_RIGHT, VK_UP, VK_DOWN, VK_HOME, VK_END, VK_PRIOR, VK_NEXT, VK_INSERT, VK_DELETE, VK_DIVIDE, VK_LWIN,
        VK_MEDIA_PLAY_PAUSE, VK_MEDIA_NEXT_TRACK, VK_MEDIA_PREV_TRACK, VK_VOLUME_MUTE, VK_VOLUME_UP, VK_VOLUME_DOWN,
    ].contains(&k);
    let mut flags = if far { KEYEVENTF_EXTENDEDKEY } else { KEYBD_EVENT_FLAGS(0) };
    if !down {
        flags |= KEYEVENTF_KEYUP;
    }
    let scan = unsafe { MapVirtualKeyW(k.0.into(), MAPVK_VK_TO_VSC) } as u16;
    INPUT {
        r#type: INPUT_KEYBOARD,
        Anonymous: INPUT_0 { ki: KEYBDINPUT { wVk: k, wScan: scan, dwFlags: flags, ..Default::default() } },
    }
}

/// These, while the others are held.
fn holding(held: Mods, what: Vec<INPUT>) {
    let all = [(held.ctrl, VK_CONTROL), (held.alt, VK_MENU), (held.shift, VK_SHIFT), (held.win, VK_LWIN)];
    let on: Vec<_> = all.iter().filter(|m| m.0).map(|m| m.1).collect();
    let mut keys: Vec<INPUT> = on.iter().map(|&k| key(k, true)).collect();
    keys.extend(what);
    keys.extend(on.iter().rev().map(|&k| key(k, false)));
    send(&keys);
}

fn tap(k: VIRTUAL_KEY, held: Mods) {
    holding(held, vec![key(k, true), key(k, false)]);
}

/// Typed as it is, whatever the keyboard layout.
pub fn text(text: &str) {
    let mut keys = vec![];
    for c in text.encode_utf16() {
        if let Some(k) = match c { 10 => Some(VK_RETURN), 9 => Some(VK_TAB), _ => None } {
            keys.extend([key(k, true), key(k, false)]);
            continue;
        }
        keys.extend([KEYBD_EVENT_FLAGS(0), KEYEVENTF_KEYUP].map(|f| INPUT {
            r#type: INPUT_KEYBOARD,
            Anonymous: INPUT_0 { ki: KEYBDINPUT { wScan: c, dwFlags: KEYEVENTF_UNICODE | f, ..Default::default() } },
        }));
    }
    send(&keys);
}

/// Its key, and whether that one needs Shift.
fn named(name: &str) -> Option<(VIRTUAL_KEY, bool)> {
    let mut chars = name.encode_utf16();
    if let (Some(c), None) = (chars.next(), chars.next()) {
        let k = unsafe { VkKeyScanW(c) };
        return (k != -1).then(|| (VIRTUAL_KEY(k as u16 & 0xff), k & 0x100 != 0));
    }
    let numbered = |start: &str| name.strip_prefix(start)?.parse::<u16>().ok();
    if let Some(n) = numbered("F").filter(|n| (1..=24).contains(n)) {
        return Some((VIRTUAL_KEY(VK_F1.0 + n - 1), false));
    }
    if let Some(n) = numbered("NUMPAD").filter(|n| *n < 10) {
        return Some((VIRTUAL_KEY(VK_NUMPAD0.0 + n), false));
    }
    let k = match name {
        "RETURN" | "ENTER" => VK_RETURN,
        "TAB" => VK_TAB,
        "SPACE" => VK_SPACE,
        "BACK" => VK_BACK,
        "ESCAPE" => VK_ESCAPE,
        "DELETE" => VK_DELETE,
        "HOME" => VK_HOME,
        "LEFT" => VK_LEFT,
        "UP" => VK_UP,
        "RIGHT" => VK_RIGHT,
        "DOWN" => VK_DOWN,
        "PRIOR" => VK_PRIOR,
        "NEXT" => VK_NEXT,
        "END" => VK_END,
        "INSERT" => VK_INSERT,
        "CLEAR" => VK_CLEAR,
        "MULTIPLY" => VK_MULTIPLY,
        "ADD" => VK_ADD,
        "SUBTRACT" => VK_SUBTRACT,
        "DECIMAL" => VK_DECIMAL,
        "DIVIDE" => VK_DIVIDE,
        "MINUS" => VK_OEM_MINUS,
        "PLUS" => VK_OEM_PLUS, // the key with = and +
        "LBRACKET" => VK_OEM_4,
        "RBRACKET" => VK_OEM_6,
        "BACKSLASH" => VK_OEM_5,
        "SEMICOLON" => VK_OEM_1,
        "QUOTE" => VK_OEM_7,
        "COMMA" => VK_OEM_COMMA,
        "SLASH" => VK_OEM_2,
        _ => return None,
    };
    Some((k, false))
}

impl Pad {
    /// Windows is a little behind with where the pointer is, so while it moves we
    /// count on ourselves.
    fn go(&mut self, dx: f64, dy: f64) {
        let mut p = POINT::default();
        let _ = unsafe { GetCursorPos(&mut p) };
        let from = self.at.filter(|a| a.2.elapsed() < Duration::from_millis(150));
        let (px, py) = from.map_or((f64::from(p.x), f64::from(p.y)), |a| (a.0, a.1));
        let on = |x: f64, y: f64, or| unsafe { MonitorFromPoint(POINT { x: x.floor() as i32, y: y.floor() as i32 }, or) };
        let here = on(px, py, MONITOR_DEFAULTTONEAREST);
        let k = desk::scale(here);
        let (mut x, mut y) = (px + dx * k, py + dy * k);
        if on(x, y, MONITOR_DEFAULTTONULL).is_invalid() {
            // Next to all screens: the edge of the one it was on.
            let mut m = MONITORINFO { cbSize: size_of::<MONITORINFO>() as u32, ..Default::default() };
            if unsafe { GetMonitorInfoW(here, &mut m) }.as_bool() {
                let r = m.rcMonitor;
                x = x.clamp(r.left.into(), f64::from(r.right - 1));
                y = y.clamp(r.top.into(), f64::from(r.bottom - 1));
            }
        }
        self.at = Some((x, y, Instant::now()));
        let part = |v: f64, start, size| unsafe {
            // The middle of the pixel, so that nothing is lost on the way.
            let size = f64::from(GetSystemMetrics(size).max(1));
            ((v.floor() - f64::from(GetSystemMetrics(start)) + 0.5) * 65536.0 / size) as i32
        };
        let mut m = mouse(MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK, 0);
        m.Anonymous.mi.dx = part(x, SM_XVIRTUALSCREEN, SM_CXVIRTUALSCREEN);
        m.Anonymous.mi.dy = part(y, SM_YVIRTUALSCREEN, SM_CYVIRTUALSCREEN);
        send(&[m]);
    }

    fn scroll(&mut self, x: f64, y: f64) {
        let r = &mut self.rolled;
        *r = (r.0 - x * WHEEL, r.1 + y * WHEEL);
        for (left, wheel) in [(&mut r.0, MOUSEEVENTF_HWHEEL), (&mut r.1, MOUSEEVENTF_WHEEL)] {
            if left.abs() >= 1.0 {
                send(&[mouse(wheel, left.trunc() as i32)]);
                *left = left.fract();
            }
        }
    }

    pub fn act(&mut self, act: Act) {
        let win = Mods { win: true, ..Mods::default() };
        let ctrl = Mods { ctrl: true, ..Mods::default() };
        match act {
            Act::Move(x, y) => self.go(x, y),
            Act::Button(b, down) => send(&[button(b, down)]),
            Act::Click(b, held) => holding(held, vec![button(b, true), button(b, false)]),
            Act::Scroll(x, y) => self.scroll(x, y),
            Act::Zoom(more) => holding(ctrl, vec![mouse(MOUSEEVENTF_WHEEL, if more { 120 } else { -120 })]),
            Act::Key(name, held) => {
                if let Some((k, shift)) = named(&name) {
                    tap(k, Mods { shift: shift || held.shift, ..held });
                }
            }
            Act::Text(s) => text(&s),
            Act::Media(m) => tap(match m {
                Media::Play => VK_MEDIA_PLAY_PAUSE,
                Media::Next => VK_MEDIA_NEXT_TRACK,
                Media::Previous => VK_MEDIA_PREV_TRACK,
                Media::Mute => VK_VOLUME_MUTE,
                Media::Louder => VK_VOLUME_UP,
                Media::Quieter => VK_VOLUME_DOWN,
            }, Mods::default()),
            Act::Overview => tap(VK_TAB, win),
            Act::Desktop(right) => tap(if right { VK_RIGHT } else { VK_LEFT }, Mods { ctrl: true, ..win }),
            Act::Notifications => tap(VIRTUAL_KEY(b'N'.into()), win),
            Act::Search => tap(VIRTUAL_KEY(b'S'.into()), win),
            Act::NextWindow => {} // windows.rs does it
        }
    }
}
