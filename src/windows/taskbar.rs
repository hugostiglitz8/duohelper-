//! Reads the pins, and what Windows groups windows by, for taskbar.rs.

use super::*;
use crate::taskbar::{in_order, line, lists, Open, Pin};
use windows::Win32::Storage::Packaging::Appx::GetApplicationUserModelId;
use windows::Win32::System::Registry::{RegGetValueW, HKEY_CURRENT_USER, RRF_RT_REG_BINARY};
use windows::Win32::UI::Shell::Common::ITEMIDLIST;

#[derive(Default)]
pub struct Taskbar {
    /// The registry's value that `pins` is from.
    raw: Vec<u8>,
    pub pins: Vec<Pin>,
    /// The open apps, in the order they were opened.
    order: Vec<String>,
    /// By window: asking costs a little.
    models: HashMap<isize, String>,
}

fn favorites() -> Option<Vec<u8>> {
    let key = w!(r"Software\Microsoft\Windows\CurrentVersion\Explorer\Taskband");
    let read = |out: Option<*mut core::ffi::c_void>, n: &mut u32| unsafe {
        RegGetValueW(HKEY_CURRENT_USER, key, w!("Favorites"), RRF_RT_REG_BINARY, None, out, Some(n)).ok()
    };
    let mut n = 0;
    read(None, &mut n).ok()?;
    let mut data = vec![0u8; n as usize + 1024]; // it may grow meanwhile
    n = data.len() as u32;
    read(Some(data.as_mut_ptr().cast()), &mut n).ok()?;
    data.truncate(n as usize);
    Some(data)
}

fn take(s: windows::core::Result<PWSTR>) -> String {
    let Ok(s) = s else { return String::new() };
    let out = unsafe { s.to_string() }.unwrap_or_default();
    unsafe { CoTaskMemFree(Some(s.0.cast())) };
    out
}

/// `list` was looked through by `lists`.
fn pin(list: &[u8]) -> Option<Pin> {
    unsafe {
        let item: IShellItem2 = SHCreateItemFromIDList(list.as_ptr() as *const ITEMIDLIST).ok()?;
        let text = |key| take(item.GetString(key));
        let (path, model) = (take(item.GetDisplayName(SIGDN_FILESYSPATH)), text(&PKEY_AppUserModel_ID));
        let name = take(item.GetDisplayName(SIGDN_NORMALDISPLAY));
        let name = name.strip_suffix(".lnk").unwrap_or(&name).to_string();
        if name.is_empty() {
            return None;
        }
        if path.is_empty() {
            // A store app.
            let id = if model.is_empty() { take(item.GetDisplayName(SIGDN_PARENTRELATIVEPARSING)) } else { model.clone() };
            return (!id.is_empty()).then(|| Pin { id: format!("{STORE_APP}{id}"), name, model: id, ..Pin::default() });
        }
        let mut program = text(&PKEY_Link_TargetParsingPath);
        // Its shortcut leads to a folder.
        if model.eq_ignore_ascii_case("Microsoft.Windows.Explorer") {
            program = format!(r"{}\explorer.exe", std::env::var("WINDIR").unwrap_or(r"C:\Windows".into()));
        }
        Some(Pin { id: path, name, program, args: text(&PKEY_Link_Arguments), model })
    }
}

/// What the taskbar groups this window by, if it or its program says so.
fn model(h: HWND) -> String {
    unsafe {
        let own = SHGetPropertyStoreForWindow::<IPropertyStore>(h).and_then(|s| s.GetValue(&PKEY_AppUserModel_ID));
        if let Some(own) = own.ok().map(|v| v.to_string()).filter(|s| !s.is_empty()) {
            return own;
        }
        let mut pid = 0;
        GetWindowThreadProcessId(h, Some(&mut pid));
        let Ok(p) = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid) else { return String::new() };
        let mut buf = [0u16; 512];
        let mut len = buf.len() as u32;
        let packaged = GetApplicationUserModelId(p, &mut len, Some(PWSTR(buf.as_mut_ptr()))).is_ok();
        let _ = CloseHandle(p);
        if packaged { wide(&buf) } else { String::new() }
    }
}

/// When its program was started: that is about when its button came.
fn since(h: HWND) -> u64 {
    unsafe {
        let mut pid = 0;
        GetWindowThreadProcessId(h, Some(&mut pid));
        let Ok(p) = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid) else { return u64::MAX };
        let (mut made, mut a, mut b, mut c) = Default::default();
        let ok = GetProcessTimes(p, &mut made, &mut a, &mut b, &mut c).is_ok();
        let _ = CloseHandle(p);
        if ok { u64::from(made.dwHighDateTime) << 32 | u64::from(made.dwLowDateTime) } else { u64::MAX }
    }
}

impl Taskbar {
    /// None: the taskbar doesn't say. `open`: the open apps, each with a window.
    pub fn read(&mut self, open: Vec<(App, HWND)>) -> Option<Vec<App>> {
        let raw = favorites()?;
        if raw != self.raw {
            self.pins = lists(&raw).into_iter().filter_map(pin).collect();
            self.raw = raw;
        }
        self.models.retain(|&h, _| unsafe { IsWindow(Some(HWND(h as *mut _))) }.as_bool());
        let mut open: Vec<_> = open.into_iter().map(|(a, h)| {
            let model = self.models.entry(h.0 as isize).or_insert_with(|| model(h)).clone();
            (h, Open { id: a.id, name: a.name, model })
        }).collect();
        if self.order.is_empty() {
            open.sort_by_cached_key(|(h, _)| since(*h));
        }
        let open = in_order(&mut self.order, open.into_iter().map(|o| o.1).collect());
        Some(line(&self.pins, &open).into_iter().map(|(id, name)| App { id, name }).collect())
    }
}
