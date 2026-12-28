//! One running stream. moonlight-common-c keeps its state in globals, so there is
//! one per process, and its calls come without a word on whose they are.

use crate::{
    crypto::random,
    host::{Host, Identity, Info, Launch},
    Error, Result,
};
use std::{
    ffi::{CStr, CString},
    os::raw::{c_char, c_int, c_uchar, c_uint, c_ulonglong},
    sync::{
        atomic::{AtomicBool, Ordering::SeqCst},
        Arc, Mutex,
    },
};

extern "C" {
    fn duo_start(
        address: *const c_char,
        app_version: *const c_char,
        gfe_version: *const c_char,
        session_url: *const c_char,
        codecs: c_int,
        width: c_int,
        height: c_int,
        fps: c_int,
        kbps: c_int,
        formats: c_int,
        slices: c_int,
        key: *const c_uchar,
        iv: *const c_uchar,
    ) -> c_int;
    fn duo_stop();
    fn duo_interrupt();
    fn duo_need_key_frame();
    fn duo_toggle_cursor();
    fn duo_rtt_ms() -> c_int;
    fn duo_stage_name(stage: c_int) -> *const c_char;
    fn duo_launch_query() -> *const c_char;
}

// Limelight.h
const H264: c_int = 0x1;
const H265: c_int = 0x100;

/// A pause that one can see, in ms.
const PAUSE: u32 = 30;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Codec {
    H264,
    H265,
}

#[derive(Clone, Debug)]
pub struct Settings {
    pub width: u32,
    pub height: u32,
    pub fps: u32,
    pub kbps: u32,
    /// Which of the two this device decodes.
    pub h264: bool,
    pub h265: bool,
    /// Leave the sound on the computer's speakers.
    pub sound_there: bool,
    /// Parts of a picture that can be decoded side by side: for decoding in
    /// software, 1 for hardware.
    pub slices: u32,
}

/// What happened. Video and sound come on their own threads and must not be
/// held up; the bytes are the receiver's to keep.
#[derive(Debug)]
pub enum Event {
    Video {
        codec: Codec,
        key: bool,
        data: Vec<u8>,
    },
    SoundFormat {
        rate: u32,
        channels: u32,
    },
    Sound(Vec<u8>),
    /// For a controller's two motors, the slow and the fast one. 0: still.
    Rumble {
        pad: u8,
        low: u16,
        high: u16,
    },
    /// The connection got too poor for these settings, or good again.
    Poor(bool),
    /// The other side or the network ended it. 0: on purpose.
    Ended(i32),
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Stats {
    pub frames: u64,
    /// Those with a picture of their own. While nothing changes on the screen,
    /// Sunshine sends the last one again, without a time for its capture.
    pub fresh: u64,
    /// Never got here whole, or were left out until the next key frame.
    pub lost: u64,
    pub bytes: u64,
    /// Capture and encoding on the computer, where it says so: the sum of all frames.
    pub host_tenth_ms: u64,
    /// From a frame's first packet to its last.
    pub receive_us: u64,
}

/// The longest time between two frames, in ms: as the computer made them, and
/// as they got here. A pause that is only in the second comes from the network.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Gaps {
    pub made: u32,
    pub arrived: u32,
}

#[derive(Default)]
struct Pace {
    /// In 1/90 ms on the computer's clock, and in us on ours.
    last: Option<(u32, u64)>,
    longest: Gaps,
}

impl Pace {
    /// The gap before this frame.
    fn frame(&mut self, made: u32, arrived_us: u64) -> Gaps {
        let Some((m, a)) = self.last.replace((made, arrived_us)) else {
            return Gaps::default();
        };
        let gap = Gaps {
            // Backwards is no gap, and the clock starts over at some point.
            made: (made.wrapping_sub(m) as i32).max(0) as u32 / 90,
            arrived: (arrived_us.saturating_sub(a) / 1000) as u32,
        };
        self.longest.made = self.longest.made.max(gap.made);
        self.longest.arrived = self.longest.arrived.max(gap.arrived);
        gap
    }
}

type Handler = Arc<dyn Fn(Event) + Send + Sync>;

#[derive(Default)]
struct Current {
    last_number: Option<c_int>,
    pace: Pace,
    handler: Option<Handler>,
    codec: Option<Codec>,
    stats: Stats,
    failed: Option<(c_int, c_int)>,
}

/// From before duo_start until after duo_stop.
static BUSY: AtomicBool = AtomicBool::new(false);
/// moonlight-common-c wants its calls to start and stop one after another.
static CALLS: Mutex<()> = Mutex::new(());
static CURRENT: Mutex<Option<Current>> = Mutex::new(None);

fn with<T>(f: impl FnOnce(&mut Current) -> T) -> Option<T> {
    CURRENT.lock().unwrap().as_mut().map(f)
}

fn tell(e: Event) {
    // Not under the lock: the receiver may ask for our stats.
    if let Some(Some(h)) = with(|c| c.handler.clone()) {
        h(e);
    }
}

pub struct Stream {
    host: Host,
    me: Identity,
    info: Info,
    /// We started the app there, so we end it.
    found: Found,
    ends_app: AtomicBool,
}

/// What ran in Sunshine when a stream started. An app goes on after a stream that
/// was cut off, but not after a restart of Sunshine.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Found {
    Nothing,
    Desktop,
    Other,
}

impl Stream {
    /// Takes until the first packets are on their way: seconds.
    /// `go_on` is asked in between; `interrupt` ends the wait for the network.
    pub fn start(
        host: &Host,
        me: &Identity,
        settings: &Settings,
        go_on: impl Fn() -> bool,
        handler: impl Fn(Event) + Send + Sync + 'static,
    ) -> Result<Self> {
        if BUSY.swap(true, SeqCst) {
            return Err(Error::Busy);
        }
        let result = Self::start_now(host, me, settings, go_on, Arc::new(handler));
        if result.is_err() {
            *CURRENT.lock().unwrap() = None;
            BUSY.store(false, SeqCst);
        }
        result
    }

    fn start_now(
        host: &Host,
        me: &Identity,
        s: &Settings,
        go_on: impl Fn() -> bool,
        handler: Handler,
    ) -> Result<Self> {
        let info = host.info(me)?;
        if !info.paired {
            return Err(Error::NotPaired);
        }
        let apps = host.apps(me, &info)?;
        // "Desktop" comes with Sunshine. Without it the first app also shows the
        // screen, but starts something there, so say what is missing instead.
        let app = match apps.iter().find(|a| a.name == "Desktop") {
            Some(a) => a.id,
            None if info.running != 0 => info.running,
            None => {
                return Err(Error::Other(
                    "Sunshine has no app called \"Desktop\"".into(),
                ))
            }
        };
        let found = match info.running {
            0 => Found::Nothing,
            r if apps.iter().any(|a| a.id == r && a.name == "Desktop") => Found::Desktop,
            _ => Found::Other,
        };
        let formats = [(s.h264, H264), (s.h265, H265)]
            .iter()
            .filter(|f| f.0)
            .fold(0, |all, f| all | f.1);
        if formats == 0 {
            return Err(Error::Other(
                "This device can't decode H.264 or H.265".into(),
            ));
        }

        let mut key = [0; 16];
        let mut id = [0; 4];
        random(&mut key);
        random(&mut id);
        let mut iv = [0; 16];
        iv[..4].copy_from_slice(&id);
        let launch = Launch {
            app,
            width: s.width,
            height: s.height,
            fps: s.fps,
            sound_there: s.sound_there,
            key,
            key_id: i32::from_be_bytes(id),
        };
        let extra = unsafe { CStr::from_ptr(duo_launch_query()) }.to_string_lossy();
        if !go_on() {
            return Err(Error::Other("Stopped".into()));
        }
        let url = host.launch(me, &info, &launch, &extra)?;
        let stream = Self {
            host: host.clone(),
            me: me.clone(),
            found,
            ends_app: AtomicBool::new(found == Found::Nothing),
            info,
        };

        *CURRENT.lock().unwrap() = Some(Current {
            handler: Some(handler),
            ..Default::default()
        });
        let c = |s: &str| CString::new(s).map_err(|e| Error::Other(e.to_string()));
        let (address, version, gfe, url) = (
            c(&stream.host.address)?,
            c(&stream.info.app_version)?,
            c(&stream.info.gfe_version)?,
            c(&url)?,
        );
        let error = if go_on() {
            let _one = CALLS.lock().unwrap();
            unsafe {
                duo_start(
                    address.as_ptr(),
                    version.as_ptr(),
                    gfe.as_ptr(),
                    if url.as_bytes().is_empty() {
                        std::ptr::null()
                    } else {
                        url.as_ptr()
                    },
                    stream.info.codecs as _,
                    s.width as _,
                    s.height as _,
                    s.fps as _,
                    s.kbps as _,
                    formats,
                    s.slices as _,
                    key.as_ptr(),
                    iv.as_ptr(),
                )
            }
        } else {
            -1
        };
        if error != 0 {
            let stage = with(|c| c.failed).flatten();
            stream.quit_app();
            // Its own drop would stop a connection that isn't there.
            std::mem::forget(stream);
            return Err(match stage {
                Some((stage, n)) => {
                    let name = unsafe { CStr::from_ptr(duo_stage_name(stage)) };
                    Error::Stream(name.to_string_lossy().into(), n)
                }
                None => Error::Stream("stopped".into(), error),
            });
        }
        crate::input::set_ready(true);
        Ok(stream)
    }

    /// Ends a start that is still waiting for the network, from another thread.
    pub fn interrupt() {
        if BUSY.load(SeqCst) {
            unsafe { duo_interrupt() }
        }
    }

    pub fn need_key_frame(&self) {
        unsafe { duo_need_key_frame() }
    }

    pub fn found(&self) -> Found {
        self.found
    }

    /// Whether the end of this stream also ends the app on the computer. At first
    /// only if this stream started it.
    pub fn set_ends_app(&self, ends: bool) {
        self.ends_app.store(ends, SeqCst);
    }

    /// Whether Sunshine draws the mouse into the picture: its shortcut
    /// Ctrl+Alt+Shift+N. It can't be asked, begins with yes when Sunshine starts,
    /// and stays as it was left when the stream ends.
    pub fn toggle_cursor(&self) {
        unsafe { duo_toggle_cursor() }
    }

    /// To the computer and back.
    pub fn round_trip_ms(&self) -> Option<u32> {
        u32::try_from(unsafe { duo_rtt_ms() }).ok()
    }

    /// Since the last call.
    pub fn take_gaps(&self) -> Gaps {
        with(|c| std::mem::take(&mut c.pace.longest)).unwrap_or_default()
    }

    pub fn stats(&self) -> Stats {
        with(|c| c.stats).unwrap_or_default()
    }

    fn quit_app(&self) {
        if self.ends_app.load(SeqCst) {
            if let Err(e) = self.host.quit(&self.me, &self.info) {
                log::warn!("Sunshine did not end the stream's app: {e}");
            }
        }
    }
}

impl Drop for Stream {
    fn drop(&mut self) {
        crate::input::set_ready(false);
        // Nothing more to the receiver, even while the threads end.
        with(|c| c.handler = None);
        {
            let _one = CALLS.lock().unwrap();
            unsafe { duo_stop() }
        }
        *CURRENT.lock().unwrap() = None;
        self.quit_app();
        BUSY.store(false, SeqCst);
    }
}

#[no_mangle]
unsafe extern "C" fn duo_on_log(line: *const c_char) {
    log::debug!(
        "moonlight: {}",
        CStr::from_ptr(line).to_string_lossy().trim_end()
    );
}

#[no_mangle]
extern "C" fn duo_on_stage(stage: c_int, error: c_int) {
    with(|c| c.failed = Some((stage, error)));
}

#[no_mangle]
extern "C" fn duo_on_started() {
    log::info!("moonlight: connected");
}

#[no_mangle]
extern "C" fn duo_on_ended(error: c_int) {
    tell(Event::Ended(error));
}

#[no_mangle]
extern "C" fn duo_on_poor(poor: c_int) {
    tell(Event::Poor(poor != 0));
}

#[no_mangle]
extern "C" fn duo_on_video_setup(format: c_int, width: c_int, height: c_int, fps: c_int) -> c_int {
    let codec = match format {
        H264 => Codec::H264,
        H265 => Codec::H265,
        _ => return -1,
    };
    log::info!("moonlight: {codec:?} {width}x{height} at {fps}");
    with(|c| c.codec = Some(codec));
    0
}

#[no_mangle]
unsafe extern "C" fn duo_on_video(
    data: *const c_uchar,
    length: c_int,
    key: c_int,
    first_us: c_ulonglong,
    last_us: c_ulonglong,
    host_tenth_ms: c_int,
    number: c_int,
    made: c_uint,
) -> c_int {
    let data = std::slice::from_raw_parts(data, length as usize).to_vec();
    let codec = with(|c| {
        c.stats.frames += 1;
        c.stats.fresh += (host_tenth_ms > 0) as u64;
        if let Some(last) = c.last_number.replace(number) {
            c.stats.lost += (number - last - 1).max(0) as u64;
        }
        c.stats.bytes += data.len() as u64;
        c.stats.host_tenth_ms += host_tenth_ms as u64;
        c.stats.receive_us += last_us.saturating_sub(first_us);
        let gap = c.pace.frame(made, last_us);
        if gap.arrived >= PAUSE {
            // For finding out what they have in common.
            log::info!(
                "moonlight: frame {number} came after {} ms, made after {}, {} KB in {} ms",
                gap.arrived,
                gap.made,
                data.len() / 1024,
                last_us.saturating_sub(first_us) / 1000
            );
        }
        c.codec
    });
    if let Some(Some(codec)) = codec {
        tell(Event::Video {
            codec,
            key: key != 0,
            data,
        });
    }
    0
}

#[no_mangle]
extern "C" fn duo_on_audio_setup(rate: c_int, channels: c_int, _samples: c_int) -> c_int {
    tell(Event::SoundFormat {
        rate: rate as _,
        channels: channels as _,
    });
    0
}

#[no_mangle]
unsafe extern "C" fn duo_on_audio(data: *const c_uchar, length: c_int) {
    tell(Event::Sound(
        std::slice::from_raw_parts(data, length as usize).to_vec(),
    ));
}

#[no_mangle]
extern "C" fn duo_on_rumble(pad: c_int, low: c_int, high: c_int) {
    tell(Event::Rumble {
        pad: pad as _,
        low: low as _,
        high: high as _,
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tells_where_a_pause_comes_from() {
        let mut p = Pace::default();
        let made = u32::MAX - 700; // The clock starts over on the way.
        p.frame(made, 1_000);
        let network = p.frame(made.wrapping_add(720), 41_000);
        assert_eq!((network.made, network.arrived), (8, 40));
        let computer = p.frame(made.wrapping_add(720 + 3600), 81_000);
        assert_eq!((computer.made, computer.arrived), (40, 40));
        assert_eq!(p.longest, computer);
        p.frame(made, 82_000);
        assert_eq!(p.longest, computer);
    }
}
