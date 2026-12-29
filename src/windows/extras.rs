//! The icons at the right end of the taskbar and those behind its little arrow,
//! for the phone's own dock.
//!
//! Windows (11, since 22H2) keeps a list of every icon that ever was there, with
//! its picture. An icon is there now if the taskbar knows where it is. For a click
//! the arrow's flyout has to be open: only then it has a place of its own there.

use super::menus::Id;
use super::*;
use crate::menus::{Icon, Row};
use windows::core::{GUID, PCWSTR};
use windows::Win32::System::Registry::*;

const LIST: &str = r"Control Panel\NotifyIconSettings";

/// How Windows finds it.
#[derive(Clone, Debug, PartialEq)]
pub struct Spot {
    window: i64,
    number: u32,
    guid: Option<GUID>,
}

struct Known {
    key: String,
    exe: String,
    number: u32,
    guid: Option<GUID>,
    tip: String,
    png: Vec<u8>,
}

fn value(key: &HSTRING, name: PCWSTR, flags: REG_ROUTINE_FLAGS) -> Option<Vec<u8>> {
    unsafe {
        let mut n = 0u32;
        RegGetValueW(HKEY_CURRENT_USER, key, name, flags, None, None, Some(&mut n)).ok().ok()?;
        let mut out = vec![0u8; n as usize];
        RegGetValueW(HKEY_CURRENT_USER, key, name, flags, None, Some(out.as_mut_ptr().cast()), Some(&mut n)).ok().ok()?;
        out.truncate(n as usize);
        Some(out)
    }
}

fn words(key: &HSTRING, name: PCWSTR) -> Option<String> {
    let v = value(key, name, RRF_RT_REG_SZ)?;
    Some(wide(&v.chunks_exact(2).map(|c| u16::from_le_bytes([c[0], c[1]])).collect::<Vec<_>>()))
}

/// "{6D809377-...}\Some App\app.exe": the first part stands for a folder.
fn whole(path: String) -> String {
    let whole = || {
        let (folder, rest) = path.strip_prefix('{')?.split_once("}\\")?;
        unsafe {
            let dir = SHGetKnownFolderPath(&GUID::try_from(folder).ok()?, KF_FLAG_DEFAULT, None).ok()?;
            let s = dir.to_string().ok();
            CoTaskMemFree(Some(dir.0.cast()));
            Some(format!("{}\\{rest}", s?))
        }
    };
    whole().unwrap_or(path)
}

fn known() -> Vec<Known> {
    let mut out = vec![];
    unsafe {
        let mut list = HKEY::default();
        if RegOpenKeyExW(HKEY_CURRENT_USER, &HSTRING::from(LIST), None, KEY_READ, &mut list).is_err() {
            return out;
        }
        for i in 0..400 {
            let (mut name, mut n) = ([0u16; 256], 256u32);
            if RegEnumKeyExW(list, i, Some(PWSTR(name.as_mut_ptr())), &mut n, None, None, None, None).is_err() {
                break;
            }
            let name = String::from_utf16_lossy(&name[..n as usize]);
            let key = HSTRING::from(format!("{LIST}\\{name}"));
            let Some(exe) = words(&key, w!("ExecutablePath")) else { continue };
            let guid = words(&key, w!("IconGuid")).and_then(|g| GUID::try_from(g.trim_matches(['{', '}'])).ok());
            let number = value(&key, w!("UID"), RRF_RT_REG_DWORD).and_then(|v| Some(u32::from_le_bytes(v.try_into().ok()?)));
            if guid.is_none() && number.is_none() {
                continue;
            }
            out.push(Known {
                key: name, exe: whole(exe), guid, number: number.unwrap_or(0),
                tip: words(&key, w!("InitialTooltip")).unwrap_or_default(),
                png: value(&key, w!("IconSnapshot"), RRF_RT_REG_BINARY).filter(|p| p.starts_with(b"\x89PNG")).unwrap_or_default(),
            });
        }
        let _ = RegCloseKey(list);
    }
    // As Windows has them.
    let order = value(&HSTRING::from(LIST), w!("UIOrderList"), RRF_RT_REG_BINARY).unwrap_or_default();
    let order: Vec<String> = order.chunks_exact(8).map(|c| u64::from_le_bytes(c.try_into().unwrap()).to_string()).collect();
    out.sort_by_key(|k| order.iter().position(|o| *o == k.key).unwrap_or(usize::MAX));
    out
}

/// Where the taskbar has it. While the flyout is closed: where its arrow is.
pub fn place(s: &Spot) -> Option<RECT> {
    let id = NOTIFYICONIDENTIFIER {
        cbSize: size_of::<NOTIFYICONIDENTIFIER>() as u32,
        hWnd: window(s.window), uID: s.number, guidItem: s.guid.unwrap_or_default(),
    };
    unsafe { Shell_NotifyIconGetRect(&id) }.ok().filter(|r| r.right > r.left)
}

/// Every window, also those that are never seen, by the program they belong to.
fn owners() -> HashMap<String, Vec<HWND>> {
    unsafe extern "system" fn each(h: HWND, out: LPARAM) -> windows::core::BOOL {
        unsafe { (*(out.0 as *mut Vec<HWND>)).push(h) };
        true.into()
    }
    let mut all: Vec<HWND> = vec![];
    unsafe {
        let _ = EnumWindows(Some(each), LPARAM(&mut all as *mut _ as isize));
        let mut last = None;
        while let Ok(h) = FindWindowExW(Some(HWND_MESSAGE), last, None, None) {
            if h.is_invalid() || all.len() > 6000 {
                break;
            }
            all.push(h);
            last = Some(h);
        }
    }
    let mut exes: HashMap<u32, Option<String>> = HashMap::new();
    let mut out: HashMap<String, Vec<HWND>> = HashMap::new();
    for h in all {
        let mut pid = 0;
        unsafe { GetWindowThreadProcessId(h, Some(&mut pid)) };
        if let Some(exe) = exes.entry(pid).or_insert_with(|| program(pid).map(|p| p.to_lowercase())) {
            out.entry(exe.clone()).or_default().push(h);
        }
    }
    out
}

fn program(pid: u32) -> Option<String> {
    unsafe {
        let p = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid).ok()?;
        let (mut buf, mut len) = ([0u16; 1024], 1024u32);
        let ok = QueryFullProcessImageNameW(p, PROCESS_NAME_WIN32, PWSTR(buf.as_mut_ptr()), &mut len);
        let _ = CloseHandle(p);
        ok.ok()?;
        Some(String::from_utf16_lossy(&buf[..len as usize]))
    }
}

/// Those of the apps, from left to right.
pub fn apps() -> Vec<Icon<Id>> {
    // Where they were last time: asking all the windows takes a while.
    static LAST: Mutex<Vec<(String, Spot)>> = Mutex::new(vec![]);
    let start = Instant::now();
    let owners = owners();
    let since = start.elapsed();
    let mut last = std::mem::take(&mut *LAST.lock().unwrap());
    let mut asked = 0;
    let mut out: Vec<(Spot, Icon<Id>)> = vec![];
    for k in known() {
        let spot = |h: Option<&HWND>| Spot { window: h.map_or(0, |h| number(*h)), number: k.number, guid: k.guid };
        let found = if k.guid.is_some() {
            Some(spot(None)).filter(|s| place(s).is_some())
        } else {
            let own = owners.get(&k.exe.to_lowercase()).map_or(&[][..], |v| v);
            let was = last.iter().find(|l| l.0 == k.key).map(|l| l.1.clone()).filter(|s| own.contains(&window(s.window)) && place(s).is_some());
            was.or_else(|| own.iter().take(400).map(|h| spot(Some(h))).inspect(|_| asked += 1).find(|s| place(s).is_some()))
        };
        // The same one can be in the list twice.
        let Some(s) = found.filter(|s| !out.iter().any(|(o, _)| o == s)) else { continue };
        let name = k.tip.lines().next().unwrap_or("").trim().to_string();
        let name = if name.is_empty() { app_name(&k.exe) } else { name };
        let row = Row { id: Id::Icon(s.clone()), title: name.clone(), key: String::new(), tick: false, on: true, sub: false };
        out.push((s, Icon { app: k.key, name, program: k.exe, png: k.png, size: (24.0, 24.0), row }));
    }
    last = out.iter().map(|(s, i)| (i.app.clone(), s.clone())).collect();
    *LAST.lock().unwrap() = last;
    if start.elapsed() > Duration::from_millis(1500) {
        eprintln!("duohelper: {} icons by the clock took {:?}, {since:?} for the windows, {asked} asked", out.len(), start.elapsed());
    }
    out.into_iter().map(|(_, i)| i).collect()
}

/// A sign from Windows' own font: the network's, the clock's.
pub fn sign(c: u16) -> Vec<u8> {
    const SIDE: i32 = 48;
    let draw = || unsafe {
        let mut info = BITMAPINFO::default();
        info.bmiHeader = BITMAPINFOHEADER {
            biSize: size_of::<BITMAPINFOHEADER>() as u32, biWidth: SIDE, biHeight: -SIDE, biPlanes: 1, biBitCount: 32, ..Default::default()
        };
        let mut bits = std::ptr::null_mut();
        let bmp = CreateDIBSection(None, &info, DIB_RGB_COLORS, &mut bits, None, 0).ok()?;
        let dc = CreateCompatibleDC(None);
        let font = CreateFontW(-40, 0, 0, 0, 400, 0, 0, 0, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
            ANTIALIASED_QUALITY, 0, w!("Segoe Fluent Icons"));
        let was = (SelectObject(dc, bmp.into()), SelectObject(dc, font.into()));
        SetBkMode(dc, TRANSPARENT);
        SetTextColor(dc, COLORREF(0xffffff));
        let mut r = RECT { left: 0, top: 0, right: SIDE, bottom: SIDE };
        DrawTextW(dc, &mut [c], &mut r, DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOCLIP);
        let _ = GdiFlush();
        let ink = if tray::light() { 0x1c } else { 0xff };
        let px: Vec<u8> = std::slice::from_raw_parts(bits as *const u8, (SIDE * SIDE * 4) as usize)
            .chunks_exact(4).flat_map(|p| [ink, ink, ink, p[1]]).collect();
        SelectObject(dc, was.0);
        SelectObject(dc, was.1);
        let _ = (DeleteObject(font.into()), DeleteObject(bmp.into()), DeleteDC(dc));
        to_png(&px, SIDE as u32, SIDE as u32).ok()
    };
    draw().unwrap_or_default()
}

pub fn flyout() -> Option<HWND> {
    let h = unsafe { FindWindowW(w!("TopLevelWindowForOverflowXamlIsland"), None) }.ok()?;
    unsafe { IsWindowVisible(h) }.as_bool().then_some(h)
}

pub fn usable() -> bool {
    taskbar().is_some() && value(&HSTRING::from(LIST), w!("Version"), RRF_RT_ANY).is_some()
}
