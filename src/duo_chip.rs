//! DuoDesk: on an iPhone the video chip decodes RustDesk's own picture too, when
//! it comes as H.264 or H.265. RustDesk does that on the processor there, since
//! its FFmpeg for iOS is built without VideoToolbox.
//!
//! Only the decoding is different: the picture ends up where RustDesk puts its
//! own, in the same colors, so everything after it stays as it is. The hook is in
//! `VideoHandler::handle_frame` in client.rs. Whatever goes wrong here, RustDesk's
//! decoder takes over with the next key frame.
#![cfg_attr(not(target_os = "ios"), allow(dead_code))]

use std::time::{Duration, Instant};

/// After that many failures within `FORGIVEN` the processor keeps the picture.
const TRIES: u32 = 3;
const FORGIVEN: Duration = Duration::from_secs(60);
/// The chip failed, like while the app was away: try it again after so long.
const AGAIN: Duration = Duration::from_secs(5);
/// A key frame that was asked for and didn't come is asked for again.
const OVERDUE: Duration = Duration::from_secs(2);

#[derive(Debug, PartialEq)]
enum Do {
    Chip,
    RustDesk,
    /// Leave the frame out and ask for a key frame.
    Ask,
    /// Leave it out: the key frame is on its way.
    Wait,
}

/// Who decodes. That only changes at a key frame: neither decoder can go on where
/// the other one stopped.
#[derive(Default)]
struct Turns {
    chip: bool,
    failures: u32,
    failed: Option<Instant>,
    asked: Option<Instant>,
}

impl Turns {
    fn next(&mut self, now: Instant, key: bool, allowed: bool) -> Do {
        let since = self.failed.map(|t| now.saturating_duration_since(t));
        if since.map_or(false, |s| s >= FORGIVEN) {
            self.failures = 0;
            self.failed = None;
        }
        // Not at once: coming back to the app, the first tries can all fail.
        let rested = since.map_or(true, |s| s >= AGAIN);
        let may = allowed && self.failures < TRIES && rested;
        if key {
            self.asked = None;
            self.chip = may;
        } else if let Some(asked) = self.asked {
            if now.saturating_duration_since(asked) < OVERDUE {
                return Do::Wait;
            }
            return self.ask(now);
        } else if !self.chip && may && self.failures > 0 {
            return self.ask(now);
        }
        if self.chip {
            Do::Chip
        } else {
            Do::RustDesk
        }
    }

    fn ask(&mut self, now: Instant) -> Do {
        self.asked = Some(now);
        Do::Ask
    }

    /// The chip couldn't: what to do with that same frame.
    fn failed(&mut self, now: Instant, key: bool) -> Do {
        self.failures += 1;
        self.failed = Some(now);
        self.chip = false;
        if key {
            Do::RustDesk
        } else {
            self.ask(now)
        }
    }
}

#[cfg(any(target_os = "macos", target_os = "ios"))]
pub use apple::Chip;

#[cfg(any(target_os = "macos", target_os = "ios"))]
mod apple {
    use super::*;
    use crate::duo_vt::{Codec, Decoder};
    use base::message_proto::{video_frame::Union, Chroma, EncodedVideoFrames};
    use hbb_common::{anyhow::anyhow, log, ResultType};
    use scrap::{ImageFormat, ImageRgb};
    use std::{
        ffi::c_void,
        sync::{Arc, Mutex},
    };

    type Ref = *mut c_void;

    #[link(name = "CoreVideo", kind = "framework")]
    extern "C" {
        fn CVPixelBufferRetain(picture: Ref) -> Ref;
        fn CVPixelBufferRelease(picture: Ref);
        fn CVPixelBufferGetWidth(picture: Ref) -> usize;
        fn CVPixelBufferGetHeight(picture: Ref) -> usize;
        fn CVPixelBufferLockBaseAddress(picture: Ref, flags: u64) -> i32;
        fn CVPixelBufferUnlockBaseAddress(picture: Ref, flags: u64) -> i32;
        fn CVPixelBufferGetBaseAddressOfPlane(picture: Ref, plane: usize) -> *const u8;
        fn CVPixelBufferGetBytesPerRowOfPlane(picture: Ref, plane: usize) -> usize;
    }

    const READ_ONLY: u64 = 1;

    struct Picture(Ref);

    /// Handed from VideoToolbox's callback to the video thread, one at a time.
    unsafe impl Send for Picture {}

    impl Drop for Picture {
        fn drop(&mut self) {
            unsafe { CVPixelBufferRelease(self.0) }
        }
    }

    impl Picture {
        /// Like `HwRamDecoderImage::to_fmt` in scrap does it for RustDesk.
        fn copy_to(&self, rgb: &mut ImageRgb) -> Result<(), i32> {
            let convert = match rgb.fmt() {
                ImageFormat::ARGB => scrap::NV12ToARGB,
                ImageFormat::ABGR => scrap::NV12ToABGR,
                _ => return Err(-1),
            };
            unsafe {
                let (w, h) = (
                    CVPixelBufferGetWidth(self.0),
                    CVPixelBufferGetHeight(self.0),
                );
                let align = rgb.align();
                let row = (w * 4 + align - 1) & !(align - 1);
                rgb.w = w;
                rgb.h = h;
                rgb.raw.resize(h * row, 0);
                let status = CVPixelBufferLockBaseAddress(self.0, READ_ONLY);
                if status != 0 {
                    return Err(status);
                }
                let status = convert(
                    CVPixelBufferGetBaseAddressOfPlane(self.0, 0),
                    CVPixelBufferGetBytesPerRowOfPlane(self.0, 0) as _,
                    CVPixelBufferGetBaseAddressOfPlane(self.0, 1),
                    CVPixelBufferGetBytesPerRowOfPlane(self.0, 1) as _,
                    rgb.raw.as_mut_ptr(),
                    row as _,
                    w as _,
                    h as _,
                );
                CVPixelBufferUnlockBaseAddress(self.0, READ_ONLY);
                if status == 0 {
                    Ok(())
                } else {
                    Err(status)
                }
            }
        }
    }

    pub struct Chip {
        turns: Turns,
        decoder: Decoder,
        made: Arc<Mutex<Option<Picture>>>,
    }

    impl Default for Chip {
        fn default() -> Self {
            let made = Arc::new(Mutex::new(None));
            let to = made.clone();
            Self {
                turns: Default::default(),
                decoder: Decoder::one_by_one(move |picture, _| {
                    let picture = Picture(unsafe { CVPixelBufferRetain(picture) });
                    *to.lock().unwrap() = Some(picture);
                }),
                made,
            }
        }
    }

    impl Chip {
        /// `None`: this one is for RustDesk's decoder. Otherwise what
        /// `handle_frame` returns; an error has the caller ask for a key frame.
        pub fn frame(
            &mut self,
            frame: &Option<Union>,
            allowed: bool,
            rgb: &mut ImageRgb,
            chroma: &mut Option<Chroma>,
        ) -> Option<ResultType<bool>> {
            let (codec, frames) = match frame {
                Some(Union::H264s(f)) => (Codec::H264, f),
                Some(Union::H265s(f)) => (Codec::H265, f),
                _ => return None,
            };
            let key = frames.frames.first().map_or(false, |f| f.key);
            let had_it = self.turns.chip;
            let mut what = self.turns.next(Instant::now(), key, allowed);
            if what == Do::Chip {
                match self.decode(codec, frames, rgb) {
                    Ok(()) => {
                        if !had_it {
                            log::info!("{codec:?} {}x{} on the video chip", rgb.w, rgb.h);
                        }
                        *chroma = Some(Chroma::I420);
                        return Some(Ok(true));
                    }
                    Err(e) => {
                        log::warn!("The video chip failed: {e}, key frame: {key}");
                        what = self.turns.failed(Instant::now(), key);
                    }
                }
            }
            match what {
                Do::RustDesk => None,
                Do::Ask => Some(Err(anyhow!("a key frame for the video chip, please"))),
                _ => Some(Ok(false)),
            }
        }

        fn decode(
            &mut self,
            codec: Codec,
            frames: &EncodedVideoFrames,
            rgb: &mut ImageRgb,
        ) -> Result<(), i32> {
            self.made.lock().unwrap().take();
            for f in &frames.frames {
                self.decoder.frame(codec, f.key, &f.data)?;
            }
            let made = self.made.lock().unwrap().take();
            made.ok_or(-1)?.copy_to(rgb)
        }
    }

    #[cfg(test)]
    mod tests {
        use super::*;
        use base::message_proto::EncodedVideoFrame;

        fn message(data: &[u8], key: bool) -> Option<Union> {
            Some(Union::H265s(EncodedVideoFrames {
                frames: vec![EncodedVideoFrame {
                    data: data.to_vec().into(),
                    key,
                    ..Default::default()
                }],
                ..Default::default()
            }))
        }

        #[test]
        fn a_picture_for_rustdesk() {
            let clip = &include_bytes!("duo_vt/blue.h265")[..];
            let starts: Vec<_> = (0..clip.len())
                .filter(|&i| clip[i..].starts_with(&[0, 0, 0, 1, 70]))
                .collect();
            let mut rgb = ImageRgb::new(ImageFormat::ARGB, 64);
            let mut chroma = None;
            let mut chip = Chip::default();
            for (i, &at) in starts.iter().enumerate() {
                let end = starts.get(i + 1).copied().unwrap_or(clip.len());
                let result = chip.frame(
                    &message(&clip[at..end], i == 0),
                    true,
                    &mut rgb,
                    &mut chroma,
                );
                assert!(matches!(result, Some(Ok(true))), "{i}");
                // 0x2040c0, blue first.
                for (is, should) in rgb.raw[..3].iter().zip([0xc0, 0x40, 0x20]) {
                    assert!((*is as i32 - should).abs() <= 4, "{:?}", &rgb.raw[..4]);
                }
            }
            assert_eq!((rgb.w, chroma), (640, Some(Chroma::I420)));
            // Rubbish in a key frame: RustDesk's turn.
            let result = chip.frame(&message(&[0, 0, 0, 1], true), true, &mut rgb, &mut chroma);
            assert!(result.is_none());
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const S: Duration = Duration::from_secs(1);

    #[test]
    fn changes_only_at_a_key_frame() {
        let (mut t, now) = (Turns::default(), Instant::now());
        assert_eq!(t.next(now, false, true), Do::RustDesk);
        assert_eq!(t.next(now, true, true), Do::Chip);
        // Recording begins, which is RustDesk's.
        assert_eq!(t.next(now, false, false), Do::Chip);
        assert_eq!(t.next(now, true, false), Do::RustDesk);
        assert_eq!(t.next(now, false, true), Do::RustDesk);
        assert_eq!(t.next(now, true, true), Do::Chip);
    }

    #[test]
    fn a_failure_in_between_asks_once() {
        let (mut t, now) = (Turns::default(), Instant::now());
        t.next(now, true, true);
        assert_eq!(t.failed(now, false), Do::Ask);
        assert_eq!(t.next(now + S, false, true), Do::Wait);
        assert_eq!(t.next(now + S * 2, false, true), Do::Ask);
        assert_eq!(t.next(now + S * 3, false, true), Do::Wait);
        // RustDesk goes on with the key frame, until the chip has rested.
        assert_eq!(t.next(now + S * 3, true, true), Do::RustDesk);
        assert_eq!(t.next(now + S * 4, true, true), Do::RustDesk);
        assert_eq!(t.next(now + AGAIN, false, true), Do::Ask);
        assert_eq!(t.next(now + AGAIN, true, true), Do::Chip);
        assert_eq!(t.failures, 1);
    }

    #[test]
    fn a_failed_key_frame_goes_to_rustdesk() {
        let (mut t, mut now) = (Turns::default(), Instant::now());
        for i in 1..=TRIES {
            assert_eq!(t.next(now, true, true), Do::Chip);
            assert_eq!(t.failed(now, true), Do::RustDesk);
            assert_eq!(t.next(now + S, false, true), Do::RustDesk);
            now += AGAIN;
            let then = if i < TRIES { Do::Ask } else { Do::RustDesk };
            assert_eq!(t.next(now, false, true), then);
        }
        assert_eq!(t.next(now, true, true), Do::RustDesk);
        assert_eq!(t.next(now + FORGIVEN, true, true), Do::Chip);
    }
}
