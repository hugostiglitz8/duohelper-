//! Mouse, keys and controllers for the running stream. Without one nothing
//! happens. Nothing here waits for the network.

use std::{
    os::raw::{c_int, c_short, c_uchar, c_uint, c_ushort},
    sync::RwLock,
};

extern "C" {
    fn duo_mouse_move(dx: c_short, dy: c_short);
    fn duo_mouse_to(x: c_short, y: c_short, width: c_short, height: c_short);
    fn duo_mouse_button(down: c_int, button: c_int);
    fn duo_wheel(across: c_short, up: c_short);
    fn duo_key(code: c_short, down: c_int, modifiers: c_int);
    fn duo_pad_arrived(pad: c_uchar, all: c_ushort, kind: c_uchar, buttons: c_uint, can: c_ushort);
    fn duo_pad(
        pad: c_uchar,
        all: c_ushort,
        buttons: c_int,
        left_trigger: c_uchar,
        right_trigger: c_uchar,
        left_x: c_short,
        left_y: c_short,
        right_x: c_short,
        right_y: c_short,
    );
}

/// Whether there is a stream that takes input. Held while sending, so that the
/// stream doesn't end underneath.
static READY: RwLock<bool> = RwLock::new(false);

pub(crate) fn set_ready(ready: bool) {
    *READY.write().unwrap() = ready;
}

fn send(f: impl FnOnce()) {
    let ready = READY.read().unwrap();
    if *ready {
        f();
    }
}

fn short(n: i32) -> c_short {
    n.clamp(i16::MIN as _, i16::MAX as _) as _
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Button {
    Left = 1,
    Middle,
    Right,
    X1,
    X2,
}

pub const SHIFT: u8 = 1;
pub const CTRL: u8 = 2;
pub const ALT: u8 = 4;
pub const META: u8 = 8;
/// A key that shares its code with another one: Enter on the number pad.
pub const EXTENDED: u8 = 16;

pub fn mouse_move(dx: i32, dy: i32) {
    send(|| unsafe { duo_mouse_move(short(dx), short(dy)) });
}

/// To a place on a screen of this size, whatever size the stream has.
pub fn mouse_to(x: i32, y: i32, width: i32, height: i32) {
    if width > 0 && height > 0 {
        send(|| unsafe { duo_mouse_to(short(x), short(y), short(width), short(height)) });
    }
}

pub fn mouse_button(button: Button, down: bool) {
    send(|| unsafe { duo_mouse_button(down as _, button as _) });
}

/// 120 is one click of a wheel: to the right, and up.
pub fn wheel(across: i32, up: i32) {
    send(|| unsafe { duo_wheel(short(across), short(up)) });
}

/// `code`: Windows' virtual key on a US keyboard.
pub fn key(code: u8, down: bool, modifiers: u8) {
    send(|| unsafe { duo_key(code as _, down as _, modifiers as _) });
}

/// What a controller looks like, for the one that Sunshine makes of it.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub enum PadKind {
    #[default]
    Unknown,
    Xbox,
    PlayStation,
    Nintendo,
}

pub mod pad {
    pub const UP: u32 = 0x0001;
    pub const DOWN: u32 = 0x0002;
    pub const LEFT: u32 = 0x0004;
    pub const RIGHT: u32 = 0x0008;
    pub const START: u32 = 0x0010;
    pub const BACK: u32 = 0x0020;
    pub const LEFT_STICK: u32 = 0x0040;
    pub const RIGHT_STICK: u32 = 0x0080;
    pub const LEFT_SHOULDER: u32 = 0x0100;
    pub const RIGHT_SHOULDER: u32 = 0x0200;
    pub const HOME: u32 = 0x0400;
    /// By their place on an Xbox controller: A is the lowest one.
    pub const A: u32 = 0x1000;
    pub const B: u32 = 0x2000;
    pub const X: u32 = 0x4000;
    pub const Y: u32 = 0x8000;
    pub const ALL: u32 = 0xf7ff;
}

/// Sticks: to the right and up are positive.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Pad {
    pub buttons: u32,
    pub left_trigger: u8,
    pub right_trigger: u8,
    pub left: (i16, i16),
    pub right: (i16, i16),
}

/// `all`: a bit for each controller that is there, this one's too.
pub fn pad_arrived(number: u8, all: u16, kind: PadKind, rumbles: bool) {
    let can = 1 | if rumbles { 2 } else { 0 };
    send(|| unsafe { duo_pad_arrived(number, all, kind as _, pad::ALL, can) });
}

/// Without its bit in `all` the controller is gone.
pub fn pad(number: u8, all: u16, p: &Pad) {
    send(|| unsafe {
        duo_pad(
            number,
            all,
            p.buttons as _,
            p.left_trigger,
            p.right_trigger,
            p.left.0,
            p.left.1,
            p.right.0,
            p.right.1,
        )
    });
}
