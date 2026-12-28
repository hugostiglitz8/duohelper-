//! DuoDesk's HD mode: Moonlight carries the picture and sound of a session,
//! RustDesk everything else (mouse, keys, clipboard, files).
//!
//! The computer needs Sunshine (or Apollo) beside its stock RustDesk and has to
//! be in the same network. The video that comes in is H.264 or H.265, which
//! RustDesk decodes and draws already, so it goes into the session's own video
//! thread. Meanwhile the computer's RustDesk is asked to capture nothing.
//!
//! The way in: `flutter_ffi::session_duo_hd`. The way out: the event "duo_hd".

use crate::{
    client::{Interface, MediaData, MediaSender},
    duo_input, duo_pad, duo_sound, duo_vt, duo_wifi,
    flutter::{FlutterHandler, FlutterSession},
    ui_session_interface::Session,
};
use auto::{Auto, Choice, Plan, Second, Why, FPS, MOST_FPS};
use base::message_proto::*;
use duo_stream::{Codec, Error, Event, Found, Host, Identity, Settings, Stream};
use hbb_common::{config, log, rand::Rng};
pub use duo_input::available as game_available;
pub use duo_sound::Speaker;
use scrap::{codec::Decoder, CodecFormat};
use serde_derive::{Deserialize, Serialize};
use std::{
    collections::HashMap,
    sync::{
        atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering::SeqCst},
        mpsc::{channel, RecvTimeoutError, Sender},
        Arc, Mutex, MutexGuard, RwLock, TryLockError, Weak,
    },
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

/// What to ask for: the settings, and what Automatic does.
mod auto;

/// More frames than this waiting for the decoder is delay that one can feel:
/// start again from a key frame instead.
const MOST_WAITING: usize = 6;
/// But not at once: after a hiccup of the Wi-Fi they come all together, and the
/// decoder is through with them sooner than a key frame would be here.
const CATCH_UP: Duration = Duration::from_millis(250);
/// That many at once are too many to catch up with.
const FAR_TOO_MANY: usize = 30;
/// Apple's own decoder gets that many key frames to show what it can.
#[cfg_attr(not(any(target_os = "macos", target_os = "ios")), allow(dead_code))]
const TRIES: u32 = 3;

/// After a step, the picture stands still until the next stream's first one. If
/// that takes longer than this, the step hasn't worked.
const FIRST_PICTURE: Duration = Duration::from_secs(6);

/// moonlight-common-c's name for the step that agrees on the stream.
const RTSP: &str = "RTSP handshake";

/// Kept beside RustDesk's own settings.
#[derive(Default, Serialize, Deserialize, Debug, Clone)]
struct Kept {
    #[serde(default)]
    cert: String,
    #[serde(default)]
    key: String,
    /// By RustDesk ID.
    #[serde(default)]
    hosts: HashMap<String, KeptHost>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    too_much: Option<TooMuch>,
}

/// What this device didn't get through with, so that the next stream begins lower.
/// Not for long: it may have been busy with something else.
#[derive(Serialize, Deserialize, Debug, Clone)]
struct TooMuch {
    /// Pixels a second.
    load: u64,
    /// In seconds since 1970.
    until: u64,
}

const TOO_MUCH_FOR: u64 = 24 * 60 * 60;

fn now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_secs())
}

#[derive(Default, Serialize, Deserialize, Debug, Clone)]
struct KeptHost {
    #[serde(default)]
    address: String,
    /// Base64 of the certificate that its Sunshine had when we paired.
    #[serde(default)]
    cert: String,
    /// Whether its Sunshine draws the mouse, while we stream or if we were cut off.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    cursor_left: Option<bool>,
}

const KEPT: &str = "_duo_hd";
static KEPT_LOCK: Mutex<()> = Mutex::new(());

fn change_kept<T>(f: impl FnOnce(&mut Kept) -> T) -> T {
    let _lock = KEPT_LOCK.lock().unwrap();
    let mut kept: Kept = config::common_load(KEPT);
    let result = f(&mut kept);
    config::common_store(&kept, KEPT);
    result
}

fn identity() -> Result<Identity, Error> {
    change_kept(|k| {
        if k.key.is_empty() {
            let me = Identity::new()?;
            k.cert = me.cert_pem;
            k.key = me.key_pem;
        }
        Ok(Identity {
            cert_pem: k.cert.clone(),
            key_pem: k.key.clone(),
        })
    })
}

/// Where one display's frames go. The session's video thread owns it, so it is
/// gone when the session is.
pub struct Sink {
    queue: Arc<RwLock<crossbeam_queue::ArrayQueue<VideoFrame>>>,
    sender: Mutex<MediaSender>,
}

/// Counts the frames that go on to the window. The session's own number counts
/// those decoded, also when the window is still busy and they are left out.
#[derive(Default)]
pub struct Drawn {
    since: Mutex<DrawnSince>,
    /// The window draws from HD's own texture until RustDesk's next picture.
    away: AtomicBool,
    /// HD goes on, so that picture is one from before it began, still on its way
    /// through RustDesk's decoder. Showing it would leave it there for good.
    held: AtomicBool,
}

#[derive(Default)]
struct DrawnSince {
    start: Option<Instant>,
    last: Option<Instant>,
    frames: u32,
    longest: Duration,
}

impl Drawn {
    pub fn frame(&self) {
        self.frame_at(Instant::now());
    }

    /// RustDesk has a picture, and the window has to be told to show it.
    pub fn is_back(&self) -> bool {
        !self.held.load(SeqCst) && self.away.load(SeqCst) && self.away.swap(false, SeqCst)
    }

    #[cfg_attr(not(any(target_os = "macos", target_os = "ios")), allow(dead_code))]
    fn go_away(&self) {
        self.held.store(true, SeqCst);
        self.away.store(true, SeqCst);
    }

    fn let_back(&self) {
        self.held.store(false, SeqCst);
    }

    fn since(&self, then: Instant) -> bool {
        self.since.lock().unwrap().last.map_or(false, |l| l > then)
    }

    fn frame_at(&self, now: Instant) {
        let mut d = self.since.lock().unwrap();
        if let Some(last) = d.last.replace(now) {
            d.longest = d.longest.max(now.saturating_duration_since(last));
        }
        d.start.get_or_insert(now);
        d.frames += 1;
    }

    /// Frames a second and the longest wait for one, in ms, since the last call.
    pub fn take(&self) -> (u32, u32) {
        self.take_at(Instant::now())
    }

    fn take_at(&self, now: Instant) -> (u32, u32) {
        let mut d = self.since.lock().unwrap();
        let ms = d
            .start
            .replace(now)
            .map_or(0, |s| now.saturating_duration_since(s).as_millis() as u32);
        let frames = std::mem::take(&mut d.frames);
        let longest = std::mem::take(&mut d.longest).as_millis() as u32;
        (
            if ms == 0 {
                0
            } else {
                (frames * 1000 + ms / 2) / ms
            },
            longest,
        )
    }
}

/// Whether RustDesk decodes it in hardware.
#[cfg(not(feature = "hwcodec"))]
pub fn in_hardware(_codec: CodecFormat) -> bool {
    false
}

/// Whether RustDesk decodes it in hardware.
#[cfg(feature = "hwcodec")]
pub fn in_hardware(codec: CodecFormat) -> bool {
    use scrap::hwcodec::HwRamDecoder;
    HwRamDecoder::try_get(codec).map_or(false, |c| {
        format!("{:?}", c.hwdevice) != "AV_HWDEVICE_TYPE_NONE"
    })
}

/// Whether to take H.265 where the processor decodes. FFmpeg spreads the slices
/// of H.264 over the cores, but does all of Sunshine's H.265 on one, which is too
/// slow for a big, busy picture. H.264 encoders end at 4096 pixels, though.
fn h265_on_processor(width: u32, height: u32, h264: bool) -> bool {
    !h264 || width > 4096 || height > 4096
}

/// Which of H.264 and H.265 to offer Sunshine, which takes H.265 if it can. A
/// choice in the settings counts where this device has it.
fn formats(h264: bool, h265: bool, h265_first: bool, choice: Option<bool>) -> (bool, bool) {
    match choice {
        Some(true) if h265 => (false, true),
        Some(false) if h264 => (true, false),
        _ => (h264, h265 && h265_first),
    }
}

/// For the quality monitor, which otherwise tells of RustDesk's own picture.
#[derive(Clone)]
pub struct Monitor {
    pub display: usize,
    pub kbytes: f32,
    pub codec: CodecFormat,
    /// Drawn without RustDesk (duo_vt.rs): the display, and pictures a second.
    pub direct: Option<(usize, u32)>,
}

/// What the session's own loop asks and tells.
#[derive(Default)]
pub struct Link {
    /// The window can't be seen, so its picture needn't be smooth.
    hidden: Arc<AtomicBool>,
    /// Frames come from Moonlight: those from RustDesk are left out.
    showing: AtomicBool,
    sinks: Mutex<HashMap<usize, Weak<Sink>>>,
    /// Tells the running thread the size to go on with. Dropped, it ends.
    stop: Mutex<Option<Sender<Shown>>>,
    /// The display of the thread that has the picture, while it can go on.
    goes_on: Mutex<Option<usize>>,
    /// Waiting for Sunshine to begin, which a press of the button cuts short.
    connecting: AtomicBool,
    /// Which press of the button a running thread belongs to.
    turn: AtomicU64,
    /// Held by the thread that has the picture, until it has given it back.
    has_picture: Mutex<()>,
    monitor: Mutex<Option<Monitor>>,
    decoding: Mutex<String>,
    /// For one picture, in us, as RustDesk's decoder says. 0: not known.
    decode_us: AtomicU32,
    /// The screen's size, and that of HiFi's pictures which RustDesk was told.
    resized: Mutex<Option<((usize, usize), (usize, usize))>>,
    pub surface: Arc<duo_vt::Surface>,
    pub sound: duo_sound::Sound,
    pub input: duo_input::Input,
}

impl Link {
    pub fn showing(&self) -> bool {
        self.showing.load(SeqCst)
    }

    pub fn set_in_view(&self, in_view: bool) {
        self.hidden.store(!in_view, SeqCst);
    }

    /// How long a frame takes to decode and draw, for the quality monitor.
    pub fn decoded(&self, codec: CodecFormat, per_second: Option<usize>) {
        let us = per_second.map_or(0, |n| 1_000_000 / n.max(1) as u32);
        self.decode_us.store(us, SeqCst);
        let ms = per_second.map_or("-".to_owned(), |n| {
            format!("{:.1}ms", 1000.0 / n.max(1) as f32)
        });
        let how = if in_hardware(codec) { "GPU" } else { "CPU" };
        *self.decoding.lock().unwrap() = format!("{ms} {how}");
    }

    /// While Moonlight has the picture.
    pub fn monitor(&self) -> Option<Monitor> {
        self.monitor.lock().unwrap().clone()
    }

    pub fn add(
        &self,
        display: usize,
        queue: Arc<RwLock<crossbeam_queue::ArrayQueue<VideoFrame>>>,
        sender: MediaSender,
    ) -> Arc<Sink> {
        let sink = Arc::new(Sink {
            queue,
            sender: Mutex::new(sender),
        });
        self.sinks
            .lock()
            .unwrap()
            .insert(display, Arc::downgrade(&sink));
        sink
    }

    /// RustDesk only draws pictures of the size that it knows the screen has, and
    /// HiFi's may have another. Asked again and again, since the window tells it
    /// the screen's anew at times.
    fn resize(&self, window: &FlutterHandler, display: usize, plan: &Plan) {
        let to = (plan.width as usize, plan.height as usize);
        if let Some(was) = window.duo_size(display, to, None) {
            let mut resized = self.resized.lock().unwrap();
            *resized = Some(match *resized {
                // That was ours, for the stream before.
                Some((screen, ours)) if ours == was => (screen, to),
                _ => (was, to),
            });
        }
    }

    /// Unless the window has told RustDesk another one meanwhile. If that is the
    /// size of HiFi's pictures, this can't tell, and duo_hd.dart puts it right.
    fn size_back(&self, window: &FlutterHandler, display: usize) {
        if let Some((screen, ours)) = self.resized.lock().unwrap().take() {
            window.duo_size(display, screen, Some(ours));
        }
    }

    /// Waits until an earlier thread has given the picture back, or it would undo
    /// what the next one does. Not forever: that one may be waiting for a PIN.
    fn picture(&self, longest: Duration) -> Option<MutexGuard<'_, ()>> {
        let begun = Instant::now();
        loop {
            match self.has_picture.try_lock() {
                Ok(guard) => return Some(guard),
                Err(TryLockError::Poisoned(e)) => return Some(e.into_inner()),
                Err(TryLockError::WouldBlock) if begun.elapsed() < longest => {
                    std::thread::sleep(Duration::from_millis(10))
                }
                Err(TryLockError::WouldBlock) => return None,
            }
        }
    }

    fn sink(&self, display: usize) -> Option<Weak<Sink>> {
        self.sinks.lock().unwrap().get(&display).cloned()
    }
}

/// Notices when the Wi-Fi of an iPhone keeps leaving the network, for about 100 ms
/// at a time and about twice a second, as it does while iOS looks for AirDrop.
#[derive(Default)]
struct Leaving {
    /// One bit for each of the last seconds.
    seconds: u16,
    count: u32,
    said: Option<bool>,
}

impl Leaving {
    const OF: u32 = 10;
    const MANY: u32 = 8;
    const FEW: u32 = 2;

    /// The longest waits in a second, in ms. Whether it keeps leaving, when that
    /// has to be said: once it is known, and when it has changed.
    fn second(&mut self, made: u32, arrived: u32) -> Option<bool> {
        let left = arrived >= 70 && arrived >= made.saturating_add(40);
        self.seconds = (self.seconds << 1 | left as u16) & ((1 << Self::OF) - 1);
        self.count += 1;
        let now = match self.seconds.count_ones() {
            n if n >= Self::MANY => true,
            n if n <= Self::FEW && self.count >= Self::OF => false,
            _ => return None,
        };
        (self.said.replace(now) != Some(now)).then_some(now)
    }
}

/// Puts frames into the session's video thread, and says when it needs a key
/// frame because the ones before it are lost.
struct Feed {
    display: usize,
    sink: Weak<Sink>,
    waiting_for_key: bool,
    behind: Option<Instant>,
}

#[derive(Debug, PartialEq)]
enum Fed {
    Yes,
    /// Left out until the next key frame, which has to be asked for once.
    NeedKey,
    Skipped,
    SessionGone,
}

impl Feed {
    fn new(display: usize, sink: Weak<Sink>) -> Self {
        Self {
            display,
            sink,
            waiting_for_key: true,
            behind: None,
        }
    }

    fn frame(&mut self, codec: Codec, key: bool, data: Vec<u8>) -> Fed {
        self.frame_at(Instant::now(), codec, key, data)
    }

    fn frame_at(&mut self, now: Instant, codec: Codec, key: bool, data: Vec<u8>) -> Fed {
        let Some(sink) = self.sink.upgrade() else {
            return Fed::SessionGone;
        };
        if self.waiting_for_key && !key {
            return Fed::Skipped;
        }
        let queue = sink.queue.read().unwrap();
        let waiting = queue.len();
        let too_long = if waiting >= MOST_WAITING {
            now.saturating_duration_since(*self.behind.get_or_insert(now)) >= CATCH_UP
        } else {
            self.behind = None;
            false
        };
        if too_long || waiting >= FAR_TOO_MANY {
            self.behind = None;
            while queue.pop().is_some() {}
            if !key {
                self.waiting_for_key = true;
                return Fed::NeedKey;
            }
        }
        self.waiting_for_key = false;
        let frames = EncodedVideoFrames {
            frames: vec![EncodedVideoFrame {
                data: data.into(),
                key,
                ..Default::default()
            }],
            ..Default::default()
        };
        let mut vf = VideoFrame::new();
        match codec {
            Codec::H264 => vf.set_h264s(frames),
            Codec::H265 => vf.set_h265s(frames),
        }
        vf.display = self.display as _;
        if key {
            // Straight to the decoder, like RustDesk's own key frames: it also
            // ends the time in which queued frames are thrown away.
            drop(queue);
            if sink
                .sender
                .lock()
                .unwrap()
                .send(MediaData::VideoFrame(Box::new(vf)))
                .is_err()
            {
                return Fed::SessionGone;
            }
        } else {
            queue.force_push(vf);
            drop(queue);
            if sink
                .sender
                .lock()
                .unwrap()
                .send(MediaData::VideoQueue)
                .is_err()
            {
                return Fed::SessionGone;
            }
        }
        Fed::Yes
    }
}

/// Apple's own way to decode and draw: see duo_vt.rs.
#[cfg_attr(not(any(target_os = "macos", target_os = "ios")), allow(dead_code))]
#[derive(Default)]
struct Direct {
    /// In use, and not given up.
    on: AtomicBool,
    pictures: AtomicU32,
    took_us: AtomicU64,
}

impl Direct {
    /// Pictures since the last call, and how long one took in ms.
    fn take(&self) -> (u32, f32) {
        let n = self.pictures.swap(0, SeqCst);
        let us = self.took_us.swap(0, SeqCst);
        (n, us as f32 / 1000.0 / n.max(1) as f32)
    }
}

/// What the window is told.
enum Say<'a> {
    Off,
    Starting,
    /// To be typed on Sunshine's page on the computer, at this port. Our helper
    /// there can do that, which knows us by this name.
    Pin(&'a str, u16, String),
    On,
    /// The connection is too poor for this picture, or good again.
    Poor(bool),
    /// What Sunshine is asked for now, and why that isn't the most.
    Plan(Plan, Option<Why>),
    /// AirDrop could be paused for a smoother picture: "ask", "done" or "failed".
    /// On an iPhone, whether its Wi-Fi keeps leaving the network: "phone" or "stays".
    /// An app on the iPhone can't do that, only say so: "phone".
    Wifi(&'a str),
    Failed(String),
    /// No Sunshine found where we looked: ask for the address.
    NoHost(String),
}

fn say(session: &Session<FlutterHandler>, s: Say) {
    let (state, text) = match s {
        Say::Off => ("off", String::new()),
        Say::Starting => ("starting", String::new()),
        Say::Pin(pin, port, name) => ("pin", format!("{pin} {port} {name}")),
        Say::On => ("on", String::new()),
        Say::Poor(poor) => ("poor", if poor { "Y" } else { "" }.to_owned()),
        Say::Plan(p, why) => {
            let why = match why {
                Some(Why::Slow) => "slow",
                Some(Why::Lossy) => "lossy",
                Some(Why::Better) | None => "",
            };
            let text = format!("{} {} {} {} {why}", p.width, p.height, p.fps, p.kbps);
            ("plan", text)
        }
        Say::Wifi(how) => ("wifi", how.to_owned()),
        Say::Failed(why) => ("failed", why),
        Say::NoHost(tried) => ("no_host", tried),
    };
    session.push_event("duo_hd", &[("state", state), ("text", text.as_str())], &[]);
}

/// Pictures in the last second, for the quality monitor: new ones, and lost.
fn say_monitor(session: &Session<FlutterHandler>, fresh: &str, lost: &str, gaps: &str) {
    let decode = session.duo_hd.decoding.lock().unwrap().clone();
    let event = [
        ("new", fresh),
        ("lost", lost),
        ("decode", decode.as_str()),
        ("gaps", gaps),
    ];
    session.push_event("duo_hd_monitor", &event, &[]);
}

/// The display to show, and its size for RustDesk: mouse positions and the
/// window count on a picture of exactly that size.
#[derive(Clone, Copy)]
pub struct Shown {
    pub display: usize,
    pub width: u32,
    pub height: u32,
}

/// Sunshine needs up to 10 seconds to end a stream that has only just begun.
const LONGEST_END: Duration = Duration::from_secs(12);

/// The button. `address`: typed by hand, or what our helper there says: one or
/// more, with commas. Or empty.
pub fn set(session: FlutterSession, on: bool, shown: Shown, address: String) {
    let link = session.duo_hd.clone();
    // The phone was folded or turned, or a setting has changed. The stream that
    // runs sees to it: that is quicker, and nothing of RustDesk's comes in between.
    if on
        && address.is_empty()
        && *link.goes_on.lock().unwrap() == Some(shown.display)
        && link.showing()
    {
        if let Some(stop) = link.stop.lock().unwrap().as_ref() {
            if stop.send(shown).is_ok() {
                return;
            }
        }
    }
    // Ends the one that runs, if any; it takes care of the way back.
    let turn = link.turn.fetch_add(1, SeqCst) + 1;
    link.stop.lock().unwrap().take();
    if link.connecting.load(SeqCst) {
        Stream::interrupt();
    }
    if !on {
        return;
    }
    let (stop, stopped) = channel();
    *link.stop.lock().unwrap() = Some(stop);
    let session = (*session).clone();
    std::thread::spawn(move || {
        say(&session, Say::Starting);
        let mine = || session.duo_hd.turn.load(SeqCst) == turn;
        let mut shown = shown;
        let mut result = run(&session, shown, &address, &mine, &stopped);
        // Asked for another size just when it ended.
        while let Some(next) = stopped.try_iter().last().filter(|_| mine()) {
            shown = next;
            result = run(&session, shown, &address, &mine, &stopped);
        }
        // Stopped or replaced by the button: whoever did that knows.
        let replaced = || !mine() && session.duo_hd.stop.lock().unwrap().is_some();
        if !replaced() {
            // The window then tells RustDesk the screen's size, which has to come
            // after what an earlier thread does.
            drop(session.duo_hd.picture(LONGEST_END));
        }
        match result {
            _ if replaced() => {}
            Ok(()) => say(&session, Say::Off),
            Err(_) if !mine() => say(&session, Say::Off),
            Err(Failed::NoHost(tried)) => say(&session, Say::NoHost(tried)),
            Err(Failed::Stream(e)) => {
                log::error!("HD: {e:?}");
                say(&session, Say::Failed(e.to_string()));
            }
        }
    });
}

/// See duo_wifi.rs.
pub fn set_up_wifi(session: FlutterSession) {
    let session = (*session).clone();
    std::thread::spawn(move || {
        let how = if duo_wifi::set_up() { "done" } else { "failed" };
        say(&session, Say::Wifi(how));
    });
}

enum Failed {
    NoHost(String),
    Stream(Error),
}

impl From<Error> for Failed {
    fn from(e: Error) -> Self {
        Self::Stream(e)
    }
}

fn run(
    session: &Session<FlutterHandler>,
    mut shown: Shown,
    address: &str,
    mine: &(impl Fn() -> bool + Sync),
    stopped: &std::sync::mpsc::Receiver<Shown>,
) -> Result<(), Failed> {
    let other = |m: &str| Failed::Stream(Error::Other(m.to_owned()));
    let me = identity()?;
    let host = find(session, &me, address)?;
    let host = match host.cert {
        Some(_) => host,
        None => pair(session, &me, &host)?,
    };
    let link = &session.duo_hd;
    let (mut choice, mut auto) = plan_for(link, shown);

    let _picture = link.picture(LONGEST_END);
    if !mine() {
        return Ok(());
    }
    // From here on the way back has to be taken, whatever happens. It comes before
    // the next thread's turn, since what was made last goes first.
    let _back = Back { session, shown };
    *link.goes_on.lock().unwrap() = Some(shown.display);
    let _sound = link.sound.hold();
    let mut host = host;
    let mut carried = None;
    let mut paired_again = false;
    loop {
        let result = begin(session, shown, &me, &host, choice, &mut auto, &mut carried, mine, stopped);
        let why = auto.why();
        match result {
            // The picture stays while the next stream begins.
            Ok(Next::Step) if mine() => {}
            Ok(Next::Changed(next)) if mine() => {
                shown = next;
                (choice, auto) = plan_for(link, shown);
            }
            Ok(_) => return Ok(()),
            // Sunshine was installed anew, or forgot us.
            Err(Failed::Stream(Error::NotPaired)) if mine() && !paired_again => {
                paired_again = true;
                host = pair(session, &me, &host)?;
            }
            Err(Failed::Stream(e)) if mine() && carried.is_some() && auto.undo() => {
                log::warn!("HD: the step didn't work: {e:?}, back to {:?}", auto.plan());
                if why == Some(Why::Slow) {
                    // Or the next start would begin with what doesn't work.
                    change_kept(|k| k.too_much = None);
                }
            }
            Err(Failed::Stream(Error::Busy)) => {
                return Err(other("Another session is in HiFi already"))
            }
            Err(e) => return Err(e),
        }
    }
}

enum Next {
    Over,
    /// The same again, with Automatic's next plan.
    Step,
    /// The same display in another size, or with other settings.
    Changed(Shown),
}

/// A Mac gets a new screen for another size. If Sunshine misses the moment, it
/// looks for the old one for up to 3 s, and takes no new stream until then. The
/// sound goes on meanwhile, so the stream may as well.
/// `asked`: how long the new size has been wanted. `fresh`: since the last picture
/// that showed something new.
fn finding_screen(asked: Duration, fresh: Duration) -> bool {
    fresh > Duration::from_millis(1000) && asked < Duration::from_millis(2300)
}

/// What is chosen, and what Automatic begins with.
fn plan_for(link: &Link, shown: Shown) -> (Choice, Auto) {
    let mut choice = Choice::read(config::LocalConfig::get_option);
    let own = cfg!(any(target_os = "macos", target_os = "ios")) && link.surface.is_there();
    let mut most = FPS;
    if own {
        most = link.surface.hz().clamp(FPS, MOST_FPS);
        choice = choice.at_most(most);
    }
    let too_much = change_kept(|k| k.too_much.clone()).filter(|t| t.until > now());
    let auto = Auto::new(
        (shown.width, shown.height),
        choice,
        most,
        // Where RustDesk makes an image of each picture, it has to be the screen's size.
        own || crate::ui_interface::use_texture_render(),
        too_much.map(|t| t.load),
    );
    log::info!("HD: {choice:?}, begins with {:?}, {:?}", auto.plan(), auto.why());
    (choice, auto)
}

/// One stream, from its start to its end.
fn begin(
    session: &Session<FlutterHandler>,
    shown: Shown,
    me: &Identity,
    host: &Host,
    choice: Choice,
    auto: &mut Auto,
    carried: &mut Option<AtEnd>,
    mine: &(impl Fn() -> bool + Sync),
    stopped: &std::sync::mpsc::Receiver<Shown>,
) -> Result<Next, Failed> {
    let begun = Instant::now();
    loop {
        let result = stream(session, shown, me, host, choice, auto, carried, mine, stopped);
        // Stopped right after its start, a stream takes Sunshine 10 seconds to
        // end. Until then the one before is still ending here, or Sunshine
        // takes no other.
        let ending = match &result {
            Err(Failed::Stream(Error::Busy)) => true,
            Err(Failed::Stream(Error::Stream(stage, _))) => stage == RTSP,
            _ => false,
        };
        if !ending || !mine() || begun.elapsed() > LONGEST_END {
            return result;
        }
        std::thread::sleep(Duration::from_millis(500));
    }
}

/// The computer in our own network. RustDesk's connection doesn't say where that
/// is, so ask where it was the last time, and wherever its name leads.
fn find(session: &Session<FlutterHandler>, me: &Identity, typed: &str) -> Result<Host, Failed> {
    let id = session.get_id();
    let kept = change_kept(|k| k.hosts.get(&id).cloned()).unwrap_or_default();
    let mut places = Vec::new();
    if !typed.is_empty() {
        places.extend(typed.split(',').map(|p| p.trim().to_owned()));
    } else {
        places.push(kept.address.clone());
        if crate::common::is_direct_ip_access(&id) {
            places.push(id.split(':').next().unwrap_or_default().to_owned());
        }
        for p in config::LanPeers::load().peers {
            if p.id == id {
                places.extend(p.ip_mac.into_keys());
            }
        }
        let name = session.ui_handler.hostname();
        if !name.is_empty() {
            places.push(format!("{name}.local"));
            places.push(name);
        }
    }
    places.retain(|p| !p.is_empty());
    if typed.is_empty() {
        places = with_ports(places, &kept);
    }
    let mut tried = Vec::new();
    let mut looked_up = HashMap::new();
    for address in places {
        if tried.contains(&address) {
            continue;
        }
        let (name, port) = split_port(&address);
        let at = looked_up
            .entry(name.to_owned())
            .or_insert_with(|| duo_stream::look_up(name).ok());
        let Some(at) = at else {
            log::info!("HD: no computer called {name}");
            tried.push(address);
            continue;
        };
        let host = Host {
            address: at.clone(),
            port,
            cert: None,
        };
        match host.info(me) {
            Ok(info) => {
                log::info!("HD: Sunshine {} at {address}, {}", info.app_version, host.address);
                use hbb_common::base64::{engine::general_purpose::STANDARD, Engine};
                let cert = STANDARD.decode(&kept.cert).ok().filter(|c| !c.is_empty());
                if address != kept.address {
                    change_kept(|k| k.hosts.entry(id.clone()).or_default().address = address);
                }
                return Ok(Host { cert, ..host });
            }
            Err(e) => {
                log::info!("HD: no Sunshine at {address}: {e}");
                tried.push(address);
            }
        }
    }
    Err(Failed::NoHost(tried.join(", ")))
}

/// A Sunshine just for DuoDesk, beside one that is set up for something else: on
/// the owner's PC the other one switches the screen to its own size (the owner's choice,
/// 2026-12-26).
const OWN_PORT: u16 = 48989;

/// Once paired, only that Sunshine counts: the other one on the same computer
/// would ask for a PIN again. Before, the one just for us goes first.
fn with_ports(places: Vec<String>, kept: &KeptHost) -> Vec<String> {
    let at = |place: &str, port: u16| {
        let (name, _) = split_port(place);
        if port == usual_port() {
            name.to_owned()
        } else if name.contains(':') {
            format!("[{name}]:{port}")
        } else {
            format!("{name}:{port}")
        }
    };
    let ports = if kept.cert.is_empty() {
        vec![OWN_PORT, duo_stream::DEFAULT_PORT]
    } else {
        vec![split_port(&kept.address).1]
    };
    places
        .iter()
        .flat_map(|p| ports.iter().map(move |port| at(p, *port)))
        .collect()
}

/// "pc", "192.168.0.5:48989" or "[fe80::1]:48989": the port that Sunshine calls
/// its own, which only counts when it isn't the usual one.
fn split_port(address: &str) -> (&str, u16) {
    let usual = usual_port();
    if let Some((name, rest)) = address.strip_prefix('[').and_then(|a| a.split_once(']')) {
        let port = rest.strip_prefix(':').and_then(|p| p.parse().ok());
        return (name, port.unwrap_or(usual));
    }
    match address.split_once(':') {
        Some((name, port)) if !port.contains(':') => (name, port.parse().unwrap_or(usual)),
        _ => (address, usual),
    }
}

/// A test copy can be built to look for another Sunshine than the computer's
/// everyday one, whose settings then stay as they are (duo/build-ios.sh, HD=1).
fn usual_port() -> u16 {
    option_env!("DUO_HD_PORT")
        .and_then(|p| p.parse().ok())
        .unwrap_or(duo_stream::DEFAULT_PORT)
}

fn pair(session: &Session<FlutterHandler>, me: &Identity, host: &Host) -> Result<Host, Failed> {
    use hbb_common::base64::{engine::general_purpose::STANDARD, Engine};
    let pin = format!("{:04}", hbb_common::rand::thread_rng().gen_range(0..10000));
    say(session, Say::Pin(&pin, host.port.wrapping_add(1), me.device_name()));
    let cert = host.pair(me, &pin)?;
    let id = session.get_id();
    change_kept(|k| k.hosts.entry(id).or_default().cert = STANDARD.encode(&cert));
    say(session, Say::Starting);
    Ok(Host {
        cert: Some(cert),
        ..host.clone()
    })
}

fn stream(
    session: &Session<FlutterHandler>,
    shown: Shown,
    me: &Identity,
    host: &Host,
    choice: Choice,
    auto: &mut Auto,
    carried: &mut Option<AtEnd>,
    mine: &(impl Fn() -> bool + Sync),
    stopped: &std::sync::mpsc::Receiver<Shown>,
) -> Result<Next, Failed> {
    let other = |m: String| Failed::Stream(Error::Other(m));
    let link = session.duo_hd.clone();
    let Shown {
        display,
        width,
        height,
    } = shown;
    if width == 0 || width % 2 != 0 || height == 0 || height % 2 != 0 {
        return Err(other(format!(
            "HiFi can't show a screen of {width} x {height}"
        )));
    }
    let Some(sink) = link.sink(display) else {
        return Err(other("The session shows no picture yet".into()));
    };
    #[cfg(any(windows, target_os = "macos", target_os = "linux"))]
    scrap::hwcodec::find_hardware_decoders();
    let can = {
        let lc = session.lc.read().unwrap();
        Decoder::supported_decodings(
            None,
            crate::ui_interface::use_texture_render(),
            lc.adapter_luid,
            &lc.mark_unsupported,
        )
    };
    let direct = Arc::new(Direct::default());
    if cfg!(any(target_os = "macos", target_os = "ios")) && link.surface.is_there() {
        direct.on.store(true, SeqCst);
    } else {
        // An earlier stream of this session may have had the texture.
        session.ui_handler.drawn.let_back();
    }
    link.decode_us.store(0, SeqCst);
    let plan = auto.plan();
    // Every Mac and iPhone that this runs on decodes both by itself.
    let h264 = can.ability_h264 > 0 || direct.on.load(SeqCst);
    let h265 = direct.on.load(SeqCst) || can.ability_h265 > 0;
    let h265_first = direct.on.load(SeqCst)
        || in_hardware(CodecFormat::H265)
        || h265_on_processor(plan.width, plan.height, can.ability_h264 > 0);
    let (h264, h265) = formats(h264, h265, h265_first, choice.h265);
    let settings = Settings {
        width: plan.width,
        height: plan.height,
        fps: plan.fps,
        kbps: plan.kbps,
        h264,
        h265,
        // RustDesk leaves it on there as well.
        sound_there: true,
        slices: if direct.on.load(SeqCst)
            || in_hardware(CodecFormat::H265)
            || in_hardware(CodecFormat::H264)
        {
            1
        } else {
            4
        },
    };
    log::info!("HD: {settings:?}");
    #[cfg(any(target_os = "macos", target_os = "ios"))]
    let without_us = can.ability_h264 > 0 && can.ability_h265 > 0;

    let (tell, told) = channel();
    let feed = Mutex::new((Feed::new(display, sink), tell, false));
    let to = session.clone();
    let player = Mutex::new(link.sound.player());
    let (rumble, rumbles) = channel();
    #[cfg(any(target_os = "macos", target_os = "ios"))]
    let own = Mutex::new((
        direct.on.load(SeqCst).then(|| {
            let tell = feed.lock().unwrap().1.clone();
            own_decoder(session, display, direct.clone(), tell)
        }),
        0,
    ));
    #[cfg(any(target_os = "macos", target_os = "ios"))]
    let state = direct.clone();
    link.connecting.store(true, SeqCst);
    let h265 = Arc::new(AtomicBool::new(false));
    let format = h265.clone();
    let started = Stream::start(host, me, &settings, mine, move |e| {
        match e {
            Event::SoundFormat { rate, channels } => {
                return player.lock().unwrap().format(rate, channels);
            }
            Event::Sound(data) => {
                let muted = to.lc.read().unwrap().disable_audio.v;
                return player.lock().unwrap().frame(data, muted);
            }
            _ => {}
        }
        let mut f = feed.lock().unwrap();
        let (feed, tell, shown) = &mut *f;
        match e {
            Event::Video { codec, key, data } => {
                if key {
                    format.store(codec == Codec::H265, SeqCst);
                }
                #[cfg(any(target_os = "macos", target_os = "ios"))]
                let (own, failed) = &mut *own.lock().unwrap();
                #[cfg(any(target_os = "macos", target_os = "ios"))]
                if own.is_some() && !to.duo_hd.surface.is_there() {
                    // The session moved to another window.
                    *own = None;
                    to.ui_handler.drawn.let_back();
                    state.on.store(false, SeqCst);
                    feed.waiting_for_key = true;
                    tell.send(Told::NeedKey).ok();
                }
                #[cfg(any(target_os = "macos", target_os = "ios"))]
                if let Some(decoder) = own {
                    if feed.sink.strong_count() == 0 {
                        tell.send(Told::SessionGone).ok();
                        return;
                    }
                    if feed.waiting_for_key && !key {
                        return;
                    }
                    let Err(e) = decoder.frame(codec, key, &data) else {
                        feed.waiting_for_key = false;
                        return;
                    };
                    log::warn!("HD: Apple's own decoder: {e}");
                    feed.waiting_for_key = true;
                    tell.send(Told::NeedKey).ok();
                    // It counts anew once it has shown something.
                    *failed = if state.pictures.load(SeqCst) > 0 {
                        1
                    } else {
                        *failed + 1
                    };
                    if *failed >= TRIES && !without_us {
                        // The simulator's build has no other decoder.
                        tell.send(Told::CantDecode).ok();
                    } else if *failed >= TRIES {
                        log::error!("HD: on with RustDesk's decoder");
                        *own = None;
                        to.ui_handler.drawn.let_back();
                        state.on.store(false, SeqCst);
                    }
                    return;
                }
                if !*shown && key {
                    // The first picture is here, so there is no gap.
                    *shown = true;
                    to.duo_hd.resize(&to.ui_handler, display, &plan);
                    to.duo_hd.showing.store(true, SeqCst);
                    to.capture_displays(vec![], vec![], vec![]);
                    tell.send(Told::Shown).ok();
                }
                match feed.frame(codec, key, data) {
                    Fed::NeedKey => tell.send(Told::PiledUp).ok(),
                    Fed::SessionGone => tell.send(Told::SessionGone).ok(),
                    Fed::Yes | Fed::Skipped => None,
                };
            }
            Event::Poor(p) => {
                tell.send(Told::Poor(p)).ok();
            }
            Event::Ended(n) => {
                tell.send(Told::Ended(n)).ok();
            }
            Event::SoundFormat { .. } | Event::Sound(_) => {}
            Event::Rumble { pad, low, high } => {
                rumble.send(duo_pad::Rumble { pad, low, high }).ok();
            }
        }
    });
    link.connecting.store(false, SeqCst);
    let running = started?;

    #[cfg(target_os = "macos")]
    let _pause = duo_wifi::Pause::new(link.hidden.clone());
    let begun = Instant::now();
    // After a step, until its first picture. Where RustDesk draws and counts, that
    // is one it has decoded, and not only one that has come.
    let mut waiting = carried.is_some() && auto.has_stepped();
    let drawn_counts = cfg!(not(any(target_os = "android", target_os = "ios")))
        && crate::ui_interface::use_texture_render();
    let mut shown_at = None;
    let mut cursor = Cursor::new(&running, session.get_id(), carried.take());
    let _input = Playing::new(session, display);
    let input = link.clone();
    let _pads = duo_pad::Pads::new(move || input.input.active(), rumbles);
    auto.begin();
    let mut piled_up = false;
    let mut seen = duo_stream::Stats::default();
    let mut seconds = 0;
    let mut too_slow = 0;
    let mut last = Instant::now();
    let mut leaving = Leaving::default();
    let mut change = None;
    let mut fresh = (0, Instant::now());
    loop {
        match stopped.try_recv() {
            Err(std::sync::mpsc::TryRecvError::Empty) => {}
            Ok(next) => change = Some((next, Instant::now())),
            _ => return Ok(Next::Over),
        }
        let new = running.stats().fresh;
        if new != fresh.0 {
            fresh = (new, Instant::now());
        }
        if let Some((next, asked)) = change {
            let same = (next.width, next.height) == (shown.width, shown.height);
            if same || !finding_screen(asked.elapsed(), fresh.1.elapsed()) {
                *carried = Some(cursor.carry());
                return Ok(Next::Changed(next));
            }
        }
        cursor.show(link.input.captured());
        if let Some(at) = shown_at.filter(|_| waiting) {
            waiting = !direct.on.load(SeqCst)
                && drawn_counts
                && !session.ui_handler.drawn.since(at);
        }
        if waiting && begun.elapsed() > FIRST_PICTURE {
            if auto.can_undo() {
                *carried = Some(cursor.carry());
            }
            return Err(other("No picture came".into()));
        }
        match told.recv_timeout(Duration::from_millis(50)) {
            Ok(Told::Shown) => {
                shown_at = Some(Instant::now());
                say(session, Say::On);
                say(session, Say::Plan(plan, auto.why()));
                if duo_wifi::should_ask() {
                    say(session, Say::Wifi("ask"));
                }
            }
            Ok(Told::NeedKey) => running.need_key_frame(),
            Ok(Told::PiledUp) => {
                too_slow += 1;
                piled_up = true;
                running.need_key_frame();
            }
            Ok(Told::Poor(p)) => say(session, Say::Poor(p)),
            Ok(Told::SessionGone) => return Ok(Next::Over),
            Ok(Told::CantDecode) => {
                if waiting && auto.can_undo() {
                    *carried = Some(cursor.carry());
                }
                return Err(other("The picture can't be decoded here".into()));
            }
            Ok(Told::Ended(n)) => {
                let at_end = cursor.carry();
                // Its screen went away with the old size.
                if let Some((next, _)) = change {
                    *carried = Some(at_end);
                    return Ok(Next::Changed(next));
                }
                if waiting && auto.can_undo() {
                    *carried = Some(at_end);
                }
                return Err(match n {
                    0 => other("Sunshine ended the picture".into()),
                    n => Failed::Stream(Error::Stream("the connection was lost".into(), n)),
                });
            }
            Err(RecvTimeoutError::Timeout) => {}
            Err(RecvTimeoutError::Disconnected) => return Ok(Next::Over),
        }
        if last.elapsed() >= Duration::from_secs(1) {
            let now = running.stats();
            let frames = now.frames - seen.frames;
            let gaps = running.take_gaps();
            seconds += 1;
            if seconds == 3 {
                link.sound.check();
            }
            let mut decode_ms = link.decode_us.load(SeqCst) as f32 / 1000.0;
            let own = direct.on.load(SeqCst).then(|| {
                let (pictures, ms) = direct.take();
                decode_ms = ms;
                *link.decoding.lock().unwrap() = format!("{ms:.1}ms GPU");
                let fps = pictures as f32 / last.elapsed().as_secs_f32();
                (display, fps.round() as u32)
            });
            if own.is_none() && link.showing() {
                link.resize(&session.ui_handler, display, &plan);
            }
            *link.monitor.lock().unwrap() = Some(Monitor {
                display,
                direct: own,
                kbytes: (now.bytes - seen.bytes) as f32 / 1024.0 / last.elapsed().as_secs_f32(),
                codec: if h265.load(SeqCst) {
                    CodecFormat::H265
                } else {
                    CodecFormat::H264
                },
            });
            if seconds % 30 == 1 {
                log::info!(
                    "HD: {frames} fps, {} of them new, {} lost and {too_slow} times too slow so far, decoding {}, {} kbit/s, {:.1} ms on the computer, {:.1} ms receiving, {:?} ms round trip",
                    now.fresh - seen.fresh,
                    now.lost,
                    link.decoding.lock().unwrap(),
                    (now.bytes - seen.bytes) * 8 / 1000,
                    (now.host_tenth_ms - seen.host_tenth_ms) as f64 / 10.0 / frames.max(1) as f64,
                    (now.receive_us - seen.receive_us) as f64 / 1000.0 / frames.max(1) as f64,
                    running.round_trip_ms(),
                );
            }
            say_monitor(
                session,
                &(now.fresh - seen.fresh).to_string(),
                &(now.lost - seen.lost).to_string(),
                &format!("{} / {}ms", gaps.made, gaps.arrived),
            );
            if let Some(leaves) = leaving
                .second(gaps.made, gaps.arrived)
                .filter(|_| cfg!(target_os = "ios"))
            {
                log::info!("HD: the Wi-Fi keeps leaving the network, as for AirDrop: {leaves}");
                say(session, Say::Wifi(if leaves { "phone" } else { "stays" }));
            }
            let second = Second {
                frames: frames as _,
                fresh: (now.fresh - seen.fresh) as _,
                lost: (now.lost - seen.lost) as _,
                made: gaps.made,
                arrived: gaps.arrived,
                decode_ms,
                side_by_side: own.is_some(),
                piled_up: std::mem::take(&mut piled_up),
                hidden: link.hidden.load(SeqCst),
            };
            seen = now;
            last = Instant::now();
            let load = auto.load();
            if let Some(why) = auto.second(&second) {
                log::info!("HD: {why:?} after {seconds} s, {second:?}, on with {:?}", auto.plan());
                if why == Why::Slow {
                    let until = self::now() + TOO_MUCH_FOR;
                    change_kept(|k| k.too_much = Some(TooMuch { load, until }));
                }
                *carried = Some(cursor.carry());
                return Ok(Next::Step);
            }
        }
    }
}

/// Its pictures go to the window without RustDesk's help.
#[cfg(any(target_os = "macos", target_os = "ios"))]
fn own_decoder(
    session: &Session<FlutterHandler>,
    display: usize,
    direct: Arc<Direct>,
    tell: Sender<Told>,
) -> duo_vt::Decoder {
    let session = session.clone();
    let tell = Mutex::new(tell);
    let first = AtomicBool::new(true);
    duo_vt::Decoder::new(move |picture, took| {
        session.duo_hd.surface.show(picture);
        session.ui_handler.drawn.frame();
        direct.pictures.fetch_add(1, SeqCst);
        direct.took_us.fetch_add(took.as_micros() as u64, SeqCst);
        if first.swap(false, SeqCst) {
            // Only now, so that there is no gap.
            session.duo_hd.showing.store(true, SeqCst);
            session.ui_handler.drawn.go_away();
            session.ui_handler.duo_texture(display, true);
            session.capture_displays(vec![], vec![], vec![]);
            tell.lock().unwrap().send(Told::Shown).ok();
        }
    })
}

/// RustDesk shows the mouse itself, without the delay of the picture: one in the
/// picture as well would trail behind it. But when a game has the mouse, ours is
/// hidden, and the one in the picture is the only one.
///
/// Sunshine can only be told to change it, not asked how it is. What still runs
/// there tells: whoever hid the pointer ends the app "Desktop" only after showing
/// it again, and a Sunshine that was restarted runs nothing and shows it.
struct Cursor<'a> {
    stream: &'a Stream,
    id: String,
    shown: bool,
    at_end: AtEnd,
    lost: bool,
}

#[derive(Clone, Copy, Debug, PartialEq)]
struct AtEnd {
    shown: bool,
    ends_app: bool,
}

/// How the pointer is at the start of a stream, and what to leave behind.
/// `carried`: from our own stream right before this one.
fn cursor_at_start(found: Found, left: Option<bool>, carried: Option<AtEnd>) -> (bool, AtEnd) {
    if let Some(at_end) = carried.filter(|_| found != Found::Nothing) {
        return (left.unwrap_or(false), at_end);
    }
    match (found, left) {
        (Found::Nothing, _) => (
            true,
            AtEnd {
                shown: true,
                ends_app: true,
            },
        ),
        (Found::Desktop, Some(shown)) => (
            shown,
            AtEnd {
                shown: true,
                ends_app: true,
            },
        ),
        // Another device's, which may be streaming right now.
        (Found::Desktop, None) => (
            false,
            AtEnd {
                shown: false,
                ends_app: false,
            },
        ),
        (Found::Other, left) => (
            left.unwrap_or(true),
            AtEnd {
                shown: true,
                ends_app: false,
            },
        ),
    }
}

impl<'a> Cursor<'a> {
    fn new(stream: &'a Stream, id: String, carried: Option<AtEnd>) -> Self {
        let left = change_kept(|k| k.hosts.get(&id).and_then(|h| h.cursor_left));
        let (shown, at_end) = cursor_at_start(stream.found(), left, carried);
        log::info!("HD: found {:?}, pointer left {left:?}, taken as shown: {shown}", stream.found());
        let mut cursor = Self {
            stream,
            id,
            shown,
            at_end,
            lost: false,
        };
        cursor.show(false);
        cursor.keep(Some(false));
        cursor
    }

    fn show(&mut self, shown: bool) {
        if self.shown != shown {
            self.shown = shown;
            self.stream.toggle_cursor();
            self.keep(Some(shown));
        }
    }

    /// The next stream follows at once: it finds the app still running and the
    /// pointer as it is now.
    fn carry(&mut self) -> AtEnd {
        self.lost = true;
        self.at_end
    }

    fn keep(&self, left: Option<bool>) {
        change_kept(|k| k.hosts.entry(self.id.clone()).or_default().cursor_left = left);
    }
}

impl Drop for Cursor<'_> {
    fn drop(&mut self) {
        // The app that goes on says that the pointer is still hidden.
        self.stream.set_ends_app(!self.lost && self.at_end.ends_app);
        if self.lost {
            return;
        }
        if self.shown != self.at_end.shown {
            self.show(self.at_end.shown);
            // Until it is sent.
            std::thread::sleep(Duration::from_millis(100));
        }
        self.keep(None);
    }
}

/// Game mode can have the mouse and keys.
struct Playing<'a>(&'a duo_input::Input);

impl<'a> Playing<'a> {
    fn new(session: &'a Session<FlutterHandler>, display: usize) -> Self {
        let input = &session.duo_hd.input;
        let handler = session.ui_handler.clone();
        input.set_showing(Some(Box::new(move || handler.duo_display(display))));
        Self(input)
    }
}

impl Drop for Playing<'_> {
    fn drop(&mut self) {
        self.0.set_showing(None);
    }
}

enum Told {
    Shown,
    NeedKey,
    /// The decoder is behind, and needs a key frame as well.
    PiledUp,
    Poor(bool),
    SessionGone,
    CantDecode,
    Ended(i32),
}

/// Gives the picture back to RustDesk.
struct Back<'a> {
    session: &'a Session<FlutterHandler>,
    shown: Shown,
}

impl Drop for Back<'_> {
    fn drop(&mut self) {
        self.session.duo_hd.goes_on.lock().unwrap().take();
        self.session.duo_hd.monitor.lock().unwrap().take();
        say_monitor(self.session, "", "", "");
        self.session.ui_handler.drawn.let_back();
        if self.session.duo_hd.showing.swap(false, SeqCst) {
            let display = self.shown.display;
            self.session
                .duo_hd
                .size_back(&self.session.ui_handler, display);
            self.session
                .capture_displays(vec![], vec![], vec![display as _]);
            self.session.refresh_video(display as _);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_picture_goes_from_one_thread_to_the_next() {
        let link = Arc::new(Link::default());
        let had = link.picture(Duration::ZERO);
        assert!(had.is_some());
        // Not forever.
        assert!(link.picture(Duration::from_millis(30)).is_none());
        let next = {
            let link = link.clone();
            std::thread::spawn(move || link.picture(Duration::from_secs(20)).is_some())
        };
        std::thread::sleep(Duration::from_millis(50));
        assert!(!next.is_finished());
        drop(had);
        assert!(next.join().unwrap());
    }

    #[test]
    fn a_stream_goes_on_while_sunshine_looks_for_the_screen() {
        let ms = Duration::from_millis;
        assert!(!finding_screen(ms(0), ms(400)));
        assert!(finding_screen(ms(0), ms(1400)));
        assert!(finding_screen(ms(1900), ms(3300)));
        // It has found it, or never will.
        assert!(!finding_screen(ms(1900), ms(10)));
        assert!(!finding_screen(ms(2300), ms(3700)));
    }

    #[test]
    fn a_picture_drawn_since() {
        let drawn = Drawn::default();
        let begun = Instant::now();
        assert!(!drawn.since(begun));
        drawn.frame_at(begun);
        assert!(!drawn.since(begun));
        drawn.frame_at(begun + Duration::from_millis(1));
        assert!(drawn.since(begun));
        // The quality monitor's look at it changes nothing.
        drawn.take();
        assert!(drawn.since(begun));
    }

    fn link() -> (Link, Arc<Sink>, std::sync::mpsc::Receiver<MediaData>) {
        let (sender, receiver) = channel();
        let link = Link::default();
        let queue = Arc::new(RwLock::new(crossbeam_queue::ArrayQueue::new(120)));
        let sink = link.add(0, queue, sender);
        (link, sink, receiver)
    }

    #[test]
    fn the_processor_gets_h264_where_it_can() {
        assert!(!h265_on_processor(3024, 1890, true));
        assert!(h265_on_processor(3024, 1890, false));
        assert!(h265_on_processor(5120, 1440, true));
    }

    #[test]
    fn a_chosen_format_counts_where_it_can() {
        assert_eq!(formats(true, true, true, None), (true, true));
        assert_eq!(formats(true, true, false, None), (true, false));
        assert_eq!(formats(true, true, false, Some(true)), (false, true));
        assert_eq!(formats(true, true, true, Some(false)), (true, false));
        assert_eq!(formats(true, false, true, Some(true)), (true, false));
        assert_eq!(formats(false, true, true, Some(false)), (false, true));
    }

    #[test]
    fn starts_with_a_key_frame_and_keeps_the_order() {
        let (link, sink, out) = link();
        let mut feed = Feed::new(0, link.sink(0).unwrap());
        assert_eq!(feed.frame(Codec::H265, false, vec![0]), Fed::Skipped);
        assert_eq!(feed.frame(Codec::H265, true, vec![1]), Fed::Yes);
        assert_eq!(feed.frame(Codec::H265, false, vec![2]), Fed::Yes);
        assert!(matches!(out.recv().unwrap(), MediaData::VideoFrame(f) if f.h265s().frames[0].key));
        assert!(matches!(out.recv().unwrap(), MediaData::VideoQueue));
        let f = sink.queue.read().unwrap().pop().unwrap();
        assert_eq!(f.h265s().frames[0].data[..], [2]);
    }

    #[test]
    fn slow_decoder_means_a_fresh_start_not_a_longer_delay() {
        let (link, sink, _out) = link();
        let mut feed = Feed::new(0, link.sink(0).unwrap());
        feed.frame(Codec::H264, true, vec![0]);
        let t = Instant::now();
        for _ in 0..=MOST_WAITING {
            assert_eq!(feed.frame_at(t, Codec::H264, false, vec![1]), Fed::Yes);
        }
        let late = t + CATCH_UP;
        assert_eq!(
            feed.frame_at(late, Codec::H264, false, vec![1]),
            Fed::NeedKey
        );
        assert_eq!(sink.queue.read().unwrap().len(), 0);
        // Asked for once.
        assert_eq!(feed.frame(Codec::H264, false, vec![1]), Fed::Skipped);
        assert_eq!(feed.frame(Codec::H264, true, vec![1]), Fed::Yes);
        assert_eq!(feed.frame(Codec::H264, false, vec![1]), Fed::Yes);
    }

    #[test]
    fn a_burst_is_caught_up_with() {
        let (link, sink, _out) = link();
        let mut feed = Feed::new(0, link.sink(0).unwrap());
        feed.frame(Codec::H264, true, vec![0]);
        let t = Instant::now();
        for _ in 0..12 {
            assert_eq!(feed.frame_at(t, Codec::H264, false, vec![1]), Fed::Yes);
        }
        // The decoder is through with them; the next burst counts anew.
        while sink.queue.read().unwrap().pop().is_some() {}
        for _ in 0..12 {
            let later = t + CATCH_UP * 2;
            assert_eq!(feed.frame_at(later, Codec::H264, false, vec![1]), Fed::Yes);
        }
        // But not without end.
        let fed: Vec<_> = (0..FAR_TOO_MANY)
            .map(|_| feed.frame_at(t + CATCH_UP * 2, Codec::H264, false, vec![1]))
            .collect();
        assert!(fed.contains(&Fed::NeedKey));
    }

    #[test]
    fn an_old_picture_does_not_take_the_window_back() {
        let d = Drawn::default();
        assert!(!d.is_back());
        d.go_away();
        // RustDesk's decoder had one more.
        assert!(!d.is_back());
        d.let_back();
        assert!(d.is_back());
        // The window is told once.
        assert!(!d.is_back());
    }

    #[test]
    fn counts_what_is_drawn() {
        let (d, t) = (Drawn::default(), Instant::now());
        let at = |ms| t + Duration::from_millis(ms);
        assert_eq!(d.take_at(at(0)), (0, 0));
        for ms in [10, 30, 90, 100] {
            d.frame_at(at(ms));
        }
        assert_eq!(d.take_at(at(200)), (20, 60));
        // The wait goes on over the end of a count.
        d.frame_at(at(1000));
        assert_eq!(d.take_at(at(1200)), (1, 900));
    }

    #[test]
    fn a_closed_session_ends_it() {
        let (link, sink, _out) = link();
        let mut feed = Feed::new(0, link.sink(0).unwrap());
        drop(sink);
        assert_eq!(feed.frame(Codec::H264, true, vec![0]), Fed::SessionGone);
    }

    #[test]
    fn the_pointer_after_what_happened() {
        let start = |found, left| {
            let (shown, end) = cursor_at_start(found, left, None);
            (shown, end.shown, end.ends_app)
        };
        // Sunshine was restarted, also after it was left hidden.
        assert_eq!(start(Found::Nothing, None), (true, true, true));
        assert_eq!(start(Found::Nothing, Some(false)), (true, true, true));
        // We were cut off, once while a game had the mouse.
        assert_eq!(start(Found::Desktop, Some(false)), (false, true, true));
        assert_eq!(start(Found::Desktop, Some(true)), (true, true, true));
        // Another device was cut off, or is there now.
        assert_eq!(start(Found::Desktop, None), (false, false, false));
        // Somebody's game isn't ended.
        assert_eq!(start(Found::Other, None), (true, true, false));
        assert_eq!(start(Found::Other, Some(false)), (false, true, false));
        // Our own stream went on with another plan. What it was to leave stays,
        // also another device's app, unless Sunshine was restarted meanwhile.
        let others = AtEnd {
            shown: false,
            ends_app: false,
        };
        assert_eq!(
            cursor_at_start(Found::Desktop, Some(false), Some(others)),
            (false, others)
        );
        assert_eq!(
            cursor_at_start(Found::Desktop, Some(true), Some(others)),
            (true, others)
        );
        assert!(cursor_at_start(Found::Nothing, Some(false), Some(others)).0);
    }

    #[test]
    fn addresses() {
        let usual = usual_port();
        assert_eq!(split_port("pc.local"), ("pc.local", usual));
        assert_eq!(split_port("192.168.0.5:48989"), ("192.168.0.5", 48989));
        assert_eq!(split_port("fe80::1"), ("fe80::1", usual));
        assert_eq!(split_port("[fe80::1]:48989"), ("fe80::1", 48989));
        assert_eq!(split_port("pc:x"), ("pc", usual));
    }

    #[test]
    fn a_wifi_that_keeps_leaving_is_told_once() {
        let mut l = Leaving::default();
        // AirDrop's pauses, as measured on the owner's MacBook.
        let said: Vec<_> = (0..30).map(|_| l.second(9, 105)).collect();
        assert_eq!(said.iter().flatten().count(), 1);
        assert_eq!(said[Leaving::MANY as usize - 1], Some(true));
        // AirDrop was turned off.
        let said: Vec<_> = (0..30).filter_map(|_| l.second(9, 45)).collect();
        assert_eq!(said, [false]);
        // Short hitches, a pause now and then, and a computer that is slow itself.
        let mut l = Leaving::default();
        let mut leaves = |made, arrived| l.second(made, arrived) == Some(true);
        assert!(!(0..60).any(|i| leaves(9, if i % 5 == 0 { 105 } else { 45 })));
        assert!(!(0..60).any(|_| leaves(100, 105)));
    }

    #[test]
    fn the_sunshine_just_for_us_goes_first() {
        // Without the port where it is this build's usual one.
        let at = |name: &str, port: u16| match port == usual_port() {
            true => name.to_owned(),
            false => format!("{name}:{port}"),
        };
        let (own, other) = (OWN_PORT, duo_stream::DEFAULT_PORT);
        let places = || vec!["10.0.0.5".to_owned(), "pc.local".to_owned()];
        let mut kept = KeptHost {
            address: "10.0.0.5".into(),
            ..Default::default()
        };
        assert_eq!(
            with_ports(places(), &kept),
            [
                at("10.0.0.5", own),
                at("10.0.0.5", other),
                at("pc.local", own),
                at("pc.local", other)
            ]
        );
        kept.cert = "paired".into();
        assert_eq!(with_ports(places(), &kept), ["10.0.0.5", "pc.local"]);
        for port in [own, other] {
            kept.address = format!("10.0.0.5:{port}");
            assert_eq!(
                with_ports(places(), &kept),
                [at("10.0.0.5", port), at("pc.local", port)]
            );
        }
        kept.address = "10.0.0.5:5000".into();
        assert_eq!(
            with_ports(vec!["fe80::1".into()], &kept),
            ["[fe80::1]:5000"]
        );
    }
}
