//! What is in the text fields, for typing.rs: through UI Automation, and the
//! clipboard to change something, since UI Automation can't change a part.

use super::remote::{tap, text};
use super::*;
use crate::remote::Mods;
use crate::typing::{Fields, Held, Key, Kind};
use windows::Win32::System::DataExchange::*;
use windows::Win32::System::Memory::*;
use windows::Win32::System::Ole::*;

pub struct WindowsFields {
    uia: IUIAutomation,
}

/// A control. Its number stays the same for as long as it is there.
#[derive(Clone)]
pub struct Control {
    pub el: IUIAutomationElement,
    id: Vec<i32>,
}

impl PartialEq for Control {
    fn eq(&self, o: &Self) -> bool {
        self.id == o.id
    }
}

/// Takes the list apart that COM gives. `T` has to be what is in there.
unsafe fn numbers<T: Copy>(list: *mut SAFEARRAY) -> Vec<T> {
    unsafe {
        if list.is_null() {
            return vec![];
        }
        let (n, mut data) = ((*list).rgsabound[0].cElements as usize, std::ptr::null_mut());
        let mut out = vec![];
        if SafeArrayAccessData(list, &mut data).is_ok() {
            out = std::slice::from_raw_parts(data as *const T, if data.is_null() { 0 } else { n }).to_vec();
            let _ = SafeArrayUnaccessData(list);
        }
        let _ = SafeArrayDestroy(list);
        out
    }
}

/// Windows ends a line in three ways. For the phone, and for counting, it is one.
fn lines(text: &str) -> String {
    text.replace("\r\n", "\n").replace('\r', "\n")
}

pub fn is_terminal(class: &str) -> bool {
    ["TermControl", "ConsoleWindowClass", "mintty", "PuTTY", "VirtualConsoleClass"].contains(&class)
}

impl WindowsFields {
    pub fn start() -> Option<WindowsFields> {
        let _ = unsafe { CoInitializeEx(None, COINIT_MULTITHREADED) };
        Some(WindowsFields { uia: automation()? })
    }

    pub fn control(&self, el: IUIAutomationElement) -> Option<Control> {
        let id = unsafe { numbers(el.GetRuntimeId().ok()?) };
        Some(Control { el, id })
    }

    /// Only one line fits in there. UI Automation has no word for it.
    fn one_line(&self, el: &IUIAutomationElement) -> bool {
        unsafe {
            if el.CurrentControlType().unwrap_or_default() != UIA_EditControlTypeId {
                return false;
            }
            // Browsers.
            let aria = el.CurrentAriaProperties().map(|s| s.to_string()).unwrap_or_default();
            if aria.contains("multiline=") {
                return !aria.contains("multiline=true");
            }
            let own = el.CurrentNativeWindowHandle().unwrap_or_default();
            if !own.is_invalid() && class_name(own).to_lowercase().contains("edit") {
                return GetWindowLongPtrW(own, GWL_STYLE) as u32 & ES_MULTILINE as u32 == 0;
            }
            let k = desk::scale(MonitorFromWindow(GetForegroundWindow(), MONITOR_DEFAULTTOPRIMARY));
            el.CurrentBoundingRectangle().is_ok_and(|r| f64::from(r.bottom - r.top) < 56.0 * k)
        }
    }

    fn pattern(&self, id: &Control) -> Option<IUIAutomationTextPattern> {
        unsafe { id.el.GetCurrentPatternAs(UIA_TextPatternId) }.ok()
    }

    fn value(&self, id: &Control) -> Option<String> {
        let v: IUIAutomationValuePattern = unsafe { id.el.GetCurrentPatternAs(UIA_ValuePatternId) }.ok()?;
        Some(unsafe { v.CurrentValue() }.ok()?.to_string())
    }

    fn count(&self, r: &IUIAutomationTextRange) -> Option<usize> {
        Some(lines(&unsafe { r.GetText(-1) }.ok()?.to_string()).chars().count())
    }

    /// From the start up to the letter `at`. What counts as a letter differs from
    /// app to app, so this looks where it is, and goes on from there.
    fn up_to(&self, all: &IUIAutomationTextRange, at: usize) -> Option<IUIAutomationTextRange> {
        unsafe {
            let r = all.Clone().ok()?;
            r.MoveEndpointByRange(TextPatternRangeEndpoint_End, all, TextPatternRangeEndpoint_Start).ok()?;
            for _ in 0..8 {
                let now = self.count(&r)?;
                if now == at {
                    return Some(r);
                }
                let by = at as i32 - now as i32;
                if r.MoveEndpointByUnit(TextPatternRangeEndpoint_End, TextUnit_Character, by).ok()? == 0 {
                    return None;
                }
            }
            None
        }
    }

    /// Where a letter is on the screen.
    fn letter(&self, id: &Control, at: usize) -> Option<[f64; 4]> {
        unsafe {
            let all = self.pattern(id)?.DocumentRange().ok()?;
            let (a, b) = (self.up_to(&all, at)?, self.up_to(&all, at + 1)?);
            b.MoveEndpointByRange(TextPatternRangeEndpoint_Start, &a, TextPatternRangeEndpoint_End).ok()?;
            let r: Vec<f64> = numbers(b.GetBoundingRectangles().ok()?);
            Some([*r.first()?, *r.get(1)?, *r.get(2)?, *r.get(3)?])
        }
    }

    /// Where Windows itself says it is. Old apps, and browsers too.
    fn system_caret() -> Option<[f64; 4]> {
        let mut i = GUITHREADINFO { cbSize: size_of::<GUITHREADINFO>() as u32, ..Default::default() };
        unsafe { GetGUIThreadInfo(0, &mut i) }.ok()?;
        let r = i.rcCaret;
        let mut p = POINT { x: r.left, y: r.top };
        if i.hwndCaret.is_invalid() || r.bottom - r.top < 3 || !unsafe { ClientToScreen(i.hwndCaret, &mut p) }.as_bool() {
            return None;
        }
        Some([p.x, p.y, r.right - r.left, r.bottom - r.top].map(f64::from))
    }
}

fn keys(held: Held) -> Mods {
    Mods { shift: held.shift, ctrl: held.ctrl, alt: held.alt, win: false }
}

impl Fields for WindowsFields {
    type Id = Control;

    fn locked(&mut self) -> bool {
        super::locked()
    }

    fn focused(&mut self) -> (Option<Control>, Kind) {
        let Ok(el) = (unsafe { self.uia.GetFocusedElement() }) else { return (None, Kind::default()) };
        let class = unsafe { el.CurrentClassName() }.map(|s| s.to_string()).unwrap_or_default();
        let terminal = is_terminal(&class);
        let secret = unsafe { el.CurrentIsPassword() }.is_ok_and(|b| b.as_bool());
        let text = terminal || takes_text(&el);
        let line = text && !terminal && (secret || self.one_line(&el));
        (self.control(el), Kind { text, line, secret, terminal })
    }

    fn place(&mut self) -> (String, String) {
        let h = unsafe { GetAncestor(GetForegroundWindow(), GA_ROOTOWNER) };
        (app_id(h).map(|a| app_name(&a)).unwrap_or_default(), number(h).to_string())
    }

    fn text(&mut self, id: &Control) -> Option<String> {
        // Asked first, because a browser takes the words that only stand in for a
        // text for the text.
        let value = self.value(id);
        if value.as_deref() == Some("") {
            return value;
        }
        let all = self.pattern(id).and_then(|p| unsafe { p.DocumentRange().ok()?.GetText(-1) }.ok());
        all.map(|t| t.to_string()).or(value).map(|t| lines(&t))
    }

    fn length(&mut self, id: &Control) -> Option<usize> {
        let n = self.text(id)?.chars().count();
        // Of a password some only say that there is one.
        let secret = unsafe { id.el.CurrentIsPassword() }.is_ok_and(|b| b.as_bool());
        (n > 0 || !secret).then_some(n)
    }

    fn selection(&mut self, id: &Control) -> Option<(usize, usize)> {
        unsafe {
            let p = self.pattern(id)?;
            let (all, now) = (p.DocumentRange().ok()?, p.GetSelection().ok()?);
            if now.Length().ok()? == 0 {
                return None;
            }
            let now = now.GetElement(0).ok()?;
            let to = |end| {
                let r = all.Clone().ok()?;
                r.MoveEndpointByRange(TextPatternRangeEndpoint_End, &now, end).ok()?;
                self.count(&r)
            };
            let from = to(TextPatternRangeEndpoint_Start)?;
            Some((from, to(TextPatternRangeEndpoint_End)?.max(from)))
        }
    }

    fn select(&mut self, id: &Control, from: usize, to: usize) -> bool {
        let r = || unsafe {
            let all = self.pattern(id)?.DocumentRange().ok()?;
            let (a, b) = (self.up_to(&all, from)?, self.up_to(&all, to)?);
            b.MoveEndpointByRange(TextPatternRangeEndpoint_Start, &a, TextPatternRangeEndpoint_End).ok()?;
            b.Select().ok()
        };
        r().is_some()
    }

    /// There is no way. By hand instead: selected, and pasted over.
    fn replace(&mut self, _: &Control, _: usize, _: usize, _: &str) -> bool {
        false
    }

    fn set(&mut self, id: &Control, text: &str) {
        unsafe {
            if let Ok(v) = id.el.GetCurrentPatternAs::<IUIAutomationValuePattern>(UIA_ValuePatternId) {
                let _ = v.SetValue(&windows::core::BSTR::from(text.replace('\n', "\r\n")));
            }
        }
    }

    fn refocus(&mut self, id: &Control) {
        let _ = unsafe { id.el.SetFocus() };
    }

    fn caret(&mut self, id: &Control) -> Option<[f64; 4]> {
        let r = Self::system_caret().or_else(|| {
            let at = self.selection(id)?.1;
            // At the end of the text: behind the last letter.
            self.letter(id, at).or_else(|| self.letter(id, at.checked_sub(1)?).map(|r| [r[0] + r[2], r[1], 0.0, r[3]]))
        })?;
        let s = desk::main_screen().1.rcMonitor;
        let part = |v: f64, of: i32| v / f64::from(of.max(1));
        let (w, h) = (s.right - s.left, s.bottom - s.top);
        let x = part(r[0] - f64::from(s.left), w);
        let y = part(r[1] - f64::from(s.top), h);
        ((0.0..=1.0).contains(&x) && (0.0..=1.0).contains(&y)).then(|| [x, y, part(1.0, w), part(r[3], h)])
    }

    fn press(&mut self, what: Key, held: Held) {
        let times = |k: VIRTUAL_KEY, n: i32| (0..n.unsigned_abs()).for_each(|_| tap(k, keys(held)));
        match what {
            Key::Enter => times(VK_RETURN, 1),
            Key::Delete => times(VK_DELETE, 1),
            Key::Backspace => times(VK_BACK, 1),
            Key::SelectAll => tap(VIRTUAL_KEY(b'A'.into()), Mods { ctrl: true, ..Mods::default() }),
            Key::Arrow(x, y) => {
                // With ⌘ a Mac goes to the end of the line, or of the text.
                let far = |v: i32| if v < 0 { VK_HOME } else { VK_END };
                if y != 0 && held.cmd {
                    tap(far(y), Mods { ctrl: true, ..keys(held) });
                } else if y != 0 {
                    times(if y < 0 { VK_UP } else { VK_DOWN }, y);
                }
                if x != 0 && held.cmd {
                    times(far(x), 1);
                } else if x != 0 {
                    times(if x < 0 { VK_LEFT } else { VK_RIGHT }, x);
                }
            }
        }
    }

    fn write(&mut self, what: &str) {
        text(what);
    }

    fn paste(&mut self, what: &str, terminal: bool) {
        if !clipboard::lend(what) {
            eprintln!("duohelper: another program keeps the clipboard");
            return;
        }
        // Not every terminal has Ctrl+V.
        if terminal {
            tap(VK_INSERT, Mods { shift: true, ..Mods::default() });
        } else {
            tap(VIRTUAL_KEY(b'V'.into()), Mods { ctrl: true, ..Mods::default() });
        }
    }
}

/// Ours for a moment. Then it gets back what it had, unless somebody copied
/// something meanwhile.
mod clipboard {
    use super::*;

    struct Kept {
        all: Vec<(u32, Vec<u8>)>,
        /// Windows counts the changes.
        since: u32,
    }

    static KEPT: Mutex<Option<Kept>> = Mutex::new(None);

    const TEXT: u32 = 13;
    /// More than this isn't kept: a film, say.
    const MOST: usize = 200 << 20;

    struct Ours;

    impl Ours {
        fn open() -> Option<Ours> {
            for _ in 0..20 {
                if unsafe { OpenClipboard(None) }.is_ok() {
                    return Some(Ours);
                }
                std::thread::sleep(Duration::from_millis(15));
            }
            None
        }

        fn read(&self) -> Vec<(u32, Vec<u8>)> {
            let (mut all, mut format, mut size) = (vec![], 0, 0);
            loop {
                format = unsafe { EnumClipboardFormats(format) };
                if format == 0 {
                    return all;
                }
                // Those that aren't memory: pictures, which Windows makes again from
                // the DIB beside them, and what only means something to its owner.
                if [2, 3, 9, 14].contains(&format) || (0x80..0xc000).contains(&format) {
                    continue;
                }
                unsafe {
                    let Ok(h) = GetClipboardData(format) else { continue };
                    let h = HGLOBAL(h.0);
                    let n = GlobalSize(h);
                    size += n;
                    let p = GlobalLock(h);
                    if n > 0 && size < MOST && !p.is_null() {
                        all.push((format, std::slice::from_raw_parts(p as *const u8, n).to_vec()));
                    }
                    let _ = GlobalUnlock(h);
                }
            }
        }

        fn write(&self, all: &[(u32, Vec<u8>)]) -> bool {
            unsafe {
                if EmptyClipboard().is_err() {
                    return false;
                }
                all.iter().all(|(format, data)| {
                    let Ok(h) = GlobalAlloc(GMEM_MOVEABLE, data.len()) else { return false };
                    let p = GlobalLock(h);
                    if p.is_null() {
                        return false;
                    }
                    std::ptr::copy_nonoverlapping(data.as_ptr(), p as *mut u8, data.len());
                    let _ = GlobalUnlock(h);
                    // Windows' from now on.
                    SetClipboardData(*format, Some(HANDLE(h.0))).is_ok()
                })
            }
        }
    }

    impl Drop for Ours {
        fn drop(&mut self) {
            let _ = unsafe { CloseClipboard() };
        }
    }

    fn count() -> u32 {
        unsafe { GetClipboardSequenceNumber() }
    }

    pub fn lend(text: &str) -> bool {
        let mut kept = KEPT.lock().unwrap();
        let Some(c) = Ours::open() else { return false };
        let all = match kept.take() {
            Some(k) if k.since == count() => k.all,
            _ => c.read(),
        };
        let wide: Vec<u8> = text.replace('\n', "\r\n").encode_utf16().chain([0]).flat_map(u16::to_le_bytes).collect();
        // Not for the clipboard's history (Windows+V), nor for other devices.
        let no = [w!("CanIncludeInClipboardHistory"), w!("CanUploadToCloudClipboard")];
        let no = no.map(|n| (unsafe { RegisterClipboardFormatW(n) }, vec![0u8; 4]));
        let ok = c.write(&[vec![(TEXT, wide)], no.to_vec()].concat());
        drop(c);
        let since = count();
        *kept = Some(Kept { all, since });
        std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(1500));
            let mut kept = KEPT.lock().unwrap();
            // A later one looks after it.
            if kept.as_ref().is_none_or(|k| k.since != since) {
                return;
            }
            let all = kept.take().map(|k| k.all).unwrap_or_default();
            if count() == since {
                if let Some(c) = Ours::open() {
                    c.write(&all);
                }
            }
        });
        ok
    }
}
