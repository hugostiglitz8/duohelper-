//! Controllers for DuoDesk's Game mode: those connected here, handed to
//! Sunshine, which makes one of its own of each for the games there.
//!
//! Through what the system brings along: GameController on a Mac, XInput on
//! Windows. Nothing yet for Linux.

use duo_stream::input::{self, Pad, PadKind};
use hbb_common::log;
use std::{
    sync::{
        atomic::{AtomicBool, Ordering::SeqCst},
        mpsc::Receiver,
        Arc,
    },
    time::Duration,
};

/// The motors of one controller: the slow one, and the fast one.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Rumble {
    pub pad: u8,
    pub low: u16,
    pub high: u16,
}

/// One that is connected here. `id` stays the same as long as it is.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
struct Here {
    id: usize,
    kind: PadKind,
    rumbles: bool,
    pad: Pad,
}

/// Often enough for a game with 120 pictures a second.
const EVERY: Duration = Duration::from_millis(4);
/// Sunshine takes that many.
const MOST: usize = 16;

/// Runs until it is dropped, and only looks at controllers while Game mode is on.
pub struct Pads(Arc<AtomicBool>);

impl Pads {
    pub fn new(active: impl Fn() -> bool + Send + 'static, rumble: Receiver<Rumble>) -> Self {
        let on = Arc::new(AtomicBool::new(true));
        let go_on = on.clone();
        std::thread::spawn(move || {
            let mut source = system::Source::default();
            let mut there = There::default();
            while go_on.load(SeqCst) {
                let active = active();
                let here = if active { source.read() } else { vec![] };
                there.update(&here, &mut |say| say.send());
                for r in rumble.try_iter() {
                    if let Some(id) = there.id(r.pad) {
                        source.rumble(id, r.low, r.high);
                    }
                }
                if !active {
                    source.still();
                }
                std::thread::sleep(if active { EVERY } else { EVERY * 25 });
            }
            there.update(&[], &mut |say| say.send());
            source.still();
        });
        Self(on)
    }
}

impl Drop for Pads {
    fn drop(&mut self) {
        self.0.store(false, SeqCst);
    }
}

#[derive(Debug, PartialEq)]
enum Say {
    Arrived(u8, u16, PadKind, bool),
    Is(u8, u16, Pad),
}

impl Say {
    fn send(self) {
        match self {
            Say::Arrived(n, all, kind, rumbles) => {
                log::info!("HD: controller {n}: {kind:?}");
                input::pad_arrived(n, all, kind, rumbles)
            }
            Say::Is(n, all, pad) => input::pad(n, all, &pad),
        }
    }
}

/// What Sunshine knows: a controller keeps its number until it is gone.
#[derive(Default)]
struct There([Option<Here>; MOST]);

impl There {
    fn all(&self) -> u16 {
        (0..MOST)
            .filter(|n| self.0[*n].is_some())
            .fold(0, |all, n| all | 1 << n)
    }

    fn id(&self, number: u8) -> Option<usize> {
        self.0.get(number as usize)?.map(|h| h.id)
    }

    fn update(&mut self, here: &[Here], say: &mut impl FnMut(Say)) {
        for n in 0..MOST {
            let Some(old) = self.0[n] else {
                continue;
            };
            match here.iter().find(|h| h.id == old.id) {
                Some(new) if new.pad == old.pad => {}
                Some(new) => {
                    self.0[n] = Some(*new);
                    say(Say::Is(n as _, self.all(), new.pad));
                }
                None => {
                    self.0[n] = None;
                    say(Say::Is(n as _, self.all(), Pad::default()));
                }
            }
        }
        for new in here {
            if self.0.iter().flatten().any(|h| h.id == new.id) {
                continue;
            }
            let Some(n) = self.0.iter().position(|h| h.is_none()) else {
                return;
            };
            self.0[n] = Some(*new);
            say(Say::Arrived(n as _, self.all(), new.kind, new.rumbles));
            say(Say::Is(n as _, self.all(), new.pad));
        }
    }
}

#[cfg(target_os = "macos")]
mod system {
    use super::*;
    use duo_stream::input::pad::*;
    use objc::{
        msg_send,
        rc::autoreleasepool,
        runtime::{Class, Object},
        sel, sel_impl,
    };
    use std::{ffi::CStr, os::raw::c_char};

    type Id = *mut Object;

    #[link(name = "GameController", kind = "framework")]
    extern "C" {}

    #[derive(Default)]
    pub struct Source;

    impl Source {
        pub fn read(&mut self) -> Vec<Here> {
            autoreleasepool(|| unsafe {
                let Some(controllers) = Class::get("GCController") else {
                    return vec![];
                };
                let all: Id = msg_send![controllers, controllers];
                let count: usize = msg_send![all, count];
                (0..count)
                    .filter_map(|n| {
                        let c: Id = msg_send![all, objectAtIndex: n];
                        // A Siri Remote has none.
                        let p: Id = msg_send![c, extendedGamepad];
                        (!p.is_null()).then(|| Here {
                            id: c as usize,
                            kind: kind(c),
                            // The Mac's way to rumble is another one, for later.
                            rumbles: false,
                            pad: pad(p),
                        })
                    })
                    .collect()
            })
        }

        pub fn rumble(&mut self, _id: usize, _low: u16, _high: u16) {}
        pub fn still(&mut self) {}
    }

    unsafe fn kind(c: Id) -> PadKind {
        let name: Id = msg_send![c, productCategory];
        if name.is_null() {
            return PadKind::Unknown;
        }
        let name: *const c_char = msg_send![name, UTF8String];
        if name.is_null() {
            return PadKind::Unknown;
        }
        kind_of(&CStr::from_ptr(name).to_string_lossy())
    }

    unsafe fn pad(p: Id) -> Pad {
        // One that this controller doesn't have is nil, and nil says no.
        let pressed = |b: Id| -> bool {
            if b.is_null() {
                return false;
            }
            let down: objc::runtime::BOOL = msg_send![b, isPressed];
            down != objc::runtime::NO
        };
        let value = |b: Id| -> f32 {
            if b.is_null() {
                return 0.0;
            }
            msg_send![b, value]
        };
        let stick = |s: Id| -> (i16, i16) {
            let x: Id = msg_send![s, xAxis];
            let y: Id = msg_send![s, yAxis];
            (axis(value(x)), axis(value(y)))
        };
        let cross: Id = msg_send![p, dpad];
        let buttons: [(Id, u32); 15] = [
            (msg_send![p, buttonA], A),
            (msg_send![p, buttonB], B),
            (msg_send![p, buttonX], X),
            (msg_send![p, buttonY], Y),
            (msg_send![cross, up], UP),
            (msg_send![cross, down], DOWN),
            (msg_send![cross, left], LEFT),
            (msg_send![cross, right], RIGHT),
            (msg_send![p, buttonMenu], START),
            (msg_send![p, buttonOptions], BACK),
            (msg_send![p, buttonHome], HOME),
            (msg_send![p, leftShoulder], LEFT_SHOULDER),
            (msg_send![p, rightShoulder], RIGHT_SHOULDER),
            (msg_send![p, leftThumbstickButton], LEFT_STICK),
            (msg_send![p, rightThumbstickButton], RIGHT_STICK),
        ];
        Pad {
            buttons: buttons
                .iter()
                .filter(|(b, _)| pressed(*b))
                .fold(0, |all, (_, flag)| all | flag),
            left_trigger: trigger(value(msg_send![p, leftTrigger])),
            right_trigger: trigger(value(msg_send![p, rightTrigger])),
            left: stick(msg_send![p, leftThumbstick]),
            right: stick(msg_send![p, rightThumbstick]),
        }
    }
}

#[cfg(windows)]
mod system {
    use super::*;
    use std::time::Instant;

    #[repr(C)]
    #[derive(Default)]
    struct State {
        packet: u32,
        buttons: u16,
        left_trigger: u8,
        right_trigger: u8,
        left_x: i16,
        left_y: i16,
        right_x: i16,
        right_y: i16,
    }

    #[repr(C)]
    struct Motors {
        low: u16,
        high: u16,
    }

    #[link(name = "xinput")]
    extern "system" {
        fn XInputGetState(user: u32, state: *mut State) -> u32;
        fn XInputSetState(user: u32, motors: *mut Motors) -> u32;
    }

    const PLACES: usize = 4;
    /// Asking for one that isn't there takes Windows long.
    const LOOK_AGAIN: Duration = Duration::from_secs(2);

    #[derive(Default)]
    pub struct Source {
        gone: [Option<Instant>; PLACES],
        rumbling: [bool; PLACES],
    }

    impl Source {
        pub fn read(&mut self) -> Vec<Here> {
            let mut here = vec![];
            for n in 0..PLACES {
                if self.gone[n].map_or(false, |t| t.elapsed() < LOOK_AGAIN) {
                    continue;
                }
                let mut s = State::default();
                if unsafe { XInputGetState(n as _, &mut s) } != 0 {
                    self.gone[n] = Some(Instant::now());
                    continue;
                }
                self.gone[n] = None;
                here.push(Here {
                    id: n,
                    kind: PadKind::Xbox,
                    rumbles: true,
                    pad: Pad {
                        // Moonlight took XInput's numbers for the buttons.
                        buttons: s.buttons as _,
                        left_trigger: s.left_trigger,
                        right_trigger: s.right_trigger,
                        left: (s.left_x, s.left_y),
                        right: (s.right_x, s.right_y),
                    },
                });
            }
            here
        }

        pub fn rumble(&mut self, id: usize, low: u16, high: u16) {
            if id < PLACES {
                self.rumbling[id] = low != 0 || high != 0;
                unsafe { XInputSetState(id as _, &mut Motors { low, high }) };
            }
        }

        pub fn still(&mut self) {
            for n in 0..PLACES {
                if self.rumbling[n] {
                    self.rumble(n, 0, 0);
                }
            }
        }
    }
}

#[cfg(not(any(target_os = "macos", windows)))]
mod system {
    use super::*;

    #[derive(Default)]
    pub struct Source;

    impl Source {
        pub fn read(&mut self) -> Vec<Here> {
            vec![]
        }
        pub fn rumble(&mut self, _id: usize, _low: u16, _high: u16) {}
        pub fn still(&mut self) {}
    }
}

/// Apple's names for them.
#[cfg_attr(not(target_os = "macos"), allow(dead_code))]
fn kind_of(name: &str) -> PadKind {
    if name.contains("Dual") {
        PadKind::PlayStation
    } else if name.contains("Xbox") {
        PadKind::Xbox
    } else if name.contains("Switch") || name.contains("Joy-Con") {
        PadKind::Nintendo
    } else {
        PadKind::Unknown
    }
}

#[cfg_attr(not(target_os = "macos"), allow(dead_code))]
fn axis(v: f32) -> i16 {
    (v.clamp(-1.0, 1.0) * i16::MAX as f32).round() as _
}

#[cfg_attr(not(target_os = "macos"), allow(dead_code))]
fn trigger(v: f32) -> u8 {
    (v.clamp(0.0, 1.0) * u8::MAX as f32).round() as _
}

#[cfg(test)]
mod tests {
    use super::*;

    fn one(id: usize, buttons: u32) -> Here {
        Here {
            id,
            pad: Pad {
                buttons,
                ..Default::default()
            },
            ..Default::default()
        }
    }

    fn update(there: &mut There, here: &[Here]) -> Vec<Say> {
        let mut said = vec![];
        there.update(here, &mut |s| said.push(s));
        said
    }

    #[test]
    fn a_controller_keeps_its_number() {
        let mut there = There::default();
        let still = Pad::default();
        let kind = PadKind::Unknown;
        assert_eq!(
            update(&mut there, &[one(70, 0), one(80, 0)]),
            [
                Say::Arrived(0, 1, kind, false),
                Say::Is(0, 1, still),
                Say::Arrived(1, 3, kind, false),
                Say::Is(1, 3, still),
            ]
        );
        assert_eq!(update(&mut there, &[one(70, 0), one(80, 0)]), []);
        // The first one is gone, the second one goes on.
        let pressed = one(80, 1);
        assert_eq!(
            update(&mut there, &[pressed]),
            [Say::Is(0, 2, still), Say::Is(1, 2, pressed.pad)]
        );
        assert_eq!((there.id(0), there.id(1)), (None, Some(80)));
        assert_eq!(
            update(&mut there, &[pressed, one(90, 0)])[0],
            Say::Arrived(0, 3, kind, false)
        );
        assert_eq!(update(&mut there, &[]).len(), 2);
        assert_eq!(there.all(), 0);
    }

    #[test]
    fn numbers_for_sticks_and_triggers() {
        assert_eq!((axis(-1.0), axis(0.0), axis(1.5)), (-32767, 0, 32767));
        assert_eq!((trigger(0.0), trigger(1.0)), (0, 255));
        assert_eq!(kind_of("DualSense"), PadKind::PlayStation);
        assert_eq!(kind_of("Xbox One"), PadKind::Xbox);
    }

    /// Runs on a Mac and on Windows: the system answers, with or without one.
    #[test]
    fn asks_the_system() {
        let mut source = system::Source::default();
        for h in source.read() {
            println!("{h:?}");
        }
        source.still();
    }
}
