//! DuoDesk: keeps the computer's sound steady and in time with the picture.
//!
//! RustDesk's player starts with nothing in reserve. Every packet that comes a
//! little late is a click, and makes all sound after it later, until enough
//! waits (the crackle in the first second). That reserve only ever grows: a stall
//! or a minute in another app can add seconds, and RustDesk leaves up to 0.6
//! seconds alone and looks at more only every 12 seconds.
//!
//! So a dry player gets a short reserve first, and what was never needed for a
//! whole second is dropped.
//!
//! At a fold in HiFi, Sunshine's sound and RustDesk's take turns in one player
//! (duo_sound.rs). Their waves don't meet, which would click: [`turn`].

use ringbuf::{ring_buffer::RbBase, HeapRb, Rb};
use std::sync::{
    atomic::{AtomicUsize, Ordering},
    Mutex,
};

/// Waits before the first sound, and stays after a drop. In milliseconds.
const RESERVE: usize = 60;
/// More than this, all the time, can be heard as late.
const TOO_LATE: usize = 150;
/// From silence to the first sound, so that it doesn't click.
const RISE: usize = 5;

/// The longest that one sound fades into the other.
const FADE: usize = 10;

static TURNS: AtomicUsize = AtomicUsize::new(0);

/// The next packet is from somewhere else: fade over to it.
#[cfg_attr(not(all(feature = "moonlight", feature = "flutter")), allow(dead_code))]
pub fn turn() {
    TURNS.fetch_add(1, Ordering::Release);
}

/// The end of what waits becomes the start of `next`, backwards: so it arrives
/// just where `next` begins, and nothing has to wait for more of either.
fn fade(buffer: &mut HeapRb<f32>, next: &[f32], channels: usize, most: usize) {
    let frames = buffer.occupied_len().min(next.len()).min(most) / channels;
    let from = buffer.occupied_len() - frames * channels;
    for (i, sample) in buffer.iter_mut().skip(from).enumerate() {
        let (frame, channel) = (i / channels, i % channels);
        let new = next[(frames - 1 - frame) * channels + channel];
        *sample += (new - *sample) * (frame + 1) as f32 / frames as f32;
    }
}

#[derive(Default)]
pub struct Steady {
    turns: usize,
    /// The least that waited since we began to count, in samples.
    least: Option<usize>,
    counted: usize,
}

impl Steady {
    /// `next` is about to be put into `buffer`. `drops` tells the player to blend
    /// over what is missing.
    pub fn before(
        &mut self,
        buffer: &Mutex<HeapRb<f32>>,
        drops: &AtomicUsize,
        next: &[f32],
        rate: u32,
        channels: u16,
    ) {
        let channels = channels.max(1) as usize;
        let samples = |ms: usize| rate as usize * ms / 1000 * channels;
        let Ok(mut buffer) = buffer.lock() else {
            return;
        };
        let waiting = buffer.occupied_len();
        let turns = TURNS.load(Ordering::Acquire);
        let turned = std::mem::replace(&mut self.turns, turns) != turns;
        if waiting < channels {
            self.count_anew();
            if let Some(first) = next.get(..channels) {
                let rise = samples(RISE);
                let quiet = std::iter::repeat(0.0).take(samples(RESERVE) - rise);
                let rising = (0..rise).map(|i| {
                    first[i % channels] * (i / channels) as f32 * channels as f32 / rise as f32
                });
                buffer.push_iter(&mut quiet.chain(rising));
            }
            return;
        }
        if turned {
            fade(&mut buffer, next, channels, samples(FADE));
        }
        let least = self.least.map_or(waiting, |l| l.min(waiting));
        self.least = Some(least);
        self.counted += next.len();
        if self.counted < samples(1000) {
            return;
        }
        self.count_anew();
        if least > samples(TOO_LATE) {
            buffer.skip((least - samples(RESERVE)) / channels * channels);
            // While the buffer is ours, as RustDesk does it.
            drops.fetch_add(1, Ordering::Relaxed);
        }
    }

    fn count_anew(&mut self) {
        (self.least, self.counted) = (None, 0);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const RATE: u32 = 48000;
    const MS: usize = 96; // samples, stereo

    /// Plays 10 ms of sound at each of the times (in ms) that it arrives.
    struct Player {
        buffer: Mutex<HeapRb<f32>>,
        drops: AtomicUsize,
        steady: Steady,
        gaps: usize,
        playing: bool,
    }

    impl Player {
        fn new() -> Self {
            Self {
                buffer: Mutex::new(HeapRb::new(3000 * MS)),
                drops: Default::default(),
                steady: Default::default(),
                gaps: 0,
                playing: false,
            }
        }

        fn arrive(&mut self) {
            let next = [0.5; 10 * MS];
            self.steady
                .before(&self.buffer, &self.drops, &next, RATE, 2);
            self.buffer.lock().unwrap().push_slice_overwrite(&next);
        }

        /// The phone asks for 10 ms.
        fn play(&mut self) {
            let mut buffer = self.buffer.lock().unwrap();
            let had = buffer.occupied_len().min(10 * MS);
            buffer.skip(had);
            if had == 10 * MS {
                self.playing = true;
            } else if self.playing {
                self.playing = false;
                self.gaps += 1;
            }
        }

        fn waiting(&self) -> usize {
            self.buffer.lock().unwrap().occupied_len() / MS
        }

        /// `late(n)`: how many ms packet n is late. They stay in order.
        fn run(&mut self, packets: usize, late: impl Fn(usize) -> usize) {
            let mut n = 0;
            for now in 0..packets {
                while n < packets && (0..=n).rev().take(300).all(|i| i + late(i) / 10 <= now) {
                    self.arrive();
                    n += 1;
                }
                self.play();
            }
        }
    }

    #[test]
    fn starts_with_a_reserve_and_no_clicks() {
        let mut p = Player::new();
        p.run(500, |n| [0, 30, 10, 40, 20][n % 5]);
        assert_eq!(p.gaps, 0);
        assert!(p.waiting() <= 80, "{}", p.waiting());
        assert_eq!(p.drops.load(Ordering::Relaxed), 0);
    }

    #[test]
    fn rises_to_the_first_sound() {
        let mut p = Player::new();
        p.arrive();
        let all: Vec<f32> = p.buffer.lock().unwrap().iter().copied().collect();
        assert_eq!(all.len(), (RESERVE + 10) * MS);
        assert_eq!(all[0], 0.0);
        assert!(all.windows(3).all(|w| (w[2] - w[0]).abs() < 0.01));
    }

    #[test]
    fn catches_up_after_a_stall() {
        let mut p = Player::new();
        // Nothing for 0.4 s, then all of it at once: RustDesk would stay late.
        p.run(400, |n| {
            if (100..140).contains(&n) {
                (140 - n) * 10
            } else {
                0
            }
        });
        assert_eq!(p.gaps, 1);
        assert!(p.waiting() <= RESERVE + 10, "{}", p.waiting());
    }

    #[test]
    fn catches_up_after_another_app() {
        let mut p = Player::new();
        p.run(100, |_| 0);
        // iOS doesn't play meanwhile, and then everything comes at once.
        for _ in 0..1000 {
            p.arrive();
        }
        p.run(210, |_| 0);
        assert!(p.waiting() <= RESERVE + 10, "{}", p.waiting());
        assert_eq!(p.gaps, 0);
    }

    #[test]
    fn fades_from_one_sound_to_another() {
        // Two tones that don't meet, in packets like Sunshine's and RustDesk's.
        let tone = |n: usize, hz: f32| -> Vec<f32> {
            (0..n * MS)
                .map(|i| 0.5 * ((i / 2) as f32 * hz * 6.283 / RATE as f32 + 1.5).sin())
                .collect()
        };
        let steepest = |first: usize, second: usize| {
            let mut p = Player::new();
            let mut packet = |next: Vec<f32>| {
                p.steady.before(&p.buffer, &p.drops, &next, RATE, 2);
                p.buffer.lock().unwrap().push_slice_overwrite(&next);
            };
            packet(tone(first, 400.0));
            turn();
            packet(tone(second, 300.0).iter().map(|s| -s).collect());
            let all: Vec<f32> = p.buffer.lock().unwrap().iter().copied().collect();
            // As long as before, and the new one is whole.
            assert_eq!(all.len(), (RESERVE + first + second) * MS);
            assert_eq!(all[all.len() - 1], -tone(second, 300.0)[second * MS - 1]);
            all[RESERVE * MS..]
                .windows(3)
                .map(|w| (w[2] - w[0]).abs())
                .fold(0.0, f32::max)
        };
        for (first, second) in [(5, 10), (10, 5)] {
            // Without it the two would be 1.0 apart where they meet.
            assert!(steepest(first, second) < 0.06);
        }
    }

    #[test]
    fn leaves_what_a_bad_network_needs() {
        let mut p = Player::new();
        // 100 ms late every half second.
        p.run(3000, |n| if n % 50 == 0 { 100 } else { 0 });
        assert!(p.gaps <= 1, "{}", p.gaps);
        assert!(p.waiting() <= 200);
    }
}
