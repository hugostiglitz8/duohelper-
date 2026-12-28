//! DuoDesk for Mac and iPhone: HD mode's picture straight from the video chip
//! into the window.
//!
//! RustDesk's own way takes a decoded picture out of the graphics memory, turns
//! it into RGB on one processor core and copies it back: 7 to 10 ms for
//! 2560 x 1600, too much for 120 pictures a second. Here VideoToolbox decodes
//! into buffers that Flutter draws as they are, and several pictures can be on
//! their way at once.
//!
//! The other end is `DuoHdTexture`: in MainFlutterWindow.swift on a Mac, in
//! DuoHdTexture.swift on an iPhone.

#[cfg(any(target_os = "macos", target_os = "ios"))]
pub use apple::Decoder;
#[cfg(feature = "moonlight")]
pub use duo_stream::Codec;
use std::{ffi::c_void, sync::Mutex};

/// Without HD in the app, RustDesk's own picture still needs it: duo_chip.rs.
#[cfg(not(feature = "moonlight"))]
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Codec {
    H264,
    H265,
}

/// Where the pictures go: an object of the window's, and what shows one there.
pub type Show = unsafe extern "C" fn(texture: *mut c_void, picture: *mut c_void);

struct Texture {
    at: usize,
    show: Show,
}

#[derive(Default)]
pub struct Surface {
    texture: Mutex<Option<Texture>>,
    /// How often this device's screen changes in a second.
    hz: Mutex<u32>,
}

impl Surface {
    /// # Safety
    /// `at` stays valid until this is called again, with zeros at the end, and
    /// `show` is a function of the type `Show`.
    pub unsafe fn set(&self, at: usize, show: usize, hz: u32) {
        *self.texture.lock().unwrap() = (at != 0 && show != 0).then(|| Texture {
            at,
            show: std::mem::transmute::<usize, Show>(show),
        });
        *self.hz.lock().unwrap() = hz;
    }

    pub fn is_there(&self) -> bool {
        self.texture.lock().unwrap().is_some()
    }

    pub fn hz(&self) -> u32 {
        *self.hz.lock().unwrap()
    }

    /// Kept locked meanwhile, so that the window can't take the texture away.
    #[cfg_attr(not(any(target_os = "macos", target_os = "ios")), allow(dead_code))]
    pub fn show(&self, picture: *mut c_void) {
        if let Some(t) = &*self.texture.lock().unwrap() {
            unsafe { (t.show)(t.at as _, picture) }
        }
    }
}

/// One frame as VideoToolbox wants it: the parameter sets apart, and the rest
/// with lengths in front instead of start codes.
#[derive(Debug, Default, PartialEq)]
struct Unit {
    sets: Vec<Vec<u8>>,
    picture: Vec<u8>,
}

fn unit(codec: Codec, data: &[u8]) -> Unit {
    let mut u = Unit {
        picture: Vec::with_capacity(data.len() + 16),
        ..Default::default()
    };
    for nal in nals(data) {
        let (is_set, is_delimiter) = match codec {
            Codec::H264 => (matches!(nal[0] & 31, 7 | 8), nal[0] & 31 == 9),
            Codec::H265 => (
                matches!((nal[0] >> 1) & 63, 32..=34),
                (nal[0] >> 1) & 63 == 35,
            ),
        };
        if is_set {
            u.sets.push(nal.to_vec());
        } else if !is_delimiter {
            u.picture.extend((nal.len() as u32).to_be_bytes());
            u.picture.extend(nal);
        }
    }
    u
}

/// What is between the start codes, 0 0 1 or 0 0 0 1.
fn nals(data: &[u8]) -> Vec<&[u8]> {
    let mut starts = Vec::new();
    let mut i = 0;
    while i + 2 < data.len() {
        match data[i + 2] {
            // No start code can begin at any of the three.
            2.. => i += 3,
            1 if data[i] == 0 && data[i + 1] == 0 => {
                starts.push(i + 3);
                i += 3;
            }
            _ => i += 1,
        }
    }
    let ends = starts.iter().skip(1).map(|s| s - 3).chain([data.len()]);
    starts
        .iter()
        .zip(ends)
        .filter_map(|(&start, end)| {
            // No unit ends with a zero: that belongs to the next start code.
            let nal = &data[start..end];
            let len = nal.iter().rposition(|b| *b != 0)? + 1;
            Some(&nal[..len])
        })
        .collect()
}

#[cfg(any(target_os = "macos", target_os = "ios"))]
#[allow(non_upper_case_globals)]
mod apple {
    use super::*;
    use hbb_common::log;
    use std::{
        ptr::{null, null_mut},
        sync::atomic::{AtomicBool, Ordering::SeqCst},
        time::{Duration, Instant},
    };

    type Ref = *mut c_void;

    #[repr(C)]
    #[derive(Clone, Copy)]
    struct CMTime {
        value: i64,
        timescale: i32,
        flags: u32,
        epoch: i64,
    }

    type OnPicture = unsafe extern "C" fn(Ref, Ref, i32, u32, Ref, CMTime, CMTime);

    #[repr(C)]
    struct OutputRecord {
        callback: OnPicture,
        context: Ref,
    }

    #[link(name = "CoreFoundation", kind = "framework")]
    extern "C" {
        static kCFTypeDictionaryKeyCallBacks: c_void;
        static kCFTypeDictionaryValueCallBacks: c_void;
        static kCFBooleanTrue: Ref;
        fn CFDictionaryCreate(
            allocator: Ref,
            keys: *const Ref,
            values: *const Ref,
            count: isize,
            key_callbacks: *const c_void,
            value_callbacks: *const c_void,
        ) -> Ref;
        fn CFNumberCreate(allocator: Ref, kind: isize, value: *const c_void) -> Ref;
        fn CFRelease(what: Ref);
    }

    #[link(name = "CoreVideo", kind = "framework")]
    extern "C" {
        static kCVPixelBufferPixelFormatTypeKey: Ref;
        static kCVPixelBufferIOSurfacePropertiesKey: Ref;
        static kCVPixelBufferMetalCompatibilityKey: Ref;
    }

    #[link(name = "CoreMedia", kind = "framework")]
    extern "C" {
        fn CMVideoFormatDescriptionCreateFromH264ParameterSets(
            allocator: Ref,
            count: usize,
            sets: *const *const u8,
            sizes: *const usize,
            length_size: i32,
            format: *mut Ref,
        ) -> i32;
        fn CMVideoFormatDescriptionCreateFromHEVCParameterSets(
            allocator: Ref,
            count: usize,
            sets: *const *const u8,
            sizes: *const usize,
            length_size: i32,
            extensions: Ref,
            format: *mut Ref,
        ) -> i32;
        fn CMBlockBufferCreateWithMemoryBlock(
            allocator: Ref,
            memory: *mut c_void,
            length: usize,
            block_allocator: Ref,
            block_source: *const c_void,
            offset: usize,
            data_length: usize,
            flags: u32,
            block: *mut Ref,
        ) -> i32;
        fn CMBlockBufferReplaceDataBytes(
            source: *const c_void,
            block: Ref,
            offset: usize,
            length: usize,
        ) -> i32;
        fn CMSampleBufferCreateReady(
            allocator: Ref,
            data: Ref,
            format: Ref,
            samples: isize,
            timings: isize,
            timing: *const c_void,
            sizes: isize,
            size: *const usize,
            sample: *mut Ref,
        ) -> i32;
    }

    #[link(name = "VideoToolbox", kind = "framework")]
    extern "C" {
        static kVTDecompressionPropertyKey_RealTime: Ref;
        static kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder: Ref;
        fn VTDecompressionSessionCreate(
            allocator: Ref,
            format: Ref,
            specification: Ref,
            attributes: Ref,
            output: *const OutputRecord,
            session: *mut Ref,
        ) -> i32;
        fn VTDecompressionSessionCanAcceptFormatDescription(session: Ref, format: Ref) -> u8;
        fn VTDecompressionSessionDecodeFrame(
            session: Ref,
            sample: Ref,
            flags: u32,
            frame: Ref,
            info: *mut u32,
        ) -> i32;
        fn VTDecompressionSessionWaitForAsynchronousFrames(session: Ref) -> i32;
        fn VTDecompressionSessionInvalidate(session: Ref);
        fn VTSessionCopyProperty(session: Ref, key: Ref, allocator: Ref, value: *mut Ref) -> i32;
        fn VTSessionSetProperty(session: Ref, key: Ref, value: Ref) -> i32;
    }

    const kCFNumberSInt32Type: isize = 3;
    const kCMBlockBufferAssureMemoryNowFlag: u32 = 1;
    const kVTDecodeFrame_EnableAsynchronousDecompression: u32 = 1;
    /// '420v': what the chip makes by itself, and Flutter can draw. It takes it
    /// for BT.601, which is what we ask Sunshine for.
    const PIXELS: i32 = 0x3432_3076;

    /// Releases what it holds.
    struct Held(Ref);

    impl Drop for Held {
        fn drop(&mut self) {
            if !self.0.is_null() {
                unsafe { CFRelease(self.0) }
            }
        }
    }

    /// Ours to use from one thread at a time, whichever that is.
    unsafe impl Send for Held {}

    fn ok(status: i32) -> Result<(), i32> {
        if status == 0 {
            Ok(())
        } else {
            Err(status)
        }
    }

    /// A picture that is through, and how long it took. On a thread of
    /// VideoToolbox's.
    type Through = Box<dyn Fn(*mut c_void, Duration) + Send + Sync>;

    struct Context {
        through: Through,
        /// One came out broken, so those after it are as well.
        broken: AtomicBool,
        start: Instant,
    }

    struct Session(Ref);

    unsafe impl Send for Session {}

    impl Drop for Session {
        fn drop(&mut self) {
            unsafe {
                VTDecompressionSessionWaitForAsynchronousFrames(self.0);
                VTDecompressionSessionInvalidate(self.0);
                CFRelease(self.0);
            }
        }
    }

    pub struct Decoder {
        /// Before the context, which its pictures still use while it ends.
        session: Option<Session>,
        format: Option<Held>,
        sets: Vec<Vec<u8>>,
        /// For VideoToolbox, with each frame.
        flags: u32,
        context: Box<Context>,
    }

    unsafe extern "C" fn output(
        context: Ref,
        sent: Ref,
        status: i32,
        _info: u32,
        picture: Ref,
        _at: CMTime,
        _long: CMTime,
    ) {
        let c = &*(context as *const Context);
        if status != 0 || picture.is_null() {
            log::warn!("HD: VideoToolbox: {status}");
            c.broken.store(true, SeqCst);
            return;
        }
        let took = c.start.elapsed().as_micros() as usize - sent as usize;
        (c.through)(picture, Duration::from_micros(took as _));
    }

    impl Decoder {
        pub fn new(through: impl Fn(*mut c_void, Duration) + Send + Sync + 'static) -> Self {
            Self {
                session: None,
                format: None,
                sets: Vec::new(),
                flags: kVTDecodeFrame_EnableAsynchronousDecompression,
                context: Box::new(Context {
                    through: Box::new(through),
                    broken: AtomicBool::new(false),
                    start: Instant::now(),
                }),
            }
        }

        /// A picture is through by the time `frame` returns.
        #[cfg_attr(target_os = "macos", allow(dead_code))]
        pub fn one_by_one(through: impl Fn(*mut c_void, Duration) + Send + Sync + 'static) -> Self {
            Self {
                flags: 0,
                ..Self::new(through)
            }
        }

        /// An error means: go on with a key frame.
        pub fn frame(&mut self, codec: Codec, key: bool, data: &[u8]) -> Result<(), i32> {
            let result = self.try_frame(codec, key, data);
            if result.is_err() {
                // Like after the Mac slept or the iPhone app was away, when the
                // session is no good any more.
                self.session = None;
                self.sets.clear();
            }
            result
        }

        fn try_frame(&mut self, codec: Codec, key: bool, data: &[u8]) -> Result<(), i32> {
            if self.context.broken.swap(false, SeqCst) && !key {
                return Err(-1);
            }
            let unit = unit(codec, data);
            if !unit.sets.is_empty() && unit.sets != self.sets {
                self.begin(codec, unit.sets)?;
            }
            let (Some(session), Some(format)) = (&self.session, &self.format) else {
                return Err(-1);
            };
            if unit.picture.is_empty() {
                return Ok(());
            }
            unsafe {
                let len = unit.picture.len();
                let mut block = Held(null_mut());
                ok(CMBlockBufferCreateWithMemoryBlock(
                    null_mut(),
                    null_mut(),
                    len,
                    null_mut(),
                    null(),
                    0,
                    len,
                    kCMBlockBufferAssureMemoryNowFlag,
                    &mut block.0,
                ))?;
                ok(CMBlockBufferReplaceDataBytes(
                    unit.picture.as_ptr() as _,
                    block.0,
                    0,
                    len,
                ))?;
                let mut sample = Held(null_mut());
                ok(CMSampleBufferCreateReady(
                    null_mut(),
                    block.0,
                    format.0,
                    1,
                    0,
                    null(),
                    1,
                    &len,
                    &mut sample.0,
                ))?;
                ok(VTDecompressionSessionDecodeFrame(
                    session.0,
                    sample.0,
                    self.flags,
                    self.context.start.elapsed().as_micros() as usize as Ref,
                    null_mut(),
                ))
            }
        }

        fn begin(&mut self, codec: Codec, sets: Vec<Vec<u8>>) -> Result<(), i32> {
            let at: Vec<_> = sets.iter().map(|s| s.as_ptr()).collect();
            let sizes: Vec<_> = sets.iter().map(|s| s.len()).collect();
            let mut format = Held(null_mut());
            unsafe {
                ok(match codec {
                    Codec::H264 => CMVideoFormatDescriptionCreateFromH264ParameterSets(
                        null_mut(),
                        sets.len(),
                        at.as_ptr(),
                        sizes.as_ptr(),
                        4,
                        &mut format.0,
                    ),
                    Codec::H265 => CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                        null_mut(),
                        sets.len(),
                        at.as_ptr(),
                        sizes.as_ptr(),
                        4,
                        null_mut(),
                        &mut format.0,
                    ),
                })?;
                let goes_on = self.session.as_ref().map_or(false, |s| {
                    VTDecompressionSessionCanAcceptFormatDescription(s.0, format.0) != 0
                });
                if !goes_on {
                    self.session = None;
                    self.session = Some(self.session_for(&format)?);
                }
            }
            self.format = Some(format);
            self.sets = sets;
            Ok(())
        }

        unsafe fn session_for(&self, format: &Held) -> Result<Session, i32> {
            let dictionary = |keys: &[Ref], values: &[Ref]| {
                Held(CFDictionaryCreate(
                    null_mut(),
                    keys.as_ptr(),
                    values.as_ptr(),
                    keys.len() as _,
                    &kCFTypeDictionaryKeyCallBacks,
                    &kCFTypeDictionaryValueCallBacks,
                ))
            };
            let pixels = Held(CFNumberCreate(
                null_mut(),
                kCFNumberSInt32Type,
                &PIXELS as *const i32 as _,
            ));
            let surface = dictionary(&[], &[]);
            let attributes = dictionary(
                &[
                    kCVPixelBufferPixelFormatTypeKey,
                    kCVPixelBufferIOSurfacePropertiesKey,
                    kCVPixelBufferMetalCompatibilityKey,
                ],
                &[pixels.0, surface.0, kCFBooleanTrue],
            );
            let record = OutputRecord {
                callback: output,
                context: &*self.context as *const Context as Ref,
            };
            let mut session = null_mut();
            ok(VTDecompressionSessionCreate(
                null_mut(),
                format.0,
                null_mut(),
                attributes.0,
                &record,
                &mut session,
            ))?;
            VTSessionSetProperty(
                session,
                kVTDecompressionPropertyKey_RealTime,
                kCFBooleanTrue,
            );
            let mut chip = Held(null_mut());
            VTSessionCopyProperty(
                session,
                kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder,
                null_mut(),
                &mut chip.0 as *mut Ref,
            );
            log::info!("HD: VideoToolbox on the chip: {}", chip.0 == kCFBooleanTrue);
            Ok(Session(session))
        }
    }

    #[cfg(test)]
    mod tests {
        use super::*;
        use std::sync::mpsc::channel;

        #[link(name = "CoreVideo", kind = "framework")]
        extern "C" {
            fn CVPixelBufferGetWidth(picture: Ref) -> usize;
            fn CVPixelBufferGetPixelFormatType(picture: Ref) -> i32;
            fn CVPixelBufferGetIOSurface(picture: Ref) -> Ref;
            fn CVPixelBufferLockBaseAddress(picture: Ref, flags: u64) -> i32;
            fn CVPixelBufferUnlockBaseAddress(picture: Ref, flags: u64) -> i32;
            fn CVPixelBufferGetBaseAddressOfPlane(picture: Ref, plane: usize) -> *const u8;
        }

        /// Frames of the clip begin with a delimiter.
        fn frames(codec: Codec, clip: &[u8]) -> Vec<&[u8]> {
            let start: &[u8] = match codec {
                Codec::H264 => &[0, 0, 0, 1, 9],
                Codec::H265 => &[0, 0, 0, 1, 70],
            };
            let mut at: Vec<_> = (0..clip.len())
                .filter(|&i| clip[i..].starts_with(start))
                .collect();
            at.push(clip.len());
            at.windows(2).map(|w| &clip[w[0]..w[1]]).collect()
        }

        #[test]
        fn decodes_on_the_chip() {
            for (codec, clip) in [
                (Codec::H264, &include_bytes!("duo_vt/blue.h264")[..]),
                (Codec::H265, &include_bytes!("duo_vt/blue.h265")[..]),
            ] {
                let (tell, told) = channel();
                let tell = Mutex::new(tell);
                let mut decoder = Decoder::new(move |picture, took| unsafe {
                    CVPixelBufferLockBaseAddress(picture, 1);
                    let y = *CVPixelBufferGetBaseAddressOfPlane(picture, 0);
                    let uv = CVPixelBufferGetBaseAddressOfPlane(picture, 1);
                    let seen = (
                        CVPixelBufferGetWidth(picture),
                        CVPixelBufferGetPixelFormatType(picture),
                        !CVPixelBufferGetIOSurface(picture).is_null(),
                        [y, *uv, *uv.add(1)],
                    );
                    CVPixelBufferUnlockBaseAddress(picture, 1);
                    println!("{codec:?} {took:?} {seen:?}");
                    tell.lock().unwrap().send(seen).unwrap();
                });
                let frames = frames(codec, clip);
                assert_eq!(frames.len(), 6);
                assert!(decoder.frame(codec, false, frames[1]).is_err());
                for (i, f) in frames.iter().enumerate() {
                    decoder.frame(codec, i == 0, f).unwrap();
                }
                drop(decoder);
                let seen: Vec<_> = told.iter().collect();
                assert_eq!(seen.len(), 6);
                for (width, pixels, surface, yuv) in seen {
                    assert_eq!((width, pixels, surface), (640, PIXELS, true));
                    // 0x2040c0 in BT.601.
                    for (is, should) in yuv.into_iter().zip([75, 189, 105]) {
                        assert!((is as i32 - should as i32).abs() <= 3, "{yuv:?}");
                    }
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn finds_the_units() {
        let data = [
            0, 0, 0, 1, 9, 5, 0, 0, 1, 7, 0, 2, 0, 0, 0, 1, 1, 0, 0, 3, 1,
        ];
        assert_eq!(nals(&data), [&[9, 5][..], &[7, 0, 2], &[1, 0, 0, 3, 1]]);
        assert!(nals(&[]).is_empty());
        assert!(nals(&[0, 0, 1]).is_empty());
    }

    #[test]
    fn takes_a_key_frame_apart() {
        for (codec, clip, sets) in [
            (Codec::H264, &include_bytes!("duo_vt/blue.h264")[..], 2),
            (Codec::H265, &include_bytes!("duo_vt/blue.h265")[..], 3),
        ] {
            let u = unit(codec, clip);
            assert_eq!(u.sets.len(), sets, "{codec:?}");
            // The lengths lead from one unit to the next, to the very end.
            let (mut at, mut units) = (0, 0);
            while at < u.picture.len() {
                let len = u32::from_be_bytes(u.picture[at..at + 4].try_into().unwrap());
                at += 4 + len as usize;
                units += 1;
            }
            assert_eq!(at, u.picture.len());
            assert!(units >= 6);
        }
    }

    #[test]
    fn nothing_is_shown_without_a_window() {
        unsafe extern "C" fn show(texture: *mut c_void, picture: *mut c_void) {
            *(texture as *mut usize) += picture as usize;
        }
        let mut shown = 0usize;
        let s = Surface::default();
        assert!(!s.is_there());
        s.show(1 as _);
        unsafe {
            s.set(
                &mut shown as *mut usize as usize,
                show as *const () as usize,
                120,
            )
        };
        assert_eq!((s.is_there(), s.hz()), (true, 120));
        s.show(2 as _);
        unsafe { s.set(0, 0, 0) };
        s.show(4 as _);
        assert_eq!(shown, 2);
    }
}
