//! DuoHelper: DuoDisplay's sibling for Windows and Linux computers.
//! See README.md for what it does and server.rs for the protocol.
#![cfg_attr(windows, windows_subsystem = "windows")]

mod caller;
mod desk;
mod menus;
mod remote;
mod server;
mod share;
#[cfg(any(windows, test))]
mod taskbar;
#[cfg(any(windows, test))]
mod toolbar;
#[cfg(any(windows, test))]
mod touch;
#[cfg(any(windows, test))]
mod tray;
mod typing;
mod wake;

#[cfg(target_os = "linux")]
#[path = "linux.rs"]
mod platform;
#[cfg(windows)]
#[path = "windows.rs"]
mod platform;

use server::Host;

const USAGE: &str = "duohelper              run the helper
duohelper --check      show what works on this computer
duohelper --apps       list the open apps
duohelper --taskbar    list what is in the taskbar (Windows)
duohelper --library    list the installed apps
duohelper --focus      after 3 s, say whether a text field has the focus
duohelper --fit W H    phone-sized screen for 10 s, then put it back
duohelper --restore    put the normal screens back
duohelper --screens    list the monitors in use (Windows)
duohelper --version";

fn main() {
    platform::init();
    let args: Vec<String> = std::env::args().skip(1).collect();
    let code = match args.iter().map(String::as_str).collect::<Vec<_>>()[..] {
        [] => run(),
        ["--version"] => done(env!("CARGO_PKG_VERSION")),
        ["--check"] => {
            let mut h = platform::new();
            // The desktop's accessibility service needs a moment to answer.
            std::thread::sleep(std::time::Duration::from_millis(500));
            println!("features: {}", h.features().join(", "));
            done(&h.notes())
        }
        ["--apps"] => {
            let mut h = platform::new();
            let list = h.apps().unwrap_or_default();
            for a in &list.apps {
                let icon = h.icon(&a.id).map_or(0, |p| p.len());
                let front = if a.id == list.front { "*" } else { " " };
                println!("{front} {}  [{}]  icon {icon} bytes", a.name, a.id);
            }
            0
        }
        ["--taskbar"] => {
            let mut h = platform::new();
            h.apps();
            for a in h.taskbar().unwrap_or_default() {
                println!("{}  [{}]", a.name, a.id);
            }
            0
        }
        ["--library"] => {
            let mut h = platform::new();
            for a in h.library() {
                let icon = h.library_icon(&a.id).map_or(0, |p| p.len());
                println!("{}  [{}]  icon {icon} bytes", a.name, a.id);
            }
            0
        }
        ["--focus"] => {
            let mut h = platform::new();
            std::thread::sleep(std::time::Duration::from_secs(3));
            done(h.focus().as_str())
        }
        ["--fit", w, h] => match (w.parse(), h.parse()) {
            (Ok(w), Ok(h)) => fit_for_a_moment(w, h),
            _ => fail(USAGE),
        },
        ["--restore"] => {
            let mut host = platform::new();
            if let Some(f) = host.dock_note().filter(|f| f.exists()) {
                host.hide_dock(false);
                let _ = std::fs::remove_file(f);
            }
            match host.unfit() {
                Ok(()) => 0,
                Err(e) => fail(&e),
            }
        }
        #[cfg(windows)]
        ["--screens"] => match platform::screens() {
            Ok(s) => done(&s),
            Err(e) => fail(&e),
        },
        #[cfg(windows)]
        ["--add-screen", inf] => match platform::add_screen(inf) {
            Ok(()) => 0,
            Err(e) => fail(&e),
        },
        _ => fail(USAGE),
    };
    std::process::exit(code);
}

/// For good: whenever another user takes over the screen, let their helper have
/// the port and wait for our turn.
fn run() -> i32 {
    let mut said = false;
    loop {
        if platform::on_screen() {
            match server::run(platform::new, platform::on_screen) {
                Ok(()) => said = false,
                Err(e) if !said => {
                    eprintln!("duohelper: can't listen on 127.0.0.1:{}: {e}; retrying", server::PORT);
                    said = true;
                }
                Err(_) => {}
            }
        }
        std::thread::sleep(std::time::Duration::from_secs(2));
    }
}

fn fit_for_a_moment(w: u32, h: u32) -> i32 {
    let mut host = platform::new();
    match host.fit(w, h) {
        Ok((w, h)) => println!("screen is now {w}x{h}"),
        Err(e) => return fail(&e),
    }
    std::thread::sleep(std::time::Duration::from_secs(10));
    match host.unfit() {
        Ok(()) => done("normal screens are back"),
        Err(e) => fail(&e),
    }
}

fn done(s: &str) -> i32 {
    println!("{s}");
    0
}

fn fail(s: &str) -> i32 {
    eprintln!("{s}");
    1
}
