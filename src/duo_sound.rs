//! DuoDesk's HD mode: the computer's sound, from Sunshine too. It is Opus like
//! RustDesk's own, so the session's own player plays it, and the button that
//! mutes a session goes on working. RustDesk's sound is left out meanwhile, and
//! stays when Sunshine sends none.

use crate::client::{MediaData, MediaSender};
use base::message_proto::{AudioFormat, AudioFrame};
use hbb_common::log;
use std::sync::{Arc, Mutex, Weak};

/// The session's connection owns it, so its player ends with it.
pub struct Speaker(Mutex<MediaSender>);

impl Speaker {
    fn send(&self, data: MediaData) {
        self.0.lock().unwrap().send(data).ok();
    }
}

#[derive(Default)]
struct State {
    speaker: Weak<Speaker>,
    /// RustDesk says it once, so it is kept for the way back.
    rustdesk: Option<AudioFormat>,
    playing: bool,
    /// What the player plays while that is so.
    format: Option<AudioFormat>,
    /// Another stream follows at once, so it stays Sunshine's turn in between.
    held: bool,
    /// The stream that runs has sent sound.
    heard: bool,
    /// RustDesk's comes through Sunshine's player for now.
    filling: bool,
}

/// The player fades over to what comes next. Linux has RustDesk's older player.
fn turn() {
    #[cfg(not(target_os = "linux"))]
    crate::duo_steady::turn();
}

#[derive(Default, Clone)]
pub struct Sound(Arc<Mutex<State>>);

impl Sound {
    /// A new connection.
    pub fn add(&self, sender: MediaSender) -> Arc<Speaker> {
        let speaker = Arc::new(Speaker(Mutex::new(sender)));
        *self.0.lock().unwrap() = State {
            speaker: Arc::downgrade(&speaker),
            ..Default::default()
        };
        speaker
    }

    /// RustDesk's sound is about to come like this. Whether it is left out.
    pub fn keep(&self, format: &AudioFormat) -> bool {
        let mut s = self.0.lock().unwrap();
        s.rustdesk = Some(format.clone());
        s.playing
    }

    /// Some of RustDesk's sound has come. Whether it is left out, since Sunshine's
    /// is the one to hear. It fills the second between two streams: where it stops
    /// itself with the computer's old screen, none comes.
    pub fn playing(&self) -> bool {
        let mut s = self.0.lock().unwrap();
        if s.playing && s.held && !s.heard && s.rustdesk.is_some() {
            // The same player takes both if it can: a new one would click.
            if s.rustdesk == s.format {
                if !std::mem::replace(&mut s.filling, true) {
                    turn();
                }
                return false;
            }
            s.give_back();
        }
        s.playing
    }

    /// While one stream follows another, so that the player isn't started anew.
    pub fn hold(&self) -> Hold {
        let mut s = self.0.lock().unwrap();
        s.held = true;
        Hold {
            speaker: s.speaker.clone(),
            sound: self.clone(),
        }
    }

    /// The stream has run for a while. If it has no sound after all, RustDesk's.
    pub fn check(&self) {
        let mut s = self.0.lock().unwrap();
        if !s.heard {
            s.give_back();
        }
    }

    /// For one stream.
    pub fn player(&self) -> Player {
        Player {
            speaker: self.0.lock().unwrap().speaker.clone(),
            sound: self.clone(),
            format: None,
        }
    }
}

impl State {
    fn give_back(&mut self) {
        self.filling = false;
        if !std::mem::take(&mut self.playing) {
            return;
        }
        if let (Some(format), Some(speaker)) = (self.rustdesk.clone(), self.speaker.upgrade()) {
            speaker.send(MediaData::AudioFormat(format));
        }
    }
}

pub struct Hold {
    speaker: Weak<Speaker>,
    sound: Sound,
}

impl Drop for Hold {
    fn drop(&mut self) {
        let mut s = self.sound.0.lock().unwrap();
        // Not that of the next connection.
        if s.speaker.ptr_eq(&self.speaker) {
            s.held = false;
            s.give_back();
        }
    }
}

pub struct Player {
    speaker: Weak<Speaker>,
    sound: Sound,
    format: Option<AudioFormat>,
}

impl Player {
    pub fn format(&mut self, rate: u32, channels: u32) {
        self.format = Some(AudioFormat {
            sample_rate: rate,
            channels,
            ..Default::default()
        });
    }

    pub fn frame(&mut self, data: Vec<u8>, muted: bool) {
        let Some(speaker) = self.speaker.upgrade() else {
            return;
        };
        if let Some(format) = self.format.take() {
            let mut s = self.sound.0.lock().unwrap();
            if !s.speaker.ptr_eq(&self.speaker) {
                return;
            }
            s.heard = true;
            if std::mem::take(&mut s.filling) {
                turn();
            }
            // It goes on where it is: a new player would click.
            if !s.playing || s.format.as_ref() != Some(&format) {
                s.playing = true;
                s.format = Some(format.clone());
                log::info!("HD: Sunshine's sound");
                speaker.send(MediaData::AudioFormat(format));
            }
        }
        if !muted {
            speaker.send(MediaData::AudioFrame(Box::new(AudioFrame {
                data: data.into(),
                ..Default::default()
            })));
        }
    }
}

impl Drop for Player {
    fn drop(&mut self) {
        let mut s = self.sound.0.lock().unwrap();
        // Not that of the next connection.
        if !s.speaker.ptr_eq(&self.speaker) {
            return;
        }
        s.heard = false;
        if !s.held {
            s.give_back();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::mpsc::{channel, Receiver};

    fn format(sample_rate: u32) -> AudioFormat {
        AudioFormat {
            sample_rate,
            channels: 2,
            ..Default::default()
        }
    }

    fn heard(out: &Receiver<MediaData>) -> Vec<u32> {
        out.try_iter()
            .map(|d| match d {
                MediaData::AudioFormat(f) => f.sample_rate,
                MediaData::AudioFrame(f) => f.data[0] as u32,
                _ => panic!(),
            })
            .collect()
    }

    #[test]
    fn takes_over_with_the_first_sound_and_gives_back() {
        let (sender, out) = channel();
        let sound = Sound::default();
        let _speaker = sound.add(sender);
        assert!(!sound.keep(&format(24000)));
        let mut player = sound.player();
        player.format(48000, 2);
        // Sunshine may have none.
        assert!(!sound.playing());
        player.frame(vec![1], false);
        assert!(sound.playing());
        player.frame(vec![2], true);
        player.frame(vec![3], false);
        assert_eq!(heard(&out), [48000, 1, 3]);
        assert!(sound.keep(&format(16000)));
        drop(player);
        assert!(!sound.playing());
        assert_eq!(heard(&out), [16000]);
    }

    #[test]
    fn stays_while_one_stream_follows_another() {
        let (sender, out) = channel();
        let sound = Sound::default();
        let _speaker = sound.add(sender);
        sound.keep(&format(24000));
        let hold = sound.hold();
        for n in [1, 2] {
            let mut player = sound.player();
            player.format(48000, 2);
            player.frame(vec![n], false);
            sound.check();
        }
        assert_eq!(heard(&out), [48000, 1, 2]);
        // The next has none.
        let mut player = sound.player();
        player.format(48000, 2);
        sound.check();
        assert_eq!(heard(&out), [24000]);
        // Or it only came late.
        player.frame(vec![3], false);
        assert_eq!(heard(&out), [48000, 3]);
        assert!(sound.playing());
        drop(player);
        assert!(heard(&out).is_empty());
        drop(hold);
        assert!(!sound.playing());
        assert_eq!(heard(&out), [24000]);
    }

    #[test]
    fn rustdesk_fills_the_time_between_two_streams() {
        for rate in [48000, 24000] {
            let (sender, out) = channel();
            let sound = Sound::default();
            let _speaker = sound.add(sender);
            sound.keep(&format(rate));
            let _hold = sound.hold();
            let mut player = sound.player();
            player.format(48000, 2);
            player.frame(vec![1], false);
            assert!(sound.playing());
            drop(player);
            // RustDesk's comes, and a player of its own only if it has to.
            assert!(!sound.playing());
            assert!(!sound.playing());
            let mut player = sound.player();
            player.format(48000, 2);
            assert!(!sound.playing());
            player.frame(vec![2], false);
            assert!(sound.playing());
            let told = heard(&out);
            match rate {
                48000 => assert_eq!(told, [48000, 1, 2]),
                _ => assert_eq!(told, [48000, 1, 24000, 48000, 2]),
            }
        }
    }

    #[test]
    fn leaves_the_next_connection_alone() {
        let (old, new) = (channel(), channel());
        let sound = Sound::default();
        let first = sound.add(old.0);
        let mut player = sound.player();
        player.format(48000, 2);
        player.frame(vec![1], false);
        let _second = sound.add(new.0);
        assert!(!sound.playing());
        player.frame(vec![2], false);
        drop(first);
        player.frame(vec![3], false);
        drop(player);
        assert!(heard(&new.1).is_empty());
        assert_eq!(heard(&old.1), [48000, 1, 2]);
    }
}
