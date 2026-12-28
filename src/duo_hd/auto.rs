//! What HiFi asks Sunshine for: the choices in DuoDesk's HiFi settings, and what
//! Automatic makes of the rest. It begins with the most this device can show, looks
//! at every second of the running stream, and goes one step down when the device
//! doesn't get through with decoding or the network keeps losing pictures.
//!
//! Sunshine can't change a running stream, so each step starts a new one, and the
//! picture stands still for a second or two. That's why it takes several bad
//! seconds, and why the way up again waits until nothing moves on the screen.
//!
//! Only numbers in here: duo_hd.rs does the rest.

/// As often as RustDesk's way of drawing can take it by itself, and the most where
/// the window draws HiFi's pictures or somebody asks for it.
pub const FPS: u32 = 60;
pub const MOST_FPS: u32 = 120;

/// Local options of RustDesk's, set by flutter/lib/duo/duo_hifi_settings.dart.
/// Empty: Automatic.
const RATE: &str = "duo-hifi-rate";
const SIZE: &str = "duo-hifi-size";
const QUALITY: &str = "duo-hifi-quality";
const FORMAT: &str = "duo-hifi-format";

/// Percent of the width and height.
const SIZES: [u32; 3] = [100, 75, 50];
/// Percent of the usual bits.
const BITS: [u32; 3] = [100, 60, 35];

/// The last seconds that count, and how many bad ones among them are too many.
const OF: u32 = 10;
const MANY: u32 = 5;
/// A stream's first seconds say nothing about the rest.
const BEGIN: u32 = 4;
/// So many good seconds before trying what the network couldn't do before; twice
/// as many after each time.
const GOOD: u32 = 180;
/// Nothing moved for so many seconds: nobody notices a new start.
const STILL: u32 = 3;

/// What was chosen by hand. None: Automatic.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Choice {
    fps: Option<u32>,
    size: Option<u32>,
    bits: Option<u32>,
    /// H.265 or H.264.
    pub h265: Option<bool>,
}

impl Choice {
    pub fn read(option: impl Fn(&str) -> String) -> Self {
        let number = |key, of: &[u32]| option(key).parse().ok().filter(|n| of.contains(n));
        Self {
            fps: number(RATE, &[FPS, MOST_FPS]),
            size: number(SIZE, &SIZES),
            bits: match option(QUALITY).as_str() {
                "low" => Some(35),
                "medium" => Some(100),
                "high" => Some(175),
                _ => None,
            },
            h265: match option(FORMAT).as_str() {
                "h264" => Some(false),
                "h265" => Some(true),
                _ => None,
            },
        }
    }

    /// The window can't show more pictures a second than that.
    pub fn at_most(self, fps: u32) -> Self {
        Self {
            fps: self.fps.map(|f| f.min(fps)),
            ..self
        }
    }
}

/// What Sunshine is asked for.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Plan {
    pub width: u32,
    pub height: u32,
    pub fps: u32,
    pub kbps: u32,
}

impl Plan {
    /// Pixels a second: how much there is to decode.
    fn load(&self) -> u64 {
        self.width as u64 * self.height as u64 * self.fps as u64
    }
}

/// About what Moonlight itself takes: 20 Mbit/s for 1080p at 60, 80 for 4K. Twice
/// as many pictures differ less from one another, so they need less than twice.
fn kbps(width: u32, height: u32, fps: u32) -> u32 {
    let share = (width as f64 * height as f64) / (1920.0 * 1080.0) * (fps as f64 / 60.0).sqrt();
    ((share * 20_000.0) as u32).clamp(5_000, 120_000)
}

#[derive(Clone, Copy, Debug, PartialEq)]
struct Level {
    fps: u32,
    size: u32,
    bits: u32,
}

/// Why it isn't at its best, or that it is again.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Why {
    /// This device didn't get through.
    Slow,
    /// The network lost pictures.
    Lossy,
    Better,
}

/// One second of a stream.
#[derive(Clone, Copy, Debug, Default)]
pub struct Second {
    pub frames: u32,
    /// With something new on the screen.
    pub fresh: u32,
    pub lost: u32,
    /// The longest wait between two pictures in ms: as made, and as arrived.
    pub made: u32,
    pub arrived: u32,
    /// For one picture. 0: not known.
    pub decode_ms: f32,
    /// Several pictures are decoded at once, so one may take longer than the time
    /// until the next.
    pub side_by_side: bool,
    /// Pictures piled up and were thrown away.
    pub piled_up: bool,
    /// The window can't be seen: then the system may slow it down.
    pub hidden: bool,
}

/// One bit for each of the last seconds.
#[derive(Default)]
struct Bad(u16);

impl Bad {
    /// True when there were too many.
    fn second(&mut self, bad: bool) -> bool {
        self.0 = (self.0 << 1 | bad as u16) & ((1 << OF) - 1);
        self.0.count_ones() >= MANY
    }
}

pub struct Auto {
    width: u32,
    height: u32,
    choice: Choice,
    /// The window can take a picture of another size than the screen has.
    can_resize: bool,
    level: Level,
    why: Option<Why>,
    /// Where the network brought us down from.
    before: Vec<(Level, Option<Why>)>,
    /// What worked before the last step.
    worked: Option<(Level, Option<Why>)>,
    /// Sunshine didn't take a step, so there are no more.
    settled: bool,
    seconds: u32,
    slow: Bad,
    lossy: Bad,
    good: u32,
    still: u32,
    wait: u32,
}

impl Auto {
    /// `most`: pictures a second that the window shows, where nothing is chosen.
    /// `too_much`: pixels a second that this device didn't manage lately.
    pub fn new(
        (width, height): (u32, u32),
        choice: Choice,
        most: u32,
        can_resize: bool,
        too_much: Option<u64>,
    ) -> Self {
        let mut auto = Self {
            width,
            height,
            choice,
            can_resize,
            level: Level {
                fps: choice.fps.unwrap_or(most),
                size: choice.size.filter(|_| can_resize).unwrap_or(100),
                bits: 100,
            },
            why: None,
            before: Vec::new(),
            worked: None,
            settled: false,
            seconds: 0,
            slow: Bad::default(),
            lossy: Bad::default(),
            good: 0,
            still: 0,
            wait: GOOD,
        };
        while too_much.map_or(false, |t| auto.plan().load() >= t) {
            let Some(level) = auto.lighter() else { break };
            auto.level = level;
            auto.why = Some(Why::Slow);
        }
        auto
    }

    pub fn plan(&self) -> Plan {
        let part = |full: u32| match self.level.size {
            100 => full,
            size => (full * size / 100 & !1).max(2),
        };
        let (width, height, fps) = (part(self.width), part(self.height), self.level.fps);
        let share = self.level.bits * self.choice.bits.unwrap_or(100) / 100;
        Plan {
            width,
            height,
            fps,
            kbps: (kbps(width, height, fps) * share / 100).clamp(2_000, 200_000),
        }
    }

    /// Why it isn't at its best.
    pub fn why(&self) -> Option<Why> {
        self.why
    }

    /// What this device didn't manage, to begin lower the next time.
    pub fn load(&self) -> u64 {
        self.plan().load()
    }

    /// Half the pictures, or fewer pixels: less to decode.
    fn lighter(&self) -> Option<Level> {
        let l = self.level;
        if l.fps > FPS && self.choice.fps.is_none() {
            return Some(Level { fps: FPS, ..l });
        }
        if self.choice.size.is_some() || !self.can_resize {
            return None;
        }
        let size = SIZES.into_iter().find(|s| *s < l.size)?;
        Some(Level { size, ..l })
    }

    /// Fewer bits, which show the least, before anything else.
    fn smaller(&self) -> Option<Level> {
        let l = self.level;
        let bits = BITS.into_iter().find(|b| *b < l.bits);
        match bits {
            Some(bits) if self.choice.bits.is_none() => Some(Level { bits, ..l }),
            _ => self.lighter(),
        }
    }

    /// A new stream has begun.
    pub fn begin(&mut self) {
        self.seconds = 0;
        self.slow = Bad::default();
        self.lossy = Bad::default();
        self.good = 0;
        self.still = 0;
    }

    /// Says when to go on with another plan.
    pub fn second(&mut self, s: &Second) -> Option<Why> {
        self.seconds += 1;
        if self.settled || s.hidden || self.seconds <= BEGIN {
            return None;
        }
        // The Wi-Fi left the network for a moment, as it does for AirDrop. Then
        // pictures come late and all at once, however few bits they have.
        let away = s.arrived >= 70 && s.arrived >= s.made.saturating_add(40);
        let pace = 1000.0 / self.level.fps as f32;
        let most = pace * if s.side_by_side { 3.0 } else { 1.1 };
        let slow = !away && (s.piled_up || s.decode_ms > most);
        let part = if away { 20 } else { 5 };
        let lossy = s.lost > 0 && s.lost * 100 >= (s.frames + s.lost) * part;
        self.good = if lossy { 0 } else { self.good + 1 };
        self.still = if s.fresh <= 1 { self.still + 1 } else { 0 };

        let (slow, lossy) = (self.slow.second(slow), self.lossy.second(lossy));
        let now = (self.level, self.why);
        let (next, step) = if let Some(level) = self.lighter().filter(|_| slow) {
            // The network's steps stay: fewer bits are less to decode, too.
            self.before.clear();
            ((level, Some(Why::Slow)), Why::Slow)
        } else if let Some(level) = self.smaller().filter(|_| lossy) {
            self.before.push(now);
            ((level, Some(Why::Lossy)), Why::Lossy)
        } else if self.good >= self.wait && self.still >= STILL {
            let before = self.before.pop()?;
            self.wait *= 2;
            (before, Why::Better)
        } else {
            return None;
        };
        (self.level, self.why) = next;
        self.worked = Some(now);
        Some(step)
    }

    /// Whether there is something to go back to.
    pub fn can_undo(&self) -> bool {
        self.worked.is_some()
    }

    /// Whether this is no longer what it began with.
    pub fn has_stepped(&self) -> bool {
        self.settled || self.can_undo()
    }

    /// The last step didn't work: back to what worked, if there was one.
    pub fn undo(&mut self) -> bool {
        self.settled = true;
        match self.worked.take() {
            Some(worked) => {
                (self.level, self.why) = worked;
                true
            }
            None => false,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const MACBOOK: (u32, u32) = (3024, 1890);

    fn auto(choice: Choice, most: u32) -> Auto {
        Auto::new(MACBOOK, choice, most, true, None)
    }

    fn fine(fps: u32) -> Second {
        Second {
            frames: fps,
            fresh: fps,
            made: 9,
            arrived: 12,
            decode_ms: 2.0,
            ..Default::default()
        }
    }

    /// The first step within so many seconds, and when.
    fn run(auto: &mut Auto, seconds: u32, s: impl Fn(u32) -> Second) -> Option<(u32, Why)> {
        (1..=seconds).find_map(|i| auto.second(&s(i)).map(|why| (i, why)))
    }

    fn asks(auto: &Auto) -> (u32, u32, u32) {
        let p = auto.plan();
        (p.width, p.height, p.fps)
    }

    #[test]
    fn begins_with_what_it_always_asked_for() {
        assert_eq!(kbps(1920, 1080, 60), 20_000);
        assert_eq!(kbps(3840, 2160, 60), 80_000);
        assert_eq!(kbps(2560, 1600, 120), 55_870);
        assert_eq!(kbps(640, 480, 60), 5_000);
        for (w, h, fps) in [(3024, 1890, 120), (3600, 2262, 60), (5120, 2880, 120)] {
            let a = Auto::new((w, h), Choice::default(), fps, true, None);
            let kbps = kbps(w, h, fps);
            let (width, height) = (w, h);
            assert_eq!(a.plan(), Plan { width, height, fps, kbps });
            assert_eq!(a.why(), None);
        }
    }

    #[test]
    fn a_good_stream_is_left_alone() {
        let mut a = auto(Choice::default(), 120);
        assert_eq!(run(&mut a, 3600, |_| fine(120)), None);
        // A Linux PC that decodes on one core, as measured on the owner's: 17 of 16.7 ms.
        let mut a = auto(Choice::default(), 60);
        let s = Second { decode_ms: 17.0, ..fine(60) };
        assert_eq!(run(&mut a, 3600, |_| s), None);
        // Short hitches, and some lost now and then.
        let mut a = auto(Choice::default(), 120);
        let s = |i| Second { arrived: 50, lost: if i % 4 == 0 { 20 } else { 2 }, ..fine(120) };
        assert_eq!(run(&mut a, 3600, s), None);
        // AirDrop's pauses, with the pictures after each all at once.
        let s = Second { arrived: 105, decode_ms: 30.0, lost: 10, side_by_side: true, ..fine(120) };
        assert_eq!(run(&mut a, 3600, |_| s), None);
        // Nobody looks, and macOS gives the app less.
        let s = Second { hidden: true, decode_ms: 90.0, lost: 60, ..fine(120) };
        assert_eq!(run(&mut a, 3600, |_| s), None);
    }

    #[test]
    fn a_slow_device_gets_less_to_decode() {
        let mut a = auto(Choice::default(), 120);
        let busy = Second { decode_ms: 60.0, side_by_side: true, ..fine(120) };
        assert_eq!(run(&mut a, 60, |_| busy), Some((BEGIN + MANY, Why::Slow)));
        assert_eq!(asks(&a), (3024, 1890, 60));
        let bits = a.plan().kbps;
        let mut steps = vec![];
        for _ in 0..4 {
            a.begin();
            steps.push(run(&mut a, 60, |_| busy).map(|_| asks(&a)));
        }
        assert_eq!(steps, [Some((2268, 1416, 60)), Some((1512, 944, 60)), None, None]);
        assert!(a.plan().kbps < bits);
        // It isn't tried again in this session.
        assert_eq!(run(&mut a, 3600, |_| Second { fresh: 0, ..fine(60) }), None);
    }

    #[test]
    fn piling_up_means_slow_without_a_number() {
        let mut a = auto(Choice::default(), 60);
        let s = |i| Second { piled_up: i % 2 == 0, decode_ms: 0.0, ..fine(60) };
        assert!(matches!(run(&mut a, 60, s), Some((_, Why::Slow))));
        assert_eq!(asks(&a), (2268, 1416, 60));
    }

    #[test]
    fn a_poor_network_gets_fewer_bits_first() {
        let mut a = auto(Choice::default(), 120);
        let full = a.plan();
        let poor = Second { lost: 12, ..fine(120) };
        let mut plans = vec![];
        while run(&mut a, 60, |_| poor).is_some() {
            assert_eq!(a.why(), Some(Why::Lossy));
            plans.push(a.plan());
            a.begin();
        }
        assert_eq!(plans[0], Plan { kbps: full.kbps * 60 / 100, ..full });
        assert_eq!(plans[1], Plan { kbps: full.kbps * 35 / 100, ..full });
        assert_eq!((plans[2].width, plans[2].fps), (3024, 60));
        assert_eq!((plans[3].width, plans[4].width, plans.len()), (2268, 1512, 5));
        assert!(plans.windows(2).all(|p| p[1].kbps < p[0].kbps));
    }

    #[test]
    fn up_again_when_nothing_moves_and_less_often_each_time() {
        let mut a = auto(Choice::default(), 120);
        let full = a.plan();
        let poor = |_| Second { lost: 30, ..fine(120) };
        let still = |_| Second { fresh: 0, ..fine(120) };
        run(&mut a, 60, poor);
        a.begin();
        assert_eq!(run(&mut a, 3600, |_| fine(120)), None);
        assert_eq!(run(&mut a, 60, still), Some((STILL, Why::Better)));
        assert_eq!((a.plan(), a.why()), (full, None));
        a.begin();
        run(&mut a, 60, poor);
        a.begin();
        let Some((after, Why::Better)) = run(&mut a, 3600, still) else { panic!() };
        assert_eq!(after, BEGIN + 2 * GOOD);
    }

    #[test]
    fn what_was_chosen_stays() {
        let options = |of: &'static [(&str, &str)]| {
            Choice::read(|key| of.iter().find(|o| o.0 == key).map_or("", |o| o.1).to_owned())
        };
        assert_eq!(options(&[(RATE, "7"), (SIZE, "x"), (QUALITY, ""), (FORMAT, "av1")]), Choice::default());
        let bad = |_| Second { lost: 60, piled_up: true, ..fine(120) };

        let all = options(&[(RATE, "120"), (SIZE, "75"), (QUALITY, "low"), (FORMAT, "h264")]);
        assert_eq!(all.h265, Some(false));
        // Also where Automatic would take 60, and after the device was too slow.
        let mut a = Auto::new(MACBOOK, all, 60, true, Some(1));
        let plan = a.plan();
        assert_eq!((plan.width, plan.height, plan.fps), (2268, 1416, 120));
        assert_eq!(plan.kbps, kbps(2268, 1416, 120) * 35 / 100);
        assert_eq!(run(&mut a, 600, bad), None);

        // The others still adjust.
        let mut a = auto(options(&[(RATE, "120")]), 60);
        run(&mut a, 60, bad);
        assert_eq!(asks(&a), (2268, 1416, 120));
        let mut a = auto(options(&[(SIZE, "100")]), 120);
        run(&mut a, 60, bad);
        assert_eq!(asks(&a), (3024, 1890, 60));
        let a = auto(options(&[(QUALITY, "high")]), 120);
        assert_eq!(a.plan().kbps, kbps(3024, 1890, 120) * 175 / 100);
    }

    #[test]
    fn only_whole_pictures_where_the_window_wants_them() {
        let small = Choice { size: Some(50), ..Default::default() };
        let mut a = Auto::new(MACBOOK, small, 60, false, None);
        assert_eq!(asks(&a), (3024, 1890, 60));
        assert_eq!(run(&mut a, 60, |_| Second { piled_up: true, ..fine(60) }), None);
        // The network's trouble still counts then.
        let s = Second { piled_up: true, lost: 30, ..fine(60) };
        assert!(matches!(run(&mut a, 60, |_| s), Some((_, Why::Lossy))));
    }

    #[test]
    fn begins_lower_after_it_was_too_slow() {
        let tried = auto(Choice::default(), 120).load();
        let a = Auto::new(MACBOOK, Choice::default(), 120, true, Some(tried));
        assert_eq!((asks(&a), a.why()), ((3024, 1890, 60), Some(Why::Slow)));
        // A smaller screen was never too much.
        let a = Auto::new((1920, 1080), Choice::default(), 120, true, Some(tried));
        assert_eq!((asks(&a), a.why()), ((1920, 1080, 120), None));
    }

    #[test]
    fn a_step_that_does_not_start_is_the_last() {
        let mut a = auto(Choice::default(), 120);
        let full = a.plan();
        let slow = |_| Second { piled_up: true, ..fine(120) };
        run(&mut a, 60, slow);
        assert!(a.can_undo());
        assert!(a.undo());
        assert_eq!((a.plan(), a.why()), (full, None));
        assert!(!a.can_undo());
        assert!(!a.undo());
        a.begin();
        assert_eq!(run(&mut a, 600, slow), None);
    }

    #[test]
    fn sizes_are_even() {
        for size in SIZES {
            let c = Choice { size: Some(size), ..Default::default() };
            let p = Auto::new((3600, 2262), c, 60, true, None).plan();
            assert_eq!((p.width % 2, p.height % 2), (0, 0));
        }
    }
}
