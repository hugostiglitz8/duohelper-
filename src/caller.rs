//! Who is at the other end? Any program on this computer can connect to us, and
//! what we do for the phone (open apps, type, show windows) isn't for all of them.
//! The phone always comes out of RustDesk's tunnel, so only RustDesk is answered.
//!
//! RustDesk is known by where its program lies: a place that only an administrator
//! can write to. **Look at it again when RustDesk changes how it installs or who
//! runs it** (duo/docs/architecture.md).
//!
//! For tests that connect themselves: a file called `any-caller` beside our own
//! program. On Windows that too takes an administrator.

use std::net::{SocketAddrV4, TcpStream};
use std::path::{Path, PathBuf};

/// Whether to go on talking. If not, the log says who it was.
pub fn allowed(conn: &TcpStream) -> bool {
    // The tests in server.rs are the phone themselves.
    if cfg!(test) || everyone() {
        return true;
    }
    let who = match (conn.peer_addr(), conn.local_addr()) {
        (Ok(std::net::SocketAddr::V4(them)), Ok(std::net::SocketAddr::V4(us))) => system::find(them, us),
        _ => Who::Unknown("no address".into()),
    };
    let good = who.is_rustdesk();
    if !good {
        eprintln!("duohelper: not RustDesk, so not answered: {who:?}");
    }
    good
}

fn everyone() -> bool {
    std::env::current_exe().is_ok_and(|e| e.with_file_name("any-caller").exists())
}

#[derive(Debug, PartialEq)]
enum Who {
    /// The system itself, which can do everything without us.
    #[cfg_attr(windows, allow(dead_code))]
    Root,
    Program(PathBuf),
    Unknown(String),
}

impl Who {
    fn is_rustdesk(&self) -> bool {
        match self {
            Who::Root => true,
            Who::Program(p) => system::is_rustdesk(p),
            Who::Unknown(_) => false,
        }
    }
}

#[cfg(target_os = "linux")]
mod system {
    use super::*;
    use std::os::unix::fs::MetadataExt;

    pub fn find(them: SocketAddrV4, us: SocketAddrV4) -> Who {
        let table = std::fs::read_to_string("/proc/net/tcp").unwrap_or_default();
        let Some((uid, inode)) = line_of(&table, them, us) else {
            return Who::Unknown("gone already".into());
        };
        // RustDesk before anyone has signed in. Other users can't be looked into.
        if uid == 0 {
            return Who::Root;
        }
        match holder(inode) {
            Some(p) => Who::Program(p),
            None => Who::Unknown(format!("a program of user {uid}")),
        }
    }

    /// Whose socket it is, and its number.
    pub fn line_of(table: &str, them: SocketAddrV4, us: SocketAddrV4) -> Option<(u32, u64)> {
        // As the processor has it in memory.
        let hex = |a: SocketAddrV4| format!("{:08X}:{:04X}", u32::from_ne_bytes(a.ip().octets()), a.port());
        let (them, us) = (hex(them), hex(us));
        table.lines().find_map(|l| {
            let f: Vec<_> = l.split_whitespace().collect();
            if f.len() < 10 || f[1] != them || f[2] != us {
                return None;
            }
            Some((f[7].parse().ok()?, f[9].parse().ok()?))
        })
    }

    fn holder(inode: u64) -> Option<PathBuf> {
        let link = PathBuf::from(format!("socket:[{inode}]"));
        for p in std::fs::read_dir("/proc").ok()?.flatten() {
            if !p.file_name().to_string_lossy().starts_with(|c: char| c.is_ascii_digit()) {
                continue;
            }
            let Ok(open) = std::fs::read_dir(p.path().join("fd")) else { continue };
            if open.flatten().any(|f| std::fs::read_link(f.path()).is_ok_and(|l| l == link)) {
                return std::fs::read_link(p.path().join("exe")).ok();
            }
        }
        None
    }

    /// `rustdesk`, where only root can put it.
    pub fn is_rustdesk(exe: &Path) -> bool {
        // An update replaces it while the old one still runs.
        let path = exe.to_string_lossy();
        let exe = Path::new(path.strip_suffix(" (deleted)").unwrap_or(&path));
        exe.file_name().is_some_and(|n| n == "rustdesk") && exe.is_absolute() && exe.ancestors().all(only_roots)
    }

    pub fn only_roots(p: &Path) -> bool {
        // 0o022: others may write to it.
        std::fs::symlink_metadata(p).is_ok_and(|m| m.uid() == 0 && (m.mode() & 0o022 == 0 || m.is_symlink()))
    }
}

#[cfg(windows)]
mod system {
    use super::*;
    use crate::platform::program_of;
    use windows::Win32::NetworkManagement::IpHelper::{
        GetExtendedTcpTable, MIB_TCPTABLE_OWNER_PID, TCP_TABLE_OWNER_PID_CONNECTIONS,
    };
    use windows::core::{w, HSTRING};
    use windows::Win32::Networking::WinSock::AF_INET;
    use windows::Win32::System::Registry::{RegGetValueW, HKEY_LOCAL_MACHINE, RRF_RT_REG_SZ};

    pub fn find(them: SocketAddrV4, us: SocketAddrV4) -> Who {
        match owner(them, us) {
            Some(pid) => match program_of(pid) {
                Some(p) => Who::Program(p.into()),
                None => Who::Unknown(format!("process {pid}")),
            },
            None => Who::Unknown("gone already".into()),
        }
    }

    fn owner(them: SocketAddrV4, us: SocketAddrV4) -> Option<u32> {
        let mut size = 0u32;
        for _ in 0..5 {
            // u32: the table has to begin at a multiple of four.
            let mut buf = vec![0u32; size as usize / 4 + 64];
            size = buf.len() as u32 * 4;
            let table = buf.as_mut_ptr();
            let err = unsafe {
                let how = TCP_TABLE_OWNER_PID_CONNECTIONS;
                GetExtendedTcpTable(Some(table as _), &mut size, false, AF_INET.0 as u32, how, 0)
            };
            // More of them than a moment ago.
            if err == 122 {
                continue;
            }
            if err != 0 {
                return None;
            }
            let ip = |a: SocketAddrV4| u32::from_ne_bytes(a.ip().octets());
            let port = |a: SocketAddrV4| a.port().to_be() as u32;
            let rows = unsafe {
                let t = table as *const MIB_TCPTABLE_OWNER_PID;
                std::slice::from_raw_parts(std::ptr::addr_of!((*t).table) as *const _, (*t).dwNumEntries as usize)
            };
            return rows
                .iter()
                .find(|r: &&windows::Win32::NetworkManagement::IpHelper::MIB_TCPROW_OWNER_PID| {
                    (r.dwLocalAddr, r.dwLocalPort & 0xffff) == (ip(them), port(them))
                        && (r.dwRemoteAddr, r.dwRemotePort & 0xffff) == (ip(us), port(us))
                })
                .map(|r| r.dwOwningPid);
        }
        None
    }

    /// The program of the service "RustDesk": wherever it was installed, only an
    /// administrator could write that down.
    pub fn is_rustdesk(exe: &Path) -> bool {
        let service = service().as_deref().and_then(program_in);
        let usual = std::env::var("ProgramFiles").ok().map(|p| format!(r"{p}\RustDesk\rustdesk.exe"));
        [service, usual].into_iter().flatten().any(|p| same(&p, exe))
    }

    fn service() -> Option<String> {
        let key = HSTRING::from(r"SYSTEM\CurrentControlSet\Services\RustDesk");
        // Also REG_EXPAND_SZ, which is what a service has: it comes expanded.
        let kinds = RRF_RT_REG_SZ;
        let mut out = [0u16; 1024];
        let mut n = size_of_val(&out) as u32;
        let at = Some(out.as_mut_ptr().cast());
        unsafe { RegGetValueW(HKEY_LOCAL_MACHINE, &key, w!("ImagePath"), kinds, None, at, Some(&mut n)) }.ok().ok()?;
        let end = out.iter().position(|c| *c == 0)?;
        Some(String::from_utf16_lossy(&out[..end]))
    }

    fn same(a: &str, b: &Path) -> bool {
        a.eq_ignore_ascii_case(&b.to_string_lossy())
    }
}

/// `"C:\Program Files\RustDesk\RustDesk.exe" --service`: only the program.
#[cfg(any(windows, test))]
fn program_in(command: &str) -> Option<String> {
    let c = command.trim();
    if let Some(rest) = c.strip_prefix('"') {
        return rest.split('"').next().map(str::to_owned);
    }
    let end = c.to_ascii_lowercase().find(".exe")? + 4;
    Some(c[..end].to_owned())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn command_lines() {
        let p = Some(r"C:\Program Files\RustDesk\RustDesk.exe".to_owned());
        assert_eq!(program_in(r#""C:\Program Files\RustDesk\RustDesk.exe" --service"#), p);
        assert_eq!(program_in(r"C:\Program Files\RustDesk\RustDesk.exe --service"), p);
        assert_eq!(program_in("nothing"), None);
    }

    #[cfg(target_os = "linux")]
    #[test]
    fn finds_the_other_end() {
        let door = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let _them = TcpStream::connect(door.local_addr().unwrap()).unwrap();
        let (us, _) = door.accept().unwrap();
        let v4 = |a| match a {
            std::net::SocketAddr::V4(a) => a,
            _ => panic!(),
        };
        let (them, here) = (v4(us.peer_addr().unwrap()), v4(us.local_addr().unwrap()));
        let table = std::fs::read_to_string("/proc/net/tcp").unwrap();
        let (_, inode) = system::line_of(&table, them, here).unwrap();
        assert!(inode > 0);
        let who = system::find(them, here);
        let me = Who::Program(std::env::current_exe().unwrap());
        assert!(who == me || who == Who::Root, "{who:?}");
        assert!(!me.is_rustdesk());
    }

    #[cfg(target_os = "linux")]
    #[test]
    fn places() {
        assert!(system::only_roots(Path::new("/usr")));
        assert!(!system::only_roots(Path::new("/tmp")));
        // The right name isn't enough.
        let dir = std::env::temp_dir().join(format!("duo-caller-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("rustdesk"), "").unwrap();
        assert!(!system::is_rustdesk(&dir.join("rustdesk")));
        std::fs::remove_dir_all(&dir).unwrap();
        assert!(!system::is_rustdesk(Path::new("/usr/bin/env")));
    }
}
