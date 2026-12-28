//! The part of moonlight-common-c's PlatformCrypto.c that streaming uses, with
//! the crates RustDesk already ships instead of OpenSSL or Mbed TLS.

use aes::cipher::{block_padding::Pkcs7, BlockDecryptMut, BlockEncryptMut, KeyIvInit};
use ring::{
    aead::{Aad, LessSafeKey, Nonce, Tag, UnboundKey, AES_128_GCM},
    rand::{SecureRandom, SystemRandom},
};
use std::{
    os::raw::{c_int, c_uchar, c_uint, c_void},
    slice::{from_raw_parts, from_raw_parts_mut},
};

const CBC: c_int = 1;
const GCM: c_int = 2;
const RESET_IV: c_int = 0x01;
const FINISH: c_int = 0x02;
const PAD_TO_BLOCK: c_int = 0x04;
const NO_REPLAY_CHECK: c_int = 0x08;
const TAG: usize = 16;

/// The newest 512 numbered messages that were real, so none is taken twice.
#[derive(Default, Clone)]
struct ReplayWindow {
    newest: Option<u32>,
    seen: [u64; 8],
}

impl ReplayWindow {
    const SIZE: u32 = 512;

    fn bit(age: u32) -> (usize, u64) {
        ((age / 64) as usize, 1 << (age % 64))
    }

    fn is_replay(&self, seq: u32) -> bool {
        let Some(newest) = self.newest else {
            return false;
        };
        if Self::newer(seq, newest) {
            return false;
        }
        let age = newest.wrapping_sub(seq);
        age >= Self::SIZE || {
            let (word, bit) = Self::bit(age);
            self.seen[word] & bit != 0
        }
    }

    fn newer(seq: u32, newest: u32) -> bool {
        let ahead = seq.wrapping_sub(newest);
        ahead > 0 && ahead < 0x8000_0000
    }

    /// Only after is_replay said no and the message proved real.
    fn record(&mut self, seq: u32) {
        let age = match self.newest {
            Some(newest) if !Self::newer(seq, newest) => newest.wrapping_sub(seq),
            newest => {
                self.shift(newest.map_or(Self::SIZE, |n| seq.wrapping_sub(n)));
                self.newest = Some(seq);
                0
            }
        };
        if age < Self::SIZE {
            let (word, bit) = Self::bit(age);
            self.seen[word] |= bit;
        }
    }

    fn shift(&mut self, by: u32) {
        let old = std::mem::take(&mut self.seen);
        if by >= Self::SIZE {
            return;
        }
        let (words, bits) = ((by / 64) as usize, by % 64);
        for i in words..old.len() {
            self.seen[i] = old[i - words] << bits;
            if bits > 0 && i > words {
                self.seen[i] |= old[i - words - 1] >> (64 - bits);
            }
        }
    }
}

#[derive(Default)]
pub struct Context {
    gcm: Option<LessSafeKey>,
    /// CBC goes on from the last block, unless it is told to start again.
    cbc_iv: Option<[u8; 16]>,
    windows: Vec<ReplayWindow>,
}

impl Context {
    fn new(windows: usize) -> Self {
        Self {
            windows: vec![Default::default(); windows],
            ..Default::default()
        }
    }

    fn gcm(&mut self, key: &[u8]) -> Option<&LessSafeKey> {
        if self.gcm.is_none() {
            self.gcm = Some(LessSafeKey::new(UnboundKey::new(&AES_128_GCM, key).ok()?));
        }
        self.gcm.as_ref()
    }

    /// `data` becomes the encrypted message.
    fn encrypt(
        &mut self,
        algorithm: c_int,
        flags: c_int,
        key: &[u8],
        iv: &[u8],
        data: &mut Vec<u8>,
    ) -> Option<Option<Tag>> {
        match algorithm {
            // Sunshine's 12 bytes. The 16 of Nvidia's own old hosts aren't supported.
            GCM => {
                let nonce = Nonce::try_assume_unique_for_key(iv).ok()?;
                let tag = self
                    .gcm(key)?
                    .seal_in_place_separate_tag(nonce, Aad::empty(), data)
                    .ok()?;
                Some(Some(tag))
            }
            CBC => {
                let iv = self.cbc_start(flags, iv)?;
                let cipher = cbc::Encryptor::<aes::Aes128>::new_from_slices(key, &iv).ok()?;
                if flags & (PAD_TO_BLOCK | FINISH) != 0 {
                    *data = cipher.encrypt_padded_vec_mut::<Pkcs7>(data);
                } else {
                    let len = data.len();
                    if len % 16 != 0 {
                        return None;
                    }
                    cipher
                        .encrypt_padded_mut::<aes::cipher::block_padding::NoPadding>(data, len)
                        .ok()?;
                }
                self.cbc_iv = data.rchunks_exact(16).next()?.try_into().ok();
                Some(None)
            }
            _ => None,
        }
    }

    fn cbc_start(&self, flags: c_int, iv: &[u8]) -> Option<[u8; 16]> {
        match self.cbc_iv {
            Some(last) if flags & RESET_IV == 0 => Some(last),
            _ => iv.try_into().ok(),
        }
    }

    /// `data` becomes the message; for GCM it comes with the tag at its end.
    fn decrypt(
        &mut self,
        algorithm: c_int,
        flags: c_int,
        window: usize,
        seq: u32,
        key: &[u8],
        iv: &[u8],
        data: &mut Vec<u8>,
    ) -> Option<()> {
        match algorithm {
            GCM => {
                let check = flags & NO_REPLAY_CHECK == 0;
                if check && self.windows.get(window)?.is_replay(seq) {
                    return None;
                }
                let nonce = Nonce::try_assume_unique_for_key(iv).ok()?;
                let len = self
                    .gcm(key)?
                    .open_in_place(nonce, Aad::empty(), data)
                    .ok()?
                    .len();
                data.truncate(len);
                if check {
                    self.windows.get_mut(window)?.record(seq);
                }
                Some(())
            }
            CBC => {
                let iv = self.cbc_start(flags, iv)?;
                self.cbc_iv = data.rchunks_exact(16).next()?.try_into().ok();
                let cipher = cbc::Decryptor::<aes::Aes128>::new_from_slices(key, &iv).ok()?;
                *data = cipher.decrypt_padded_vec_mut::<Pkcs7>(data).ok()?;
                Some(())
            }
            _ => None,
        }
    }
}

unsafe fn bytes<'a>(p: *const c_uchar, len: c_int) -> &'a [u8] {
    if p.is_null() || len <= 0 {
        &[]
    } else {
        from_raw_parts(p, len as usize)
    }
}

#[no_mangle]
extern "C" fn PltCreateCryptoContext(windows: c_uchar) -> *mut Context {
    Box::into_raw(Box::new(Context::new(windows as _)))
}

#[no_mangle]
unsafe extern "C" fn PltDestroyCryptoContext(ctx: *mut Context) {
    if !ctx.is_null() {
        drop(Box::from_raw(ctx));
    }
}

#[no_mangle]
unsafe extern "C" fn PltEncryptMessage(
    ctx: *mut Context,
    algorithm: c_int,
    flags: c_int,
    key: *const c_uchar,
    key_len: c_int,
    iv: *const c_uchar,
    iv_len: c_int,
    tag: *mut c_uchar,
    tag_len: c_int,
    input: *const c_uchar,
    input_len: c_int,
    output: *mut c_uchar,
    output_len: *mut c_int,
) -> bool {
    let Some(ctx) = ctx.as_mut() else {
        return false;
    };
    // A copy, because the caller's two buffers may be the same one.
    let mut data = bytes(input, input_len).to_vec();
    let Some(made) = ctx.encrypt(
        algorithm,
        flags,
        bytes(key, key_len),
        bytes(iv, iv_len),
        &mut data,
    ) else {
        return false;
    };
    if let Some(made) = made {
        if tag.is_null() || tag_len as usize != TAG {
            return false;
        }
        from_raw_parts_mut(tag, TAG).copy_from_slice(made.as_ref());
    }
    // The caller leaves room for padding, as the C code asks of it.
    from_raw_parts_mut(output, data.len()).copy_from_slice(&data);
    *output_len = data.len() as _;
    true
}

#[no_mangle]
unsafe extern "C" fn PltDecryptMessage(
    ctx: *mut Context,
    algorithm: c_int,
    flags: c_int,
    window: c_uchar,
    seq: c_uint,
    key: *const c_uchar,
    key_len: c_int,
    iv: *const c_uchar,
    iv_len: c_int,
    tag: *const c_uchar,
    tag_len: c_int,
    input: *const c_uchar,
    input_len: c_int,
    output: *mut c_uchar,
    output_len: *mut c_int,
) -> bool {
    let Some(ctx) = ctx.as_mut() else {
        return false;
    };
    if algorithm == GCM && tag_len as usize != TAG {
        return false;
    }
    let (input, tag) = (bytes(input, input_len), bytes(tag, tag_len));
    let mut data = Vec::with_capacity(input.len() + tag.len());
    data.extend_from_slice(input);
    data.extend_from_slice(tag);
    if ctx
        .decrypt(
            algorithm,
            flags,
            window as _,
            seq,
            bytes(key, key_len),
            bytes(iv, iv_len),
            &mut data,
        )
        .is_none()
    {
        return false;
    }
    from_raw_parts_mut(output, data.len()).copy_from_slice(&data);
    *output_len = data.len() as _;
    true
}

#[no_mangle]
unsafe extern "C" fn PltGenerateRandomData(data: *mut c_uchar, len: c_int) {
    if !data.is_null() && len > 0 {
        random(from_raw_parts_mut(data, len as usize));
    }
}

#[no_mangle]
unsafe extern "C" fn PltSecureZero(p: *mut c_void, len: usize) {
    for i in 0..len {
        (p as *mut u8).add(i).write_volatile(0);
    }
}

/// Keys come from here, so there is no going on without it.
pub fn random(into: &mut [u8]) {
    SystemRandom::new()
        .fill(into)
        .expect("the system gives no random numbers");
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn gcm_round_trip_and_replay() {
        let (key, iv) = ([7u8; 16], [1u8; 12]);
        let mut out = Context::new(0);
        let mut data = b"hello".to_vec();
        let tag = out.encrypt(GCM, 0, &key, &iv, &mut data).unwrap().unwrap();
        data.extend_from_slice(tag.as_ref());
        let mut back = Context::new(1);
        let mut first = data.clone();
        back.decrypt(GCM, 0, 0, 5, &key, &iv, &mut first).unwrap();
        assert_eq!(first, b"hello");
        assert!(back.decrypt(GCM, 0, 0, 5, &key, &iv, &mut data.clone()).is_none());
        assert!(back.decrypt(GCM, NO_REPLAY_CHECK, 0, 5, &key, &iv, &mut data.clone()).is_some());
        data[0] ^= 1;
        assert!(back.decrypt(GCM, 0, 0, 6, &key, &iv, &mut data).is_none());
    }

    #[test]
    fn cbc_goes_on_or_starts_again() {
        let (key, iv) = ([3u8; 16], [9u8; 16]);
        let (mut a, mut b) = (Context::new(0), Context::new(0));
        for flags in [PAD_TO_BLOCK, PAD_TO_BLOCK, PAD_TO_BLOCK | RESET_IV] {
            let mut data = b"seventeen letters".to_vec();
            a.encrypt(CBC, flags, &key, &iv, &mut data).unwrap();
            assert_eq!(data.len(), 32);
            b.decrypt(CBC, flags, 0, 0, &key, &iv, &mut data).unwrap();
            assert_eq!(data, b"seventeen letters");
        }
    }

    #[test]
    fn replay_window() {
        let mut w = ReplayWindow::default();
        for seq in [100, 98, 300, 99, 811] {
            assert!(!w.is_replay(seq), "{seq}");
            w.record(seq);
            assert!(w.is_replay(seq), "{seq}");
        }
        assert!(w.is_replay(300)); // 511 old, seen
        assert!(!w.is_replay(301)); // 510 old, not seen
        assert!(w.is_replay(299)); // too old to tell
        w.record(u32::MAX - 1);
        let mut w = ReplayWindow::default();
        w.record(u32::MAX);
        assert!(!w.is_replay(0)); // counts on past the end
        w.record(0);
        assert!(w.is_replay(u32::MAX));
    }
}
