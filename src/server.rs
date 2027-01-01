//! The part that is the same everywhere: talking to the phone.
//!
//! Listens on 127.0.0.1 only, never on the network. The phone gets here through
//! RustDesk's own TCP tunnel, so it is encrypted and behind the RustDesk
//! password. Same protocol as DuoDisplay on the Mac (AppSwitcher.swift), plus
//! `hello`, `focus` and `fit`. One JSON object per line:
//!
//!   phone -> helper  {"duo":1}                      first line, and out of RustDesk (caller.rs), or we hang up;
//!                      "monitor":true  a computer, or a phone on a monitor: only its size counts
//!                      "remote":true   a phone without a picture: nothing is arranged for it
//!                      "device":{"id":..,"name":..},"takes":true  see OneDevice
//!                    {"cmd":"monitor","on":true}    plugged into a monitor, or no longer
//!                    {"cmd":"posture","open":true}  unfolded: windows; else apps fill the screen
//!                    {"cmd":"activate","id":".."}   bring an open app forward
//!                    {"cmd":"launcher"}             Start menu / app grid
//!                    {"cmd":"focus"}                asked after a tap
//!                    {"cmd":"library"}              every installed app
//!                    {"cmd":"icons","ids":[..]}     icons for the library, up to 8
//!                    {"cmd":"open","id":"<id>"}     an app from the library
//!                    {"cmd":"fit","w":1003,"h":1426}
//!                    {"cmd":"fill"}                 front window over the whole desktop, or back
//!                    {"cmd":"dock","peek":true}  the computer's own one shows until the pointer leaves it, hidden or not
//!                    {"cmd":"dock"[,"hidden":true]} ask or set: Dock or taskbar hides itself;
//!                                                   "while":true: only while this phone is there
//!                    {"cmd":"unfit"}                the normal screens again
//!                    {"cmd":"quit","id":".."}       close all windows of an app; it may ask first
//!                    {"cmd":"windows"[,"pictures":false]}  every window, then their pictures
//!                    {"cmd":"window","app":"..","n":12}  that one to the front
//!                    {"cmd":"close","n":12}         like its X; answered with "windows"
//!                    {"cmd":"new-window","app":".."}  starts the app once more
//!                    {"cmd":"front-shots"[,"only":[12],"side":1400]}  pictures of the front app's windows
//!                    {"cmd":"minimize"}             the front window; answered with "minimized"
//!                    {"cmd":"minimized"}            the minimized windows, and their pictures
//!                    {"cmd":"restore","n":12}       one of those comes back
//!                    {"cmd":"desktop"[,"show":true]}  all windows away, or back; "show": only away
//!                    {"cmd":"desktop-shot"}         a "shot" with the id "desktop"
//!                    {"cmd":"enter"}               it comes next: does it end the typing? So does "escape", see typing.rs
//!                    {"cmd":"arrows","x":-3,"y":0,"held":["shift"]}  the text cursor three to the left
//!                    {"cmd":"caret"}               where is it?
//!                    {"cmd":"text"}                what is in the text field; "again":3  the one read as number 3 changed
//!                    {"cmd":"text-put","id":3,"text":"..","at":5}  put it back; "enter":true  and press Enter
//!                    {"cmd":"move","begin":true}    the front window goes along with a finger, see desk.rs:
//!                      "at":[0.5,0.5]  the one there; "shrink":true  a full one gets smaller first;
//!                      "corner":"tl"  its size; "edge":true  the free edge of a snapped one
//!                    {"cmd":"move","x":10,"y":-5,"finger":[0.2,0.4]}  this far from where it began
//!                    {"cmd":"move","drop":true}     let go; "end":true: and done; "snap":true: the front one to a half;
//!                      "fill":12  this one beside the snapped one, "fillApp":".."  or this app's
//!                    {"cmd":"pan","x":-0.2,"y":0}  a window bigger than the screen: its corner to there, in parts of the screen
//!                    {"cmd":"context"}             a right click was just sent: what is in its menu? With "path": a menu in it,
//!                                                   with "path" and "title": choose that one; "close":true  never mind
//!                    {"cmd":"menu","path":[2]}     what is in the front app's menus, see menus.rs; "pid":1  in that app's
//!                    {"cmd":"press","pid":1,"path":[2,5],"title":"Save"}  choose that one
//!                    {"cmd":"input","k":"move","x":3,"y":-1}  the phone as a trackpad and keyboard, see remote.rs; "gesture" too
//!                    {"cmd":"touch","t":1234,"at":[[1,310,900]]}  the fingers on the phone, as real ones; see touch.rs
//!                    {"cmd":"mic","on":true}        the phone's microphone is the computer's input until "on":false;
//!                                                   "pcm":"<base64>"  what it hears: 24 kHz, mono, 16 bit
//!                    {"cmd":"pinned"}              what is in the taskbar; also told when that changes
//!                    {"cmd":"scrolls","x":0.5,"y":0.5}  what scrolls there, in parts of the screen, and how far is it?
//!                    {"cmd":"toolbar","watch":true}  where is the front window's toolbar? Told when that changes, see toolbar.rs
//!                    {"cmd":"toolbar"}             what is in it; with "id", "i" and "title": press that one
//!                    {"cmd":"extras"}              the icons by the clock, with their menus
//!                    {"cmd":"extra","app":"<id>","n":0}  click one; with "path" and "title": an item in its menu;
//!                                                   "right":true  a right click; "close":true  never mind the menu
//!                    {"cmd":"open-url","url":"https://..","n":1}  a link shared on the phone: in the browser
//!                    {"cmd":"file","id":"a1","name":"x.pdf","size":123}  a file shared there comes, see share.rs; then its
//!                          pieces {"cmd":"file","id":"a1","at":0,"data":"<base64>"}, or {"cmd":"file","id":"a1","stop":true}
//!                    {"cmd":"wake","macs":["02:00:5e:10:00:01"],"n":1}  wake another computer on this network, see wake.rs;
//!                          "macs" in `hello` are this one's own, for when it sleeps itself
//!   helper -> phone  {"type":"hello","features":["apps","library","fill","dock","dock-while","focus","fit","unfolded"]}
//!                    {"type":"taken","by":"iPhone"}  another device took over
//!                    {"type":"apps","front":"<id>","apps":[{"id":..,"name":..}]}
//!                    {"type":"icon","id":"<id>","png":"<base64>"}  once per app
//!                    {"type":"library","apps":[{"id":..,"name":..}]}
//!                    {"type":"library-icon","id":"<id>","png":"<base64>"}
//!                    {"type":"focus","state":"text"|"keep"|"none"}
//!                    {"type":"fill","ok":true,"full":true}   full: false = put back
//!                    {"type":"dock","hidden":true}  how it is now
//!                    {"type":"fit","ok":true,"w":..,"h":..}  the size we got
//!                    {"type":"windows","windows":[{"n":12,"app":"..","title":"..","min":false}]}  last used first
//!                    {"type":"window-shot","n":12,"w":900,"h":600,"jpg":".."}  also "minimized-shot"
//!                    {"type":"front-windows","app":"..","front":12,"free":false,"windows":[{"n":12,"title":".."}]}
//!                                                   when it changes; free: the front one isn't maximized
//!                    {"type":"desktop","shown":true}
//!                    {"type":"enter","done":true}   the keyboard can go; "escape" too
//!                    {"type":"caret","at":[..]}     in parts of the screen; no "at": can't tell
//!                    {"type":"text","ok":true,"id":3,"app":"Mail","text":"..","sel":[5,5]}  also "line", "enter", "secret", "blind"
//!                    {"type":"text-put","ok":false,"why":"moved"}
//!                    {"type":"context","ok":true,"path":[],"items":[{"i":5,"t":"Save","on":true,"key":"Ctrl+S"}]}
//!                                                   also "sub" (has its own menu), "mark" (a tick), "sep" (a line)
//!                    {"type":"menu","ok":true,"pid":1,"app":"Mail","path":[2],"items":[..]}
//!                    {"type":"pressed","ok":true}  whether the item was still there
//!                    {"type":"extras","ok":true,"items":[{"app":"<id>","n":0,"name":"..","png":"..","w":24,"h":24,"menu":[..]}]}
//!                                                   "menu" has "items" where one opens another
//!                    {"type":"extra","app":"<id>","n":0,"ok":true}  with "menu":[..]  if the click opened one
//!                    {"type":"look","dark":true}   how the taskbar is
//!                    {"type":"pinned","apps":[{"id":..,"name":..}]}  from left to right, open ones by their id in "apps"
//!                    {"type":"pinned-icon","id":"<id>","png":"<base64>"}  of one that isn't open
//!                    {"type":"scrolls","at":[..],"v":[0.2,0.5],"h":false,"sure":true}  how far it is and the part that
//!                          shows; false: nothing that way; null, or no "at": can't tell; "sure": nothing in it scrolls by itself
//!                    {"type":"toolbar-at","n":12,"at":[..],"read":true,"skip":[[..]],"count":9}  no "at": there is none
//!                    {"type":"toolbar","ok":true,"id":3,"items":[{"i":0,"t":"Back","k":"button","on":true,"at":[..]}]}
//!                    {"type":"toolbar-press","ok":true}
//!                    {"type":"locked","locked":true}  to a remote: the computer takes no keys now
//!                    {"type":"move","ok":true,"w":2004,"h":2852}  the screen "x" and "y" are for
//!                    {"type":"snap","to":"left"}    it goes there when let go
//!                    {"type":"snapped","n":12,"to":"left","rest":[0.5,0,0.5,1],"taken":false}  and it has
//!                    {"type":"front-frame","n":12,"at":[..],"clear":[[..]],"behind":true,"can":["close","min","full","resize"],"dock":"left","pair":true}
//!                                                   the front window, if it doesn't fill the screen; else n 0
//!                    {"type":"open-url","ok":true,"n":1}
//!                    {"type":"file","id":"a1","ok":true,"got":123}  at the end also "done":true, "name" in Downloads and
//!                          "opened" (false: only saved); not ok: "why"
//!
//! `hello` is sent again if the features change (for example after unlocking).

use crate::remote::{Act, Remote};
use crate::desk::{Desk, Mover, Room};
use base64::{engine::general_purpose::STANDARD as BASE64, Engine};
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{Shutdown, TcpListener, TcpStream};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{channel, Sender};
use std::sync::Arc;
use std::time::{Duration, Instant};

pub const PORT: u16 = 47653;
const MAX_LINE: u64 = 4096;
/// Once we know it is the phone: its text editor sends whole texts.
const MAX_TEXT: u64 = 2_000_000;
const MAX_CLIENTS: usize = 8;
const POLL: Duration = Duration::from_millis(500);
/// How often to look where the front window is.
const LOOK: Duration = Duration::from_millis(100);
/// How long the phone may be gone (app in the background, Wi-Fi to cellular)
/// before the normal screens come back.
const FIT_GRACE: Duration = Duration::from_secs(20);

#[derive(Clone, Debug, Default, PartialEq)]
pub struct App {
    pub id: String,
    pub name: String,
}

/// Open apps, most recently used first.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct AppList {
    pub front: String,
    pub apps: Vec<App>,
}

/// A window, by a number that stays the same while it is open.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Window {
    pub n: i64,
    pub app: String,
    pub title: String,
    pub minimized: bool,
}

/// The app in front.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Front {
    pub app: String,
    /// The window in use, 0 if that is a dialog.
    pub n: i64,
    /// It doesn't fill the screen.
    pub free: bool,
}

/// What to take pictures of.
pub enum Picture {
    /// These windows, the longer side at most this long.
    Windows(Vec<i64>, u32),
    Desktop,
}

/// Gets each picture as it is ready, on any thread: the window (0: the desktop),
/// width, height and the JPEG.
pub type OnPicture = Box<dyn Fn(i64, u32, u32, Vec<u8>) + Send>;

/// What the phone's keyboard should do after a tap.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Focus {
    /// A text field has the focus and the tap was in it: open the keyboard.
    Text,
    /// A text field has the focus but the tap was elsewhere, such as on Bold in
    /// a toolbar: leave the keyboard as it is.
    Keep,
    /// Nothing to type into: close the keyboard.
    None,
}

impl Focus {
    pub fn as_str(self) -> &'static str {
        match self {
            Focus::Text => "text",
            Focus::Keep => "keep",
            Focus::None => "none",
        }
    }
}

/// How the windows are to be while a phone looks at them.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Posture {
    /// One app at a time, over the whole screen.
    Folded,
    /// Windows, as the user puts them.
    Unfolded,
    /// Nobody there: everything as it was.
    Away,
}

/// One device at a time: the newest DuoDesk takes over, and the one before is
/// told so and ends its session itself. Same rules as DuoDisplay's OneDevice.swift:
/// "takes" says that someone just started this session; a link that only comes
/// back may not take over. Apps that don't say who they are don't count.
#[derive(Default)]
struct OneDevice {
    now: Option<String>,
    left_at: Option<Instant>,
}

impl OneDevice {
    const GRACE: Duration = Duration::from_secs(10);

    /// True: it is this one's turn, and everybody else's is over.
    fn came(&mut self, id: &str, takes: bool, at: Instant) -> bool {
        let other = self.now.as_deref().is_some_and(|n| n != id);
        if other && !takes && self.left_at.is_none_or(|t| at - t < Self::GRACE) {
            return false;
        }
        self.now = Some(id.into());
        self.left_at = None;
        true
    }

    /// It has no link left.
    fn left(&mut self, id: &str, at: Instant) {
        if self.now.as_deref() == Some(id) {
            self.left_at = Some(at);
        }
    }
}

#[derive(Clone)]
struct Device {
    id: String,
    name: String,
}

impl Device {
    fn read(v: &Value) -> Option<Self> {
        let id = v["id"].as_str().filter(|s| !s.is_empty() && s.chars().count() <= 64)?;
        let name: String =
            v["name"].as_str().unwrap_or_default().chars().filter(|c| !c.is_control()).take(60).collect();
        let name = if name.is_empty() { "Another device".into() } else { name };
        Some(Device { id: id.into(), name })
    }
}

/// What each operating system has to provide.
pub trait Host {
    fn features(&mut self) -> Vec<&'static str>;
    /// Plain words for `--check`.
    fn notes(&mut self) -> String;
    fn apps(&mut self) -> Option<AppList>;
    fn icon(&mut self, id: &str) -> Option<Vec<u8>>;
    /// What is in the taskbar, from left to right: the apps that are always there
    /// and the open ones. Asked right after `apps`.
    fn taskbar(&mut self) -> Option<Vec<App>> {
        None
    }
    fn activate(&mut self, id: &str);
    fn launcher(&mut self);
    /// Every app a person would start, in any order.
    fn library(&mut self) -> Vec<App>;
    fn library_icon(&mut self, id: &str) -> Option<Vec<u8>>;
    /// Start an app from the library, or bring it forward if it is open.
    fn open(&mut self, id: &str);
    /// Make the front window as big as the desktop, or put it back if it is.
    /// Returns whether it is big now; None if it can't be resized.
    fn fill(&mut self) -> Option<bool>;
    /// Does the Dock or taskbar hide itself? None if there isn't one.
    fn dock_hidden(&mut self) -> Option<bool>;
    fn hide_dock(&mut self, hide: bool);
    /// Puts the pointer where a hidden one comes, and it comes.
    fn peek_dock(&mut self) {}
    fn focus(&mut self) -> Focus;
    /// Called ahead of the first tap in an app. Browsers and apps made with one
    /// only start telling what has the focus some time after they are first asked.
    fn wake_front(&mut self);
    /// Whether a computer may set the screen's size too, not only a phone.
    fn fits_computers(&mut self) -> bool {
        true
    }
    /// Who is connected, by name. Told twice a second.
    fn devices(&mut self, _: Vec<String>) {}
    /// Told twice a second while a phone is there, and once when it has left.
    fn follow(&mut self, _: Posture) {}
    /// Every window, the one used last first. The rest down to `picture` is only
    /// asked for by phones that were offered "windows".
    fn windows(&mut self) -> Vec<Window> {
        vec![]
    }
    fn front(&mut self) -> Option<Front> {
        None
    }
    /// Is the taskbar dark? Asked twice a second.
    fn dark(&mut self) -> Option<bool> {
        None
    }
    /// To the front, also if it is minimized.
    fn show_window(&mut self, _: i64) {}
    fn close_window(&mut self, _: i64) {}
    fn minimize_front(&mut self) -> bool {
        false
    }
    fn new_window(&mut self, _app: &str) {}
    /// All windows out of the way, or back if they are; `only`: not back.
    /// Returns whether the desktop shows.
    fn desktop(&mut self, _only: bool) -> bool {
        false
    }
    /// On a new screen, one that can't get smaller stays where it was, also beside it.
    fn leaves_strays(&self) -> bool {
        false
    }
    /// For moving the windows about; also says how many pixels a point has.
    fn desk(&mut self) -> Option<(&mut dyn Desk, i32)> {
        None
    }
    /// One of the questions in typing.rs, or "watch" now and then. Doesn't wait
    /// for the answer.
    fn typing(&mut self, _ask: Value, _answer: crate::typing::OnAnswer) {}
    /// One of the questions in menus.rs, in the same way.
    fn menus(&mut self, _ask: Value, _answer: crate::typing::OnAnswer) {}
    /// One of the questions in toolbar.rs, in the same way.
    fn toolbar(&mut self, _ask: Value, _answer: crate::typing::OnAnswer) {}
    /// What scrolls at a place, in parts of the screen. Doesn't wait either.
    fn scrolls(&mut self, _x: f64, _y: f64, _answer: crate::typing::OnAnswer) {}
    /// The phone as a trackpad and keyboard.
    fn remote(&mut self, _act: crate::remote::Act) {}
    /// The fingers on it, as real ones: see touch.rs.
    fn touch(&mut self, _m: Value) {}
    /// Where files from the phone go.
    fn downloads(&mut self) -> Option<std::path::PathBuf> {
        None
    }
    /// A web address or a file from share.rs, in the app that is meant for it.
    fn open_shared(&mut self, _what: &str) -> bool {
        false
    }
    /// The phone's microphone is the computer's input, or no longer.
    fn microphone(&mut self, _on: bool) {}
    /// What it hears: 24 kHz, mono, 16 bit.
    fn hear(&mut self, _pcm: &[u8]) {}
    /// It is locked, and takes nothing from a phone now.
    fn locked(&mut self) -> bool {
        false
    }
    /// Doesn't wait for them.
    fn picture(&mut self, _: Picture, _: OnPicture) {}
    /// Ten times a second while a phone has it hidden.
    fn dock_stays_away(&mut self) {}
    /// Where to write down that the taskbar has to come back, if we are killed.
    fn dock_note(&self) -> Option<std::path::PathBuf> {
        None
    }
    /// Make the screen this size, in points; returns the pixels it really got.
    fn fit(&mut self, w: u32, h: u32) -> Result<(u32, u32), String>;
    /// Put the normal screens back. Harmless when they already are.
    fn unfit(&mut self) -> Result<(), String>;
}

enum Event {
    /// With its first line, which says who it is.
    Open(u64, TcpStream, Value),
    Line(u64, Value),
    Closed(u64),
    /// Something for this client that took a while.
    Ready(u64, Value),
}

struct Client {
    conn: TcpStream,
    features: Vec<&'static str>,
    apps: Option<AppList>,
    front: Value,
    frame: Value,
    icons: HashSet<String>,
    taskbar: Option<Vec<App>>,
    /// Wants to know where the toolbar is, and what it was told last.
    toolbar: Option<Value>,
    device: Option<Device>,
    /// Only a trackpad and keys, see remote.rs: nothing is arranged for it.
    remote: bool,
    keys: Remote,
    /// The mouse buttons it holds down.
    holds: HashSet<u8>,
    /// It has fingers on the screen.
    touches: bool,
    locked: Option<bool>,
    monitor: bool,
    /// Another device took over: whatever it still says doesn't count.
    taken: bool,
    /// None: it hasn't said yet, or is too old to.
    unfolded: Option<bool>,
    dark: Option<bool>,
    /// A file that is on its way from it.
    taking: Option<crate::share::Taking>,
}

impl Client {
    fn is_phone(&self) -> bool {
        !self.remote && !self.monitor && !self.taken
    }

    fn send(&mut self, v: Value) {
        // A dead connection is noticed, and cleaned up, by its reader.
        if self.conn.write_all(format!("{v}\n").as_bytes()).is_err() {
            let _ = self.conn.shutdown(Shutdown::Both);
        }
    }
}

struct Server<H> {
    host: H,
    /// Whose microphone it is.
    mic: Option<u64>,
    events: Sender<Event>,
    clients: HashMap<u64, Client>,
    icons: HashMap<String, Option<String>>,
    /// Ids of the last library we sent: the only ones a phone may open.
    library: HashSet<String>,
    /// The same, from the taskbar.
    pins: HashSet<String>,
    /// The app in front, and how many ticks it has been there.
    front: (String, u32),
    /// The connection whose phone the screen is fitted to.
    fitted_for: Option<u64>,
    /// When the screen got its size, and how often we have looked since whether
    /// the window in front is on it: see `Rect::within`.
    sized: Option<(Instant, usize)>,
    restore_at: Option<Instant>,
    turn: OneDevice,
    posture: Posture,
    /// When the last phone went. It may only have a hiccup.
    left_at: Option<Instant>,
    /// We hid the taskbar for the phone, and it wasn't hidden before.
    dock_back: bool,
    mover: Mover,
    /// The windows, from before the screen gets another size.
    before: Option<(Room, Instant, usize)>,
}

/// Serves phones while `keep_going`. `make` runs on the thread that then owns
/// the host.
pub fn run<H: Host>(make: impl FnOnce() -> H, keep_going: impl Fn() -> bool) -> std::io::Result<()> {
    run_on(TcpListener::bind(("127.0.0.1", PORT))?, make, keep_going)
}

fn run_on<H: Host>(
    listener: TcpListener,
    make: impl FnOnce() -> H,
    keep_going: impl Fn() -> bool,
) -> std::io::Result<()> {
    let (tx, rx) = channel();
    let address = listener.local_addr()?;
    let stop = Arc::new(AtomicBool::new(false));
    let stopping = stop.clone();
    let events = tx.clone();
    let accepting = std::thread::spawn(move || {
        for (id, conn) in listener.incoming().flatten().enumerate() {
            if stopping.load(Ordering::SeqCst) {
                return;
            }
            let tx = tx.clone();
            std::thread::spawn(move || read_client(id as u64, conn, tx));
        }
    });

    let mut s = Server {
        mic: None,
        host: make(),
        events,
        clients: HashMap::new(),
        icons: HashMap::new(),
        library: HashSet::new(),
        pins: HashSet::new(),
        front: Default::default(),
        fitted_for: None,
        sized: None,
        restore_at: None,
        turn: OneDevice::default(),
        posture: Posture::Away,
        left_at: None,
        dock_back: false,
        mover: Mover::default(),
        before: None,
    };
    s.dock_back = s.host.dock_note().is_some_and(|f| f.exists());
    s.dock_as_before();
    // A helper that was killed mid-session may have left the phone's screen on.
    if let Err(e) = s.host.unfit() {
        eprintln!("duohelper: {e}");
    }
    let mut next_poll = Instant::now() + POLL;
    let mut next_look = Instant::now();
    while keep_going() {
        let next = if s.looks() { next_poll.min(next_look) } else { next_poll };
        match rx.recv_timeout(next.saturating_duration_since(Instant::now())) {
            Ok(e) => s.handle(e),
            Err(_) if Instant::now() >= next_poll => {
                s.tick();
                next_poll = Instant::now() + POLL;
            }
            Err(_) => {}
        }
        // Not only when nothing comes: a finger that moves sends a lot.
        if s.looks() && Instant::now() >= next_look {
            s.look();
            next_look = Instant::now() + LOOK;
        }
    }
    for c in s.clients.values() {
        let _ = c.conn.shutdown(Shutdown::Both);
    }
    // Another user is at the screen now, or will be.
    if s.host.unfit().is_err() {
        eprintln!("duohelper: the screens go back when we start again");
    }
    s.host.follow(Posture::Away);
    s.dock_as_before();
    // Wake the listener, so that it lets go of the port.
    stop.store(true, Ordering::SeqCst);
    let _ = TcpStream::connect(address);
    let _ = accepting.join();
    Ok(())
}

fn read_client(id: u64, conn: TcpStream, tx: Sender<Event>) {
    let _ = conn.set_nodelay(true);
    let _ = conn.set_read_timeout(Some(Duration::from_secs(10)));
    let Ok(out) = conn.try_clone() else { return };
    // On Windows a clone has timeouts of its own, so set each on the one that uses it.
    let _ = out.set_write_timeout(Some(Duration::from_secs(3)));
    let mut lines = BufReader::new(conn);
    // Anything else is not our app, e.g. a web page poking at the port.
    let Some(first) = read_json(&mut lines, MAX_LINE).filter(|v| v["duo"] == 1) else {
        let _ = out.shutdown(Shutdown::Both);
        return;
    };
    if !crate::caller::allowed(&out) {
        let _ = out.shutdown(Shutdown::Both);
        return;
    }
    let _ = lines.get_ref().set_read_timeout(None);
    if tx.send(Event::Open(id, out, first)).is_err() {
        return;
    }
    while let Some(v) = read_json(&mut lines, MAX_TEXT) {
        if tx.send(Event::Line(id, v)).is_err() {
            return;
        }
    }
    let _ = lines.get_ref().shutdown(Shutdown::Both);
    let _ = tx.send(Event::Closed(id));
}

fn read_json(r: &mut impl BufRead, most: u64) -> Option<Value> {
    let mut line = Vec::new();
    r.by_ref().take(most).read_until(b'\n', &mut line).ok()?;
    if line.last() != Some(&b'\n') {
        return None; // closed, or too long
    }
    serde_json::from_slice(&line).ok()
}

fn as_json(apps: &[App]) -> Vec<Value> {
    apps.iter().map(|a| json!({"id": a.id, "name": a.name})).collect()
}

impl<H: Host> Server<H> {
    fn handle(&mut self, e: Event) {
        match e {
            Event::Open(_, conn, _) if self.clients.len() >= MAX_CLIENTS => {
                let _ = conn.shutdown(Shutdown::Both);
            }
            Event::Open(id, conn, hello) => {
                let mut c = Client {
                    conn,
                    features: vec![],
                    apps: None,
                    front: Value::Null,
                    frame: Value::Null,
                    icons: HashSet::new(),
                    taskbar: None,
                    toolbar: None,
                    device: Device::read(&hello["device"]),
                    remote: hello["remote"] == true,
                    keys: Remote::default(),
                    holds: HashSet::new(),
                    touches: false,
                    locked: None,
                    monitor: hello["monitor"] == true,
                    taken: false,
                    unfolded: None, dark: None, taking: None,
                };
                self.takes_turn(&mut c, hello["takes"] == true);
                self.clients.insert(id, c);
                self.front = Default::default();
                self.tick();
            }
            Event::Line(id, v) => self.command(id, &v),
            Event::Ready(id, v) => {
                let Some(c) = self.clients.get_mut(&id) else { return };
                if v["type"] == "toolbar-at" {
                    // It is asked for all the time.
                    if c.toolbar.as_ref().is_none_or(|t| *t == v) {
                        return;
                    }
                    c.toolbar = Some(v.clone());
                }
                c.send(v);
            }
            Event::Closed(id) => {
                let gone = self.clients.remove(&id);
                if self.clients.is_empty() {
                    // Nor a menu stay open that only the phone showed.
                    self.host.menus(json!({"cmd": "extra", "close": true}), Box::new(|_| {}));
                }
                // Nothing it pressed may stay so.
                for b in gone.iter().flat_map(|c| &c.holds) {
                    self.host.remote(Act::Button(*b, false));
                }
                if gone.as_ref().is_some_and(|c| c.touches) {
                    self.host.touch(json!({"off": true}));
                }
                if let Some(d) = gone.filter(|c| !c.taken).and_then(|c| c.device) {
                    let more = |c: &Client| !c.taken && c.device.as_ref().is_some_and(|o| o.id == d.id);
                    if !self.clients.values().any(more) {
                        self.turn.left(&d.id, Instant::now());
                    }
                }
                if self.fitted_for == Some(id) {
                    self.fitted_for = None;
                    self.restore_at = Some(Instant::now() + FIT_GRACE);
                }
            }
        }
    }

    /// Whose turn is it? Tells the ones whose turn is over.
    fn takes_turn(&mut self, c: &mut Client, takes: bool) {
        let Some(d) = c.device.clone() else { return };
        if self.turn.came(&d.id, takes, Instant::now()) {
            for o in self.clients.values_mut().filter(|o| !o.taken) {
                if o.device.as_ref().is_some_and(|x| x.id != d.id) {
                    o.taken = true;
                    o.send(json!({"type": "taken", "by": d.name}));
                }
            }
        } else {
            let now = self.turn.now.clone();
            let by = self.clients.values().filter_map(|o| o.device.as_ref()).find(|o| Some(&o.id) == now.as_ref());
            c.taken = true;
            c.send(json!({"type": "taken", "by": by.map_or("Another device", |o| &o.name)}));
        }
    }

    /// The list first, so that a picture always has its window.
    fn send_windows(&mut self, id: u64, pictures: bool) {
        let all = self.host.windows();
        let list: Vec<_> =
            all.iter().map(|w| json!({"n": w.n, "app": w.app, "title": w.title, "min": w.minimized})).collect();
        self.send(id, json!({"type": "windows", "windows": list}));
        if pictures {
            self.pictures(id, "window-shot", all.iter().filter(|w| !w.minimized).map(|w| w.n).collect(), 900);
        }
    }

    fn send_minimized(&mut self, id: u64) {
        let all: Vec<_> = self.host.windows().into_iter().filter(|w| w.minimized).collect();
        let list: Vec<_> = all.iter().map(|w| json!({"n": w.n, "app": w.app, "title": w.title})).collect();
        self.send(id, json!({"type": "minimized", "windows": list}));
        self.pictures(id, "minimized-shot", all.iter().map(|w| w.n).collect(), 420);
    }

    fn pictures(&mut self, id: u64, kind: &'static str, windows: Vec<i64>, side: u32) {
        let out = self.events.clone();
        let each = move |n: i64, w: u32, h: u32, jpg: Vec<u8>| {
            let _ = out.send(Event::Ready(id, json!({"type": kind, "n": n, "w": w, "h": h, "jpg": BASE64.encode(jpg)})));
        };
        self.host.picture(Picture::Windows(windows, side), Box::new(each));
    }

    fn looks(&self) -> bool {
        self.clients.values().any(|c| c.is_phone() && c.features.contains(&"frame"))
    }

    /// Ten times a second: where the front window is, and what still has to move.
    fn look(&mut self) {
        if self.dock_back {
            self.host.dock_stays_away();
        }
        let windows = self.host.windows();
        let front = self.host.front().unwrap_or_default().n;
        let strays = self.host.leaves_strays();
        let Some((desk, k)) = self.host.desk() else { return };
        self.mover.tick(desk, &windows);
        let Some(room) = desk.room() else { return };
        // The desktop takes a moment to follow the screen, and some apps longer.
        const STEPS: [u64; 4] = [600, 1000, 1600, 2500];
        if let Some((was, since, step)) = &mut self.before {
            if since.elapsed() < Duration::from_millis(STEPS[*step]) {
                if *step == 0 {
                    return;
                }
            } else {
                if *step == 0 {
                    self.mover.turned(desk, was);
                } else {
                    self.mover.again(desk);
                }
                *step += 1;
                if *step == STEPS.len() {
                    self.before = None;
                }
            }
        }
        // The phone asks for a screen as big as a window that can't get smaller
        // (duo_stretch.dart), and the desktop leaves that where it was.
        if let Some((since, looks)) = self.sized.as_mut().filter(|(t, i)| t.elapsed() >= Duration::from_millis(STEPS[*i])) {
            *looks += 1;
            self.sized = Some((*since, *looks)).filter(|(_, i)| *i < STEPS.len());
            if let Some(w) = room.windows.iter().find(|w| strays && w.n == front && w.moves && !w.sizes && !w.full) {
                let to = w.rect.within(room.area);
                if to != w.rect {
                    desk.place(w.n, to);
                }
            }
        }
        let frame = self.mover.frame(&room, front, k);
        for c in self.clients.values_mut().filter(|c| c.is_phone() && c.frame != frame) {
            c.send(frame.clone());
            c.frame = frame.clone();
        }
    }

    fn send(&mut self, id: u64, v: Value) {
        if let Some(c) = self.clients.get_mut(&id) {
            c.send(v);
        }
    }

    fn dock_as_before(&mut self) {
        if !self.dock_back {
            return;
        }
        self.host.hide_dock(false);
        // GNOME can't while the computer is locked: again at the next tick.
        if self.host.dock_hidden() != Some(false) {
            return;
        }
        self.dock_back = false;
        if let Some(f) = self.host.dock_note() {
            let _ = std::fs::remove_file(f);
        }
    }

    fn look_at_toolbar(&mut self) {
        let want: Vec<u64> = self.clients.iter().filter(|(_, c)| !c.taken && c.toolbar.is_some()).map(|c| *c.0).collect();
        if want.is_empty() {
            return;
        }
        let tx = self.events.clone();
        self.host.toolbar(json!({"cmd": "look"}), Box::new(move |m| {
            for id in want.iter().filter(|_| !m.is_null()) {
                let _ = tx.send(Event::Ready(*id, m.clone()));
            }
        }));
    }

    fn command(&mut self, id: u64, v: &Value) {
        let Some(c) = self.clients.get_mut(&id).filter(|c| !c.taken) else { return };
        let monitor = c.monitor;
        match v["cmd"].as_str() {
            Some("posture") => {
                c.unfolded = v["open"].as_bool();
                return self.follow();
            }
            Some("input" | "gesture") => {
                for act in c.keys.read(v) {
                    match act {
                        Act::Button(b, true) => c.holds.insert(b),
                        // Another one's click is no end to a drag.
                        Act::Button(b, false) if !c.holds.remove(&b) => continue,
                        _ => true,
                    };
                    self.host.remote(act);
                }
                return;
            }
            Some("touch") => {
                if let Some(at) = v["at"].as_array() {
                    c.touches = !at.is_empty();
                }
                c.touches &= v["off"] != true;
                return self.host.touch(v.clone());
            }
            Some("mic") => {
                match v["on"].as_bool() {
                    Some(true) if self.mic != Some(id) => {
                        self.mic = Some(id);
                        self.host.microphone(true);
                    }
                    Some(false) if self.mic == Some(id) => {
                        self.mic = None;
                        self.host.microphone(false);
                    }
                    _ => {}
                }
                if let Some(pcm) = v["pcm"].as_str().filter(|_| self.mic == Some(id)).and_then(|s| BASE64.decode(s).ok()) {
                    self.host.hear(&pcm);
                }
                return;
            }
            Some("pinned") => {
                c.taskbar = None; // all of it again
                return self.tick();
            }
            Some("toolbar") if v["closed"].is_string() => return,
            Some("toolbar") if v["watch"].is_boolean() => {
                c.toolbar = (v["watch"] == true).then_some(Value::Null);
                return self.look_at_toolbar();
            }
            Some("monitor") => {
                c.monitor = v["on"] == true;
                return self.tick();
            }
            _ => {}
        }
        let reply = match v["cmd"].as_str() {
            Some("activate") => {
                // Only apps that are open right now.
                let want = v["id"].as_str().unwrap_or_default();
                let open = self.host.apps().unwrap_or_default().apps;
                if open.iter().any(|a| a.id == want) {
                    self.host.activate(want);
                }
                None
            }
            Some("launcher") => {
                self.host.launcher();
                None
            }
            Some("library") => {
                let apps = self.host.library();
                self.library = apps.iter().map(|a| a.id.clone()).collect();
                Some(json!({"type": "library", "apps": as_json(&apps)}))
            }
            Some("icons") => {
                let ids = v["ids"].as_array().into_iter().flatten().filter_map(Value::as_str);
                for app in ids.filter(|i| self.library.contains(*i)) {
                    let Some(png) = self.host.library_icon(app) else { continue };
                    if let Some(c) = self.clients.get_mut(&id) {
                        c.send(json!({"type": "library-icon", "id": app, "png": BASE64.encode(png)}));
                    }
                }
                None
            }
            Some("open") => {
                let want = v["id"].as_str().unwrap_or_default();
                if self.library.contains(want) || self.pins.contains(want) {
                    self.host.open(want);
                }
                None
            }
            Some("open-url") => {
                let url = v["url"].as_str().filter(|u| crate::share::web_address(u));
                let ok = url.is_some_and(|u| self.host.open_shared(u));
                Some(json!({"type": "open-url", "ok": ok, "n": v["n"]}))
            }
            Some("wake") => Some(json!({"type": "wake", "ok": crate::wake::wake(v), "n": v["n"]})),
            Some("file") => {
                // Only asked for as it begins, not for every piece.
                let folder = v["data"].is_null().then(|| self.host.downloads()).flatten();
                let Some(c) = self.clients.get_mut(&id) else { return };
                let (mut m, saved) = crate::share::file(&mut c.taking, folder, v);
                if let Some(path) = saved {
                    let path = path.to_string_lossy();
                    m["opened"] = json!(!crate::share::only_saved(&path) && self.host.open_shared(&path));
                }
                Some(m)
            }
            Some("fill") => {
                let full = self.host.fill();
                Some(json!({"type": "fill", "ok": full.is_some(), "full": full == Some(true)}))
            }
            Some("dock") => {
                if let Some(hide) = v["hidden"].as_bool() {
                    if !(hide && v["while"] == true) {
                        self.dock_as_before(); // the user's own choice from here on
                    } else if !self.dock_back && self.host.dock_hidden() == Some(false) {
                        self.dock_back = true;
                        if let Some(f) = self.host.dock_note() {
                            let _ = std::fs::write(f, "");
                        }
                    }
                    self.host.hide_dock(hide);
                }
                if v["peek"] == true {
                    self.host.peek_dock();
                }
                self.host.dock_hidden().map(|h| json!({"type": "dock", "hidden": h}))
            }
            Some("quit") => {
                let app = v["id"].as_str().unwrap_or_default();
                for w in self.host.windows().into_iter().filter(|w| w.app == app) {
                    self.host.close_window(w.n);
                }
                None
            }
            Some("windows") => {
                self.send_windows(id, v["pictures"] != false);
                None
            }
            Some(cmd @ ("window" | "restore")) => {
                let n = v["n"].as_i64().unwrap_or_default();
                if self.host.windows().iter().any(|w| w.n == n) {
                    self.host.show_window(n);
                    if cmd == "restore" {
                        self.send_minimized(id);
                    }
                }
                None
            }
            Some("move") => {
                if v["snap"] == true {
                    if let Some(c) = self.clients.get_mut(&id) {
                        c.unfolded = Some(true);
                    }
                    self.follow();
                }
                if let Some(app) = v["fillApp"].as_str() {
                    let open = self.host.windows().into_iter().filter(|w| w.app == app).count();
                    self.mover.fill_app(app);
                    match open {
                        0 if self.library.contains(app) => self.host.open(app),
                        // Its only one may be the snapped one.
                        1 => self.host.new_window(app),
                        _ => {}
                    }
                    return;
                }
                let Some((desk, k)) = self.host.desk() else { return };
                for m in self.mover.handle(desk, v, k) {
                    self.send(id, m);
                }
                None
            }
            Some("pan") => {
                let front = self.host.front().unwrap_or_default().n;
                let (Some(x), Some(y)) = (v["x"].as_f64(), v["y"].as_f64()) else { return };
                if let Some((desk, _)) = self.host.desk() {
                    self.mover.pan(desk, front, x, y);
                }
                None
            }
            Some("close") => {
                let front = |s: &mut Self| s.host.front().unwrap_or_default().n;
                let n = v["n"].as_i64().unwrap_or_else(|| front(self));
                let there = |s: &mut Self| s.host.windows().iter().any(|w| w.n == n);
                if there(self) {
                    self.host.close_window(n);
                    // One with unsaved work asks, and stays.
                    for _ in 0..14 {
                        std::thread::sleep(Duration::from_millis(70));
                        if !there(self) {
                            break;
                        }
                    }
                }
                self.send_windows(id, false);
                None
            }
            Some("new-window") => {
                let app = v["app"].as_str().unwrap_or_default();
                if self.host.windows().iter().any(|w| w.app == app) {
                    self.host.new_window(app);
                }
                None
            }
            Some("front-shots") => {
                let side = v["side"].as_u64().unwrap_or(900).clamp(100, 2000) as u32;
                let only: Option<Vec<_>> = v["only"].as_array().map(|a| a.iter().filter_map(Value::as_i64).collect());
                let app = self.host.front().unwrap_or_default().app;
                let wanted = self.host.windows().into_iter().filter(|w| {
                    !w.minimized && only.as_ref().map_or(w.app == app, |o| o.contains(&w.n))
                });
                let wanted = wanted.map(|w| w.n).collect();
                self.pictures(id, "window-shot", wanted, side);
                None
            }
            Some("minimize") => {
                if self.host.minimize_front() {
                    std::thread::sleep(Duration::from_millis(100)); // it is only listed once it has gone
                    self.send_minimized(id);
                    None
                } else {
                    Some(json!({"type": "minimize", "ok": false}))
                }
            }
            Some("minimized") => {
                self.send_minimized(id);
                None
            }
            Some("desktop") => {
                Some(json!({"type": "desktop", "shown": self.host.desktop(v["show"] == true)}))
            }
            Some("desktop-shot") => {
                let out = self.events.clone();
                let each = move |_, w: u32, h: u32, jpg: Vec<u8>| {
                    let v = json!({"type": "shot", "id": "desktop", "w": w, "h": h, "jpg": BASE64.encode(jpg)});
                    let _ = out.send(Event::Ready(id, v));
                };
                self.host.picture(Picture::Desktop, Box::new(each));
                None
            }
            Some("enter" | "escape" | "caret" | "arrows" | "text" | "text-put") => {
                let (tx, n) = (self.events.clone(), v["n"].clone());
                self.host.typing(v.clone(), Box::new(move |mut m| {
                    if !m.is_null() {
                        m["n"] = n;
                        let _ = tx.send(Event::Ready(id, m));
                    }
                }));
                None
            }
            Some("context" | "menu" | "press" | "extras" | "extra") => {
                let tx = self.events.clone();
                self.host.menus(v.clone(), Box::new(move |m| {
                    if !m.is_null() {
                        let _ = tx.send(Event::Ready(id, m));
                    }
                }));
                None
            }
            Some("toolbar") => {
                let tx = self.events.clone();
                self.host.toolbar(v.clone(), Box::new(move |m| {
                    let _ = tx.send(Event::Ready(id, m));
                }));
                None
            }
            Some("scrolls") => {
                let (Some(x), Some(y)) = (v["x"].as_f64(), v["y"].as_f64()) else { return };
                let tx = self.events.clone();
                self.host.scrolls(x, y, Box::new(move |m| {
                    let _ = tx.send(Event::Ready(id, m));
                }));
                None
            }
            Some("focus") => Some(json!({"type": "focus", "state": self.focus_after_tap().as_str()})),
            Some("fit") if monitor && !self.host.fits_computers() => {
                Some(json!({"type": "fit", "ok": false, "error": "this computer keeps its own size"}))
            }
            Some("fit") => {
                let size = |k: &str| v[k].as_u64().filter(|n| (200..=8192).contains(n));
                let (Some(w), Some(h)) = (size("w"), size("h")) else { return };
                if self.posture == Posture::Unfolded && self.fitted_for.is_some() {
                    self.before = self.host.desk().and_then(|(d, _)| d.room()).map(|r| (r, Instant::now(), 0));
                }
                Some(match self.host.fit(w as u32, h as u32) {
                    Ok((w, h)) => {
                        self.fitted_for = Some(id);
                        self.sized = Some((Instant::now(), 0));
                        self.restore_at = None;
                        json!({"type": "fit", "ok": true, "w": w, "h": h})
                    }
                    Err(e) => {
                        eprintln!("duohelper: fit {w}x{h}: {e}");
                        if self.fitted_for.is_none() {
                            // It may have come halfway.
                            self.restore_at = Some(Instant::now());
                        }
                        json!({"type": "fit", "ok": false, "error": e})
                    }
                })
            }
            Some("unfit") => {
                self.fitted_for = None;
                self.restore_at = Some(Instant::now());
                None
            }
            _ => None,
        };
        if let (Some(r), Some(c)) = (reply, self.clients.get_mut(&id)) {
            c.send(r);
        }
    }

    /// The tap travels on another connection than the question, and apps move
    /// the focus a moment after it, so look twice before saying "no".
    fn focus_after_tap(&mut self) -> Focus {
        std::thread::sleep(Duration::from_millis(120));
        // An app that was only just opened may take longer to tell.
        let young = self.front.1 < 30;
        let mut found = self.host.focus();
        for wait in if young { &[250, 400, 600][..] } else { &[250][..] } {
            if found == Focus::Text {
                break;
            }
            std::thread::sleep(Duration::from_millis(*wait));
            found = self.host.focus();
        }
        found
    }

    /// The windows go along with the phone: folded, unfolded, or gone for a while.
    fn follow(&mut self) {
        let phones = || self.clients.values().filter(|c| c.is_phone());
        if phones().next().is_some() {
            self.left_at = None;
            // Not before it has said how it is held.
            let Some(open) = phones().find_map(|c| c.unfolded) else { return };
            self.posture = if open { Posture::Unfolded } else { Posture::Folded };
            return self.host.follow(self.posture);
        }
        let left = *self.left_at.get_or_insert_with(Instant::now);
        // After the screens, so that the windows find their old places.
        if left.elapsed() < FIT_GRACE || self.fitted_for.is_some() || self.restore_at.is_some() {
            return;
        }
        if self.posture != Posture::Away {
            self.posture = Posture::Away;
            self.host.follow(Posture::Away);
        }
        self.dock_as_before();
    }

    /// Twice a second: tell the phones what changed, and put the screens back
    /// once the phone has been gone for a while.
    fn tick(&mut self) {
        if self.restore_at.is_some_and(|t| Instant::now() >= t) {
            match self.host.unfit() {
                Ok(()) => self.restore_at = None,
                // For example while the computer is locked: try again.
                Err(e) => {
                    eprintln!("duohelper: can't put the screens back yet: {e}");
                    self.restore_at = Some(Instant::now() + Duration::from_secs(5));
                }
            }
        }
        if self.mic.is_some_and(|m| self.clients.get(&m).is_none_or(|c| c.taken)) {
            self.mic = None;
            self.host.microphone(false);
        }
        self.follow();
        let here = self.clients.values().filter(|c| !c.taken);
        let mut here: Vec<_> = here.map(|c| c.device.as_ref().map_or("A device".into(), |d| d.name.clone())).collect();
        here.sort();
        here.dedup();
        self.host.devices(here);
        if self.clients.is_empty() {
            return;
        }
        let features = self.host.features();
        if features.contains(&"enter") {
            self.host.typing(json!({"cmd": "watch"}), Box::new(|_| {}));
        }
        let dark = self.host.dark();
        let locked = self.clients.values().any(|c| c.remote) && self.host.locked();
        let computers = features.contains(&"fit") && self.clients.values().any(|c| c.monitor) && self.host.fits_computers();
        let apps = if features.contains(&"apps") { self.host.apps() } else { None };
        let taskbar = if features.contains(&"pinned") { self.host.taskbar() } else { None };
        let front = apps.as_ref().map(|a| a.front.clone()).unwrap_or_default();
        if front == self.front.0 {
            self.front.1 += 1;
        } else {
            self.front = (front, 0);
        }
        let front = features.contains(&"front-windows").then(|| self.host.front()).flatten().map(|f| {
            let mut all = self.host.windows();
            // The desktop shows: the phone's dock stays.
            let bare = f.n == 0 && all.iter().all(|w| w.minimized);
            all.retain(|w| w.app == f.app && !w.minimized);
            all.sort_by_key(|w| w.n); // the same order each time, to go around in
            let list: Vec<_> = all.iter().map(|w| json!({"n": w.n, "title": w.title})).collect();
            let n = if all.iter().any(|w| w.n == f.n) { f.n } else { 0 };
            // What a full one can do; one that is free has its frame for that.
            let can = if f.free || n == 0 || !features.contains(&"move") { vec![] } else { vec!["close", "min", "full", "resize"] };
            json!({"type": "front-windows", "app": f.app, "front": n, "free": f.free, "bare": bare, "windows": list, "can": can})
        });
        // More than once, because an app that is still starting misses the first.
        if [0, 2, 6, 12, 20].contains(&self.front.1) {
            self.host.wake_front();
        }
        self.look_at_toolbar();
        for c in self.clients.values_mut().filter(|c| !c.taken) {
            let mut features = features.clone();
            if c.monitor && !computers {
                features.retain(|f| *f != "fit");
            }
            if c.features != features {
                c.send(json!({"type": "hello", "features": features, "macs": crate::wake::own()}));
                c.features = features;
            }
            if c.remote && c.locked != Some(locked) {
                c.locked = Some(locked);
                c.send(json!({"type": "locked", "locked": locked}));
            }
            if c.is_phone() && dark.is_some() && c.dark != dark {
                c.dark = dark;
                c.send(json!({"type": "look", "dark": dark}));
            }
            // After the apps, which say what it is called.
            let front = front.as_ref().filter(|f| c.is_phone() && **f != c.front).cloned();
            let Some(list) = &apps else { continue };
            // Only for a phone, and before the apps, so that both come together.
            if let Some(line) = taskbar.as_ref().filter(|l| c.is_phone() && c.taskbar.as_ref() != Some(*l)) {
                c.send(json!({"type": "pinned", "apps": as_json(line)}));
                for a in line {
                    self.pins.insert(a.id.clone());
                    if list.apps.iter().any(|o| o.id == a.id) || !c.icons.insert(a.id.clone()) {
                        continue;
                    }
                    let host = &mut self.host;
                    let png = self.icons.entry(a.id.clone()).or_insert_with(|| host.icon(&a.id).map(|p| BASE64.encode(p)));
                    if let Some(png) = png {
                        c.send(json!({"type": "pinned-icon", "id": a.id, "png": png}));
                    }
                }
                c.taskbar = Some(line.clone());
            }
            if c.apps.as_ref() == Some(list) {
                if let Some(f) = front {
                    c.send(f.clone());
                    c.front = f;
                }
                continue;
            }
            c.send(json!({"type": "apps", "front": list.front, "apps": as_json(&list.apps)}));
            for a in &list.apps {
                if !c.icons.insert(a.id.clone()) {
                    continue;
                }
                let host = &mut self.host;
                let png = self.icons.entry(a.id.clone()).or_insert_with(|| {
                    host.icon(&a.id).map(|p| BASE64.encode(p))
                });
                if let Some(png) = png {
                    c.send(json!({"type": "icon", "id": a.id, "png": png}));
                }
            }
            c.apps = Some(list.clone());
            if let Some(f) = front {
                c.send(f.clone());
                c.front = f;
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Mutex;

    type Log = Arc<Mutex<Vec<String>>>;
    struct Fake(Log);

    impl Fake {
        fn did(&self, what: &str) -> usize {
            self.0.lock().unwrap().iter().filter(|l| *l == what).count()
        }
    }

    impl Host for Fake {
        fn features(&mut self) -> Vec<&'static str> {
            vec!["apps", "focus", "fit"]
        }
        fn notes(&mut self) -> String {
            String::new()
        }
        fn apps(&mut self) -> Option<AppList> {
            let app = |s: &str| App { id: s.into(), name: s.to_uppercase() };
            Some(AppList { front: "a".into(), apps: vec![app("a"), app("b")] })
        }
        fn icon(&mut self, id: &str) -> Option<Vec<u8>> {
            (id == "a").then(|| b"png".to_vec())
        }
        fn activate(&mut self, id: &str) {
            self.0.lock().unwrap().push(format!("activate {id}"));
        }
        fn launcher(&mut self) {
            self.0.lock().unwrap().push("launcher".into());
        }
        fn library(&mut self) -> Vec<App> {
            vec![App { id: "c".into(), name: "C".into() }]
        }
        fn library_icon(&mut self, id: &str) -> Option<Vec<u8>> {
            Some(id.as_bytes().to_vec())
        }
        fn open(&mut self, id: &str) {
            self.0.lock().unwrap().push(format!("open {id}"));
        }
        fn fill(&mut self) -> Option<bool> {
            self.0.lock().unwrap().push("fill".into());
            Some(self.did("fill") % 2 == 1)
        }
        fn dock_hidden(&mut self) -> Option<bool> {
            Some(self.did("hide") > self.did("show"))
        }
        fn hide_dock(&mut self, hide: bool) {
            self.0.lock().unwrap().push(if hide { "hide" } else { "show" }.into());
        }
        fn focus(&mut self) -> Focus {
            Focus::Text
        }
        fn wake_front(&mut self) {}
        fn windows(&mut self) -> Vec<Window> {
            let w = |n, app: &str, minimized| Window { n, app: app.into(), title: format!("W{n}"), minimized };
            let mut all = vec![w(7, "a", false), w(5, "a", false), w(9, "b", true)];
            all.retain(|w| self.did(&format!("close {}", w.n)) == 0);
            all
        }
        fn show_window(&mut self, n: i64) {
            self.0.lock().unwrap().push(format!("show {n}"));
        }
        fn close_window(&mut self, n: i64) {
            self.0.lock().unwrap().push(format!("close {n}"));
        }
        fn picture(&mut self, p: Picture, out: OnPicture) {
            let Picture::Windows(all, side) = p else { return };
            std::thread::spawn(move || all.iter().for_each(|&n| out(n, side, 1, b"jpg".to_vec())));
        }
        fn fits_computers(&mut self) -> bool {
            false
        }
        fn downloads(&mut self) -> Option<std::path::PathBuf> {
            Some(std::env::temp_dir().join(format!("duohelper-server-{}", std::process::id())))
        }
        fn open_shared(&mut self, what: &str) -> bool {
            let what = what.rsplit(['/', '\\']).next().unwrap();
            self.0.lock().unwrap().push(format!("shared {what}"));
            true
        }
        fn follow(&mut self, p: Posture) {
            let p = format!("{p:?}");
            let mut log = self.0.lock().unwrap();
            if log.last() != Some(&p) {
                log.push(p);
            }
        }
        fn fit(&mut self, w: u32, h: u32) -> Result<(u32, u32), String> {
            if w == 666 {
                return Err("no".into());
            }
            Ok((w - 1, h))
        }
        fn unfit(&mut self) -> Result<(), String> {
            self.0.lock().unwrap().push("unfit".into());
            Ok(())
        }
    }

    fn start() -> (u16, Log) {
        let l = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = l.local_addr().unwrap().port();
        let log = Log::default();
        let host = Fake(log.clone());
        std::thread::spawn(move || run_on(l, || host, || true));
        (port, log)
    }

    #[test]
    fn waking_others() {
        let (port, _) = start();
        let mut c = TcpStream::connect(("127.0.0.1", port)).unwrap();
        c.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
        let mut r = BufReader::new(c.try_clone().unwrap());
        writeln!(c, r#"{{"duo":1,"remote":true}}"#).unwrap();
        writeln!(c, r#"{{"cmd":"wake","macs":["nonsense"],"n":3}}"#).unwrap();
        let mut next = |what: &str| loop {
            let m = read_json(&mut r, MAX_TEXT).unwrap();
            if m["type"] == what {
                return m;
            }
        };
        assert!(next("hello")["macs"].is_array());
        assert_eq!(next("wake"), json!({"type": "wake", "ok": false, "n": 3}));
    }

    #[test]
    fn shared_things() {
        let (port, log) = start();
        let mut c = TcpStream::connect(("127.0.0.1", port)).unwrap();
        c.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
        let mut r = BufReader::new(c.try_clone().unwrap());
        writeln!(c, r#"{{"duo":1}}"#).unwrap();
        let mut say = |v: Value| {
            writeln!(c, "{v}").unwrap();
            loop {
                let m = read_json(&mut r, MAX_TEXT).unwrap();
                if m["type"] == v["cmd"] {
                    return m;
                }
            }
        };
        assert_eq!(say(json!({"cmd": "open-url", "url": "https://a.example/b", "n": 4})), json!({"type": "open-url", "ok": true, "n": 4}));
        assert_eq!(say(json!({"cmd": "open-url", "url": "file:///x", "n": 5}))["ok"], false);
        for (name, opened) in [("x.pdf", true), ("x.exe", false)] {
            assert_eq!(say(json!({"cmd": "file", "id": "a", "name": name, "size": 2}))["got"], 0);
            let m = say(json!({"cmd": "file", "id": "a", "at": 0, "data": "aGk="}));
            assert_eq!((&m["done"], &m["name"], &m["opened"]), (&json!(true), &json!(name), &json!(opened)));
        }
        let did: Vec<_> = log.lock().unwrap().iter().filter(|l| l.starts_with("shared")).cloned().collect();
        assert_eq!(did, ["shared b", "shared x.pdf"]);
        let _ = std::fs::remove_dir_all(std::env::temp_dir().join(format!("duohelper-server-{}", std::process::id())));
    }

    #[test]
    fn a_phone_session() {
        let (port, log) = start();
        let mut c = TcpStream::connect(("127.0.0.1", port)).unwrap();
        c.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
        let mut r = BufReader::new(c.try_clone().unwrap());
        c.write_all(b"{\"duo\":1}\n").unwrap();
        let mut next = || read_json(&mut r, MAX_TEXT).unwrap();
        assert_eq!(next()["features"], json!(["apps", "focus", "fit"]));
        let apps = next();
        assert_eq!(apps["front"], "a");
        assert_eq!(apps["apps"][1]["name"], "B");
        assert_eq!(next(), json!({"type": "icon", "id": "a", "png": "cG5n"}));
        c.write_all(b"{\"cmd\":\"activate\",\"id\":\"not-open\"}\n{\"cmd\":\"activate\",\"id\":\"b\"}\n{\"cmd\":\"launcher\"}\n{\"cmd\":\"focus\"}\n{\"cmd\":\"fit\",\"w\":1003,\"h\":1426}\n").unwrap();
        assert_eq!(next(), json!({"type": "focus", "state": "text"}));
        assert_eq!(next(), json!({"type": "fit", "ok": true, "w": 1002, "h": 1426}));
        assert_eq!(*log.lock().unwrap(), ["unfit", "activate b", "launcher"]);
        c.write_all(b"{\"cmd\":\"unfit\"}\n").unwrap();
        let start = Instant::now();
        while log.lock().unwrap().len() < 4 && start.elapsed() < Duration::from_secs(5) {
            std::thread::sleep(Duration::from_millis(20));
        }
        assert_eq!(log.lock().unwrap()[3], "unfit");
    }

    #[test]
    fn a_first_fit_that_fails_is_undone() {
        let (port, log) = start();
        let mut c = TcpStream::connect(("127.0.0.1", port)).unwrap();
        writeln!(c, "{}\n{}", r#"{"duo":1}"#, r#"{"cmd":"fit","w":666,"h":900}"#).unwrap();
        let start = Instant::now();
        while *log.lock().unwrap() != ["unfit", "unfit"] {
            assert!(start.elapsed() < Duration::from_secs(5));
            std::thread::sleep(Duration::from_millis(20));
        }
    }

    #[test]
    fn the_library() {
        let (port, log) = start();
        let mut c = TcpStream::connect(("127.0.0.1", port)).unwrap();
        c.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
        let mut r = BufReader::new(c.try_clone().unwrap());
        // Nothing can be opened before the list was sent, or that isn't in it.
        for m in [
            r#"{"duo":1}"#, r#"{"cmd":"open","id":"c"}"#, r#"{"cmd":"library"}"#,
            r#"{"cmd":"icons","ids":["x","c"]}"#, r#"{"cmd":"open","id":"x"}"#,
            r#"{"cmd":"open","id":"c"}"#, r#"{"cmd":"focus"}"#,
        ] {
            writeln!(c, "{m}").unwrap();
        }
        let mut got = vec![];
        while got.last().is_none_or(|v: &Value| v["type"] != "focus") {
            got.push(read_json(&mut r, MAX_TEXT).unwrap());
        }
        let got: Vec<_> =
            got.into_iter().filter(|v| v["type"].as_str().unwrap().starts_with("library")).collect();
        assert_eq!(got, [
            json!({"type": "library", "apps": [{"id": "c", "name": "C"}]}),
            json!({"type": "library-icon", "id": "c", "png": "Yw=="}),
        ]);
        assert_eq!(*log.lock().unwrap(), ["unfit", "open c"]);
    }

    #[test]
    fn the_window_and_the_dock() {
        let (port, _) = start();
        let mut c = TcpStream::connect(("127.0.0.1", port)).unwrap();
        c.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
        let mut r = BufReader::new(c.try_clone().unwrap());
        writeln!(c, r#"{{"duo":1}}"#).unwrap();
        let mut ask = |m: &str| {
            writeln!(c, "{m}").unwrap();
            loop {
                let v = read_json(&mut r, MAX_TEXT).unwrap();
                if v["type"] == "fill" || v["type"] == "dock" {
                    return v;
                }
            }
        };
        assert_eq!(ask(r#"{"cmd":"fill"}"#), json!({"type": "fill", "ok": true, "full": true}));
        assert_eq!(ask(r#"{"cmd":"fill"}"#), json!({"type": "fill", "ok": true, "full": false}));
        assert_eq!(ask(r#"{"cmd":"dock"}"#), json!({"type": "dock", "hidden": false}));
        assert_eq!(ask(r#"{"cmd":"dock","hidden":true}"#), json!({"type": "dock", "hidden": true}));
        assert_eq!(ask(r#"{"cmd":"dock","hidden":false}"#), json!({"type": "dock", "hidden": false}));
    }

    #[test]
    fn one_device_at_a_time() {
        let (port, log) = start();
        let link = |hello: &str| {
            let mut c = TcpStream::connect(("127.0.0.1", port)).unwrap();
            c.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
            writeln!(c, "{hello}").unwrap();
            BufReader::new(c)
        };
        let until = |r: &mut BufReader<TcpStream>, kind: &str| loop {
            let v = read_json(r, MAX_TEXT).unwrap();
            if v["type"] == kind {
                return v;
            }
        };
        let mut phone = link(r#"{"duo":1,"device":{"id":"p","name":"iPhone"},"takes":true}"#);
        until(&mut phone, "hello");
        let mut mac = link(r#"{"duo":1,"monitor":true,"device":{"id":"m","name":"Mac"},"takes":true}"#);
        // Fake keeps its size to itself where computers are concerned.
        assert_eq!(until(&mut mac, "hello")["features"], json!(["apps", "focus"]));
        assert_eq!(until(&mut phone, "taken")["by"], "Mac");
        // What it still says doesn't count.
        writeln!(phone.get_mut(), r#"{{"cmd":"launcher"}}"#).unwrap();
        // Coming back by itself isn't taking over.
        let mut again = link(r#"{"duo":1,"device":{"id":"p","name":"iPhone"}}"#);
        assert_eq!(until(&mut again, "taken")["by"], "Mac");
        writeln!(mac.get_mut(), r#"{{"cmd":"fit","w":1512,"h":944}}"#).unwrap();
        assert_eq!(until(&mut mac, "fit")["ok"], false);
        assert_eq!(*log.lock().unwrap(), ["unfit"]);
    }

    #[test]
    fn the_windows_follow_the_phone() {
        let (port, log) = start();
        let mut c = TcpStream::connect(("127.0.0.1", port)).unwrap();
        let did = |what: &str| {
            let start = Instant::now();
            while !log.lock().unwrap().iter().any(|l| l == what) {
                assert!(start.elapsed() < Duration::from_secs(5), "{what}");
                std::thread::sleep(Duration::from_millis(20));
            }
        };
        writeln!(c, "{}\n{}", r#"{"duo":1}"#, r#"{"cmd":"posture","open":false}"#).unwrap();
        did("Folded");
        writeln!(c, r#"{{"cmd":"posture","open":true}}"#).unwrap();
        did("Unfolded");
    }

    #[test]
    fn single_windows() {
        let (port, log) = start();
        let mut c = TcpStream::connect(("127.0.0.1", port)).unwrap();
        c.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
        let mut r = BufReader::new(c.try_clone().unwrap());
        writeln!(c, r#"{{"duo":1}}"#).unwrap();
        let mut ask = |m: &str, kind: &str| {
            writeln!(c, "{m}").unwrap();
            loop {
                let v = read_json(&mut r, MAX_TEXT).unwrap();
                if v["type"] == kind {
                    return v;
                }
            }
        };
        let all = ask(r#"{"cmd":"windows"}"#, "windows");
        assert_eq!(all["windows"][2], json!({"n": 9, "app": "b", "title": "W9", "min": true}));
        // Pictures of those that aren't minimized.
        assert_eq!(ask(r#"{"cmd":"focus"}"#, "window-shot"), json!({"type": "window-shot", "n": 7, "w": 900, "h": 1, "jpg": "anBn"}));
        assert_eq!(ask(r#"{"cmd":"minimized"}"#, "minimized-shot")["n"], 9);
        assert_eq!(ask(r#"{"cmd":"close","n":5}"#, "windows")["windows"].as_array().unwrap().len(), 2);
        ask("{\"cmd\":\"window\",\"app\":\"a\",\"n\":5}\n{\"cmd\":\"window\",\"app\":\"a\",\"n\":7}\n{\"cmd\":\"quit\",\"id\":\"a\"}\n{\"cmd\":\"focus\"}", "focus");
        ask(r#"{"cmd":"focus"}"#, "focus");
        assert_eq!(*log.lock().unwrap(), ["unfit", "close 5", "show 7", "close 7"]);
    }

    #[test]
    fn stopping_frees_the_port() {
        let l = TcpListener::bind("127.0.0.1:0").unwrap();
        let a = l.local_addr().unwrap();
        let left = AtomicBool::new(true);
        run_on(l, || Fake(Log::default()), || left.swap(false, Ordering::SeqCst)).unwrap();
        TcpListener::bind(a).unwrap();
    }

    #[test]
    fn strangers_are_hung_up_on() {
        let (port, _) = start();
        for hello in ["GET / HTTP/1.1\r\n\r\n", "{\"duo\":2}\n", "{}\n"] {
            let mut c = TcpStream::connect(("127.0.0.1", port)).unwrap();
            c.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
            c.write_all(hello.as_bytes()).unwrap();
            let mut got = Vec::new();
            let _ = c.read_to_end(&mut got);
            assert!(got.is_empty());
        }
    }
}
