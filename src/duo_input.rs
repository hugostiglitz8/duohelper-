//! DuoDesk's Game mode: while HD shows the picture, mouse and keys take
//! Moonlight's way as well, made for games: it knows a mouse that only says how
//! far it moved, which RustDesk on the computer may be too old for, and
//! controllers (duo_pad.rs). RustDesk keeps the clipboard, files and everything
//! from its menus.
//!
//! What was pressed on one way is released there.

use crate::input::*;
use base::message_proto::{DisplayInfo, KeyboardMode};
use duo_stream::input::{self, Button};
use hbb_common::log;
use rdev::{Event, EventType, Key};
use std::sync::{
    atomic::{AtomicBool, Ordering::SeqCst},
    Mutex,
};

/// Game mode is still being tried out, in a copy of the app of its own.
pub fn available() -> bool {
    cfg!(debug_assertions) || option_env!("DUO_GAME").map_or(false, |v| v == "1")
}

/// Where the display in the picture is among the computer's displays.
pub type Display = Box<dyn Fn() -> Option<DisplayInfo> + Send>;

#[derive(Default)]
struct Held {
    keys: Vec<Key>,
    buttons: Vec<Button>,
    /// The Windows key alone opens the Start menu there. On a Mac it is Cmd, and
    /// Cmd+G frees the mouse: so it waits for the key that comes with it.
    meta: Option<Key>,
}

#[derive(Default)]
pub struct Input {
    /// Game mode is switched on.
    on: AtomicBool,
    /// While Moonlight has the picture.
    display: Mutex<Option<Display>>,
    /// The mouse belongs to the game: it only says how far it moved.
    captured: AtomicBool,
    held: Mutex<Held>,
}

impl Input {
    pub fn set(&self, on: bool) {
        self.on.store(on, SeqCst);
        log::info!("HD: Game mode {}", if on { "on" } else { "off" });
        if !on {
            self.release();
        }
    }

    pub fn set_showing(&self, display: Option<Display>) {
        let ended = display.is_none();
        *self.display.lock().unwrap() = display;
        if ended {
            self.release();
        }
    }

    pub fn set_captured(&self, captured: bool) {
        self.captured.store(captured, SeqCst);
        self.release();
    }

    pub fn active(&self) -> bool {
        self.on.load(SeqCst) && self.display.lock().unwrap().is_some()
    }

    /// A game or Windows itself has to show the pointer: ours is hidden.
    pub fn captured(&self) -> bool {
        self.active() && self.captured.load(SeqCst)
    }

    /// Whether it was taken care of. `swapped`: RustDesk's setting for Ctrl and Cmd.
    pub fn key(&self, event: &Event, swapped: impl Fn() -> bool) -> bool {
        let (key, down) = match event.event_type {
            EventType::KeyPress(k) => (k, true),
            EventType::KeyRelease(k) => (k, false),
            _ => return false,
        };
        if down && !self.active() {
            return false;
        }
        let key = match key {
            Key::ControlLeft if swapped() => Key::MetaLeft,
            Key::ControlRight if swapped() => Key::MetaRight,
            Key::MetaLeft if swapped() => Key::ControlLeft,
            Key::MetaRight if swapped() => Key::ControlRight,
            k => k,
        };
        if code(key).is_none() || !self.held.lock().unwrap().key(key, down, &mut send_key) {
            return false;
        }
        // RustDesk keeps count of what is held, to release it when the window
        // is left; that comes back here.
        crate::keyboard::event_to_key_events(
            "windows".to_owned(),
            event,
            KeyboardMode::Map,
            Some(0),
        );
        true
    }

    /// Whether it was taken care of.
    pub fn mouse(&self, mask: i32, x: i32, y: i32) -> bool {
        let button = match mask >> 3 {
            MOUSE_BUTTON_LEFT => Some(Button::Left),
            MOUSE_BUTTON_RIGHT => Some(Button::Right),
            MOUSE_BUTTON_WHEEL => Some(Button::Middle),
            MOUSE_BUTTON_BACK => Some(Button::X1),
            MOUSE_BUTTON_FORWARD => Some(Button::X2),
            _ => None,
        };
        let kind = mask & MOUSE_TYPE_MASK;
        if kind == MOUSE_TYPE_UP {
            let Some(button) = button else {
                return false;
            };
            let mut held = self.held.lock().unwrap();
            let Some(n) = held.buttons.iter().position(|b| *b == button) else {
                return false;
            };
            held.buttons.remove(n);
            input::mouse_button(button, false);
            return true;
        }
        if !self.active() {
            return false;
        }
        match kind {
            MOUSE_TYPE_MOVE => {
                let Some(d) = self.display.lock().unwrap().as_ref().and_then(|d| d()) else {
                    return false;
                };
                input::mouse_to(x - d.x, y - d.y, d.width, d.height);
            }
            MOUSE_TYPE_MOVE_RELATIVE => {
                if x != 0 || y != 0 {
                    input::mouse_move(x, y);
                }
            }
            MOUSE_TYPE_DOWN => {
                let Some(button) = button else {
                    return false;
                };
                let mut held = self.held.lock().unwrap();
                held.meta_too(&mut send_key);
                if !held.buttons.contains(&button) {
                    held.buttons.push(button);
                }
                input::mouse_button(button, true);
            }
            // The signs are RustDesk's, and so are a trackpad's small steps.
            MOUSE_TYPE_WHEEL => input::wheel(x.saturating_mul(-120), y.saturating_mul(120)),
            MOUSE_TYPE_TRACKPAD => input::wheel(x.saturating_neg(), y),
            _ => return false,
        }
        true
    }

    fn release(&self) {
        let mut held = self.held.lock().unwrap();
        held.release(&mut send_key);
        for button in held.buttons.drain(..) {
            input::mouse_button(button, false);
        }
    }
}

fn send_key(key: Key, down: bool, modifiers: u8) {
    if let Some(code) = code(key) {
        let more = if key == Key::KpReturn {
            input::EXTENDED
        } else {
            0
        };
        input::key(code, down, modifiers | more);
    }
}

/// Windows' virtual key for the place on the keyboard. Sunshine makes a US
/// keyboard's key of it, so it is the same place there.
fn code(key: Key) -> Option<u8> {
    if matches!(key, Key::Unknown(_) | Key::RawKey(_)) {
        return None;
    }
    rdev::win_code_from_key(key)
        .and_then(|c| u8::try_from(c).ok())
        .filter(|c| *c != 0)
}

fn modifier(key: Key) -> u8 {
    match key {
        Key::ShiftLeft | Key::ShiftRight => input::SHIFT,
        Key::ControlLeft | Key::ControlRight => input::CTRL,
        Key::Alt | Key::AltGr => input::ALT,
        Key::MetaLeft | Key::MetaRight => input::META,
        _ => 0,
    }
}

impl Held {
    fn modifiers(&self) -> u8 {
        self.keys.iter().fold(0, |all, k| all | modifier(*k))
    }

    /// Whether it is one of ours: a key that was pressed before Game mode was on
    /// has to be released by RustDesk.
    fn key(&mut self, key: Key, down: bool, send: &mut impl FnMut(Key, bool, u8)) -> bool {
        let meta = modifier(key) == input::META;
        if down {
            if self.keys.contains(&key) || self.meta == Some(key) {
                // Held for long: Sunshine repeats it by itself.
                return true;
            }
            self.meta_too(send);
            if meta {
                self.meta = Some(key);
                return true;
            }
            self.keys.push(key);
            send(key, true, self.modifiers());
            return true;
        }
        if self.meta == Some(key) {
            self.meta_too(send);
        }
        let Some(n) = self.keys.iter().position(|k| *k == key) else {
            return false;
        };
        self.keys.remove(n);
        send(key, false, self.modifiers());
        true
    }

    fn meta_too(&mut self, send: &mut impl FnMut(Key, bool, u8)) {
        if let Some(key) = self.meta.take() {
            self.keys.push(key);
            send(key, true, self.modifiers());
        }
    }

    fn release(&mut self, send: &mut impl FnMut(Key, bool, u8)) {
        self.meta = None;
        while let Some(key) = self.keys.pop() {
            send(key, false, self.modifiers());
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn typed(keys: &[(Key, bool)]) -> (Vec<(Key, bool, u8)>, Vec<bool>, Held) {
        let mut held = Held::default();
        let mut sent = vec![];
        let ours = keys
            .iter()
            .map(|(k, down)| held.key(*k, *down, &mut |k, d, m| sent.push((k, d, m))))
            .collect();
        (sent, ours, held)
    }

    #[test]
    fn keys_and_what_is_held_with_them() {
        use Key::*;
        let (sent, ours, _) = typed(&[
            (KeyW, false), // from before Game mode
            (ShiftLeft, true),
            (KeyW, true),
            (KeyW, true),
            (ShiftLeft, false),
            (KeyW, false),
        ]);
        assert_eq!(ours, [false, true, true, true, true, true]);
        assert_eq!(
            sent,
            [
                (ShiftLeft, true, 1),
                (KeyW, true, 1),
                (ShiftLeft, false, 0),
                (KeyW, false, 0)
            ]
        );
    }

    #[test]
    fn cmd_waits_for_its_key() {
        use Key::*;
        let (sent, ..) = typed(&[
            (MetaLeft, true),
            (KeyE, true),
            (KeyE, false),
            (MetaLeft, false),
        ]);
        assert_eq!(sent[0], (MetaLeft, true, 8));
        assert_eq!(sent[1], (KeyE, true, 8));
        assert_eq!(sent.len(), 4);
        let (sent, ..) = typed(&[(MetaLeft, true), (MetaLeft, false)]);
        assert_eq!(sent, [(MetaLeft, true, 8), (MetaLeft, false, 0)]);
        // Cmd+G: RustDesk keeps the G, and the mouse is free.
        let (sent, _, mut held) = typed(&[(MetaLeft, true)]);
        assert!(sent.is_empty());
        held.release(&mut |_, _, _| panic!());
        assert!(!held.key(MetaLeft, false, &mut |_, _, _| panic!()));
    }

    #[test]
    fn all_are_released_at_the_end() {
        use Key::*;
        let (_, _, mut held) = typed(&[(ControlLeft, true), (KeyC, true)]);
        let mut sent = vec![];
        held.release(&mut |k, d, m| sent.push((k, d, m)));
        assert_eq!(sent, [(KeyC, false, 2), (ControlLeft, false, 0)]);
    }

    #[test]
    fn places_on_the_keyboard() {
        assert_eq!(code(Key::KeyW), Some(0x57));
        assert_eq!(code(Key::AltGr), Some(0xa5));
        assert_eq!(code(Key::Kp0), Some(0x60));
        assert_eq!(code(Key::KpReturn), Some(0x0d));
        assert_eq!(code(Key::Unknown(7)), None);
    }

    #[test]
    fn rustdesk_goes_on_without_game_mode() {
        let i = Input::default();
        i.set(true);
        assert!(!i.mouse(MOUSE_TYPE_MOVE, 1, 1));
        i.set_showing(Some(Box::new(|| None)));
        assert!(i.mouse(MOUSE_TYPE_MOVE_RELATIVE, 1, 1));
        let left = MOUSE_BUTTON_LEFT << 3;
        // Pressed before.
        assert!(!i.mouse(left | MOUSE_TYPE_UP, 0, 0));
        assert!(i.mouse(left | MOUSE_TYPE_DOWN, 0, 0));
        assert!(i.mouse(left | MOUSE_TYPE_UP, 0, 0));
        i.set(false);
        assert!(!i.mouse(left | MOUSE_TYPE_DOWN, 0, 0));
    }
}
