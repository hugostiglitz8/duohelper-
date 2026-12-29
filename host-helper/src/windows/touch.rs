//! Puts the phone's fingers on the screen, for touch.rs. On a thread of its own,
//! because Windows forgets fingers that it doesn't hear of all the time.

use super::*;
use crate::touch::{Contact, Pace, Phase, Touches};
use std::sync::mpsc::{Receiver, RecvTimeoutError, Sender, channel};
use windows::Win32::Foundation::{ERROR_NOT_READY, POINT};
use windows::Win32::UI::Input::Pointer::*;

/// Swiping in from the very edge is for Windows itself. In points.
const EDGE: f64 = 12.0;
/// Without a word from the phone the fingers are lifted.
const QUIET: Duration = Duration::from_secs(5);

/// None: this Windows doesn't let us.
pub fn start() -> Option<Sender<Value>> {
    unsafe { InitializeTouchInjection(10, TOUCH_FEEDBACK_NONE) }
        .map_err(|e| eprintln!("duohelper: no touches: {e}"))
        .ok()?;
    let (tx, rx) = channel();
    std::thread::spawn(move || run(rx));
    Some(tx)
}

fn run(rx: Receiver<Value>) {
    let (mut touches, mut pace) = (Touches::default(), Pace::default());
    let mut heard = Instant::now();
    // Where the last one was lifted out of a movement: it may still glide there.
    let mut last: Option<(Contact, Instant)> = None;
    let (mut spot, mut moved) = ((0, 0), Instant::now());
    // A finger is on the phone since then. If it swipes, that stops the glide.
    let mut stop: Option<Instant> = None;
    loop {
        let wait = match stop {
            Some(at) => at.saturating_duration_since(Instant::now()),
            None if touches.any() => Duration::from_millis(40),
            None => Duration::from_secs(3600),
        };
        let m = match rx.recv_timeout(wait) {
            Ok(m) => m,
            Err(RecvTimeoutError::Timeout) => {
                if stop.take().is_some() {
                    if let Some((c, _)) = last.take().filter(|_| !touches.any()) {
                        inject(&[Contact { phase: Phase::Down, ..c }]);
                        take_back(&[c]);
                    }
                } else if heard.elapsed() > QUIET {
                    take_back(&touches.end());
                } else {
                    inject(&touches.still());
                }
                continue;
            }
            Err(RecvTimeoutError::Disconnected) => return take_back(&touches.end()),
        };
        heard = Instant::now();
        if m["stop"] == true {
            let glides = last.is_some_and(|l| l.1.elapsed() < Duration::from_secs(4));
            stop = glides.then(|| heard + Duration::from_millis(120));
            continue;
        }
        stop = None;
        if m["off"] == true {
            take_back(&touches.end());
            continue;
        }
        if let Some(t) = m["t"].as_f64() {
            let due = pace.due(t, !touches.any(), heard);
            std::thread::sleep(due.saturating_duration_since(Instant::now()));
        }
        let now = touches.read(&m, |x, y| within(x, y, EDGE), |x, y| within(x, y, 0.0));
        if let Some(c) = now.iter().rfind(|c| c.phase == Phase::Up).filter(|_| !touches.any()) {
            // After a rest nothing glides, and stopping would only shake the page.
            last = (moved.elapsed() < Duration::from_millis(150)).then(|| (*c, Instant::now()));
        }
        if let Some(c) = now.iter().find(|c| c.phase == Phase::Move).filter(|c| (c.x, c.y) != spot) {
            (spot, moved) = ((c.x, c.y), Instant::now());
        }
        inject(&now);
    }
}

/// Lifts them without a tap, and without a glide. Edge takes one that is cancelled
/// for a tap; so they go too far for that, back again, and rest a moment.
fn take_back(all: &[Contact]) {
    if all.is_empty() {
        return;
    }
    let far = |c: &Contact| {
        let (x, y) = (f64::from(c.x), f64::from(c.y));
        let by = 24.0 * desk::scale(unsafe { MonitorFromPoint(POINT { x: c.x, y: c.y }, MONITOR_DEFAULTTONEAREST) });
        let up = within(x, y - by, 0.0).1;
        if up == y - by { up as i32 } else { (y + by) as i32 }
    };
    let moved = |to: &dyn Fn(&Contact) -> i32| -> Vec<Contact> {
        all.iter().map(|c| Contact { y: to(c), phase: Phase::Move, ..*c }).collect()
    };
    inject(&moved(&far));
    std::thread::sleep(Duration::from_millis(8));
    for _ in 0..12 {
        inject(&moved(&|c| c.y));
        std::thread::sleep(Duration::from_millis(8));
    }
    inject(&all.iter().map(|c| Contact { phase: Phase::Up, ..*c }).collect::<Vec<_>>());
}

/// On the screen that is there or nearest, `edge` points from its sides.
fn within(x: f64, y: f64, edge: f64) -> (f64, f64) {
    let screen = unsafe { MonitorFromPoint(POINT { x: x as i32, y: y as i32 }, MONITOR_DEFAULTTONEAREST) };
    let mut m = MONITORINFO { cbSize: size_of::<MONITORINFO>() as u32, ..Default::default() };
    if !unsafe { GetMonitorInfoW(screen, &mut m) }.as_bool() {
        return (x, y);
    }
    let (r, edge) = (m.rcMonitor, edge * desk::scale(screen));
    let keep = |v: f64, from: i32, to: i32| v.max(f64::from(from) + edge).min(f64::from(to - 1) - edge);
    (keep(x, r.left, r.right), keep(y, r.top, r.bottom))
}

fn inject(all: &[Contact]) {
    if all.is_empty() {
        return;
    }
    let on = POINTER_FLAG_INRANGE | POINTER_FLAG_INCONTACT;
    let list: Vec<POINTER_TOUCH_INFO> = all.iter().map(|c| POINTER_TOUCH_INFO {
        pointerInfo: POINTER_INFO {
            pointerType: PT_TOUCH,
            pointerId: c.id as u32,
            ptPixelLocation: POINT { x: c.x, y: c.y },
            pointerFlags: match c.phase {
                Phase::Down => POINTER_FLAG_DOWN | on,
                Phase::Move => POINTER_FLAG_UPDATE | on,
                Phase::Up => POINTER_FLAG_UP,
            },
            ..Default::default()
        },
        touchMask: TOUCH_MASK_CONTACTAREA | TOUCH_MASK_ORIENTATION | TOUCH_MASK_PRESSURE,
        rcContact: RECT { left: c.x - 4, top: c.y - 4, right: c.x + 4, bottom: c.y + 4 },
        orientation: 90,
        pressure: 512,
        ..Default::default()
    }).collect();
    // Too soon after the one before: a moment later it goes.
    for _ in 0..5 {
        match unsafe { InjectTouchInput(&list) } {
            Err(e) if e.code() == ERROR_NOT_READY.to_hresult() => std::thread::sleep(Duration::from_millis(2)),
            Err(e) if all.iter().any(|c| c.phase != Phase::Move) => return eprintln!("duohelper: a touch failed: {e}"),
            _ => return,
        }
    }
}
