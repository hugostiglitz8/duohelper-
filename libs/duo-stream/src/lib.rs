//! A Moonlight client without a window: it pairs with a computer that runs
//! Sunshine or Apollo, and hands over the video and sound as they arrive, still
//! encoded. DuoDesk decodes and shows them the way it does RustDesk's own.
//!
//! The streaming itself is moonlight-common-c, unchanged, as a git submodule.

mod crypto;
mod host;
pub mod input;
mod stream;

pub use host::{look_up, App, Host, Identity, Info, DEFAULT_PORT};
pub use stream::{Codec, Event, Found, Settings, Stats, Stream};

#[derive(Debug)]
pub enum Error {
    Io(std::io::Error),
    /// The host said no: its number and words.
    Refused(i32, String),
    /// An answer that makes no sense.
    Answer(&'static str),
    NotPaired,
    WrongPin,
    WrongCertificate,
    /// There is one stream at a time in a process.
    Busy,
    /// Where the connection failed, and moonlight-common-c's number for it.
    Stream(String, i32),
    Other(String),
}

pub type Result<T> = std::result::Result<T, Error>;

impl From<std::io::Error> for Error {
    fn from(e: std::io::Error) -> Self {
        Self::Io(e)
    }
}

impl std::error::Error for Error {}

impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
        match self {
            Self::Io(e) => write!(f, "{e}"),
            Self::Refused(n, m) if m.is_empty() => write!(f, "Sunshine refused ({n})"),
            Self::Refused(_, m) => write!(f, "Sunshine: {m}"),
            Self::Answer(m) => write!(f, "Unexpected answer from Sunshine: {m}"),
            Self::NotPaired => write!(f, "Not paired with Sunshine on this computer"),
            Self::WrongPin => write!(f, "Wrong PIN"),
            Self::WrongCertificate => write!(f, "Sunshine's certificate does not match"),
            Self::Busy => write!(f, "Another computer is already in HD"),
            Self::Stream(stage, n) => write!(f, "The stream did not start: {stage} ({n})"),
            Self::Other(m) => write!(f, "{m}"),
        }
    }
}
