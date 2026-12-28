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
    // Where the last one was lifted: it may still glide there.
    let mut last: Option<(Contact, Instant)> = None;
    loop {
        let wait = if touches.any() { Duration::from_millis(40) } else { Duration::from_secs(3600) };
        let m = match rx.recv_timeout(wait) {
            Ok(m) => m,
            Err(RecvTimeoutError::Timeout) => {
                let c = if heard.elapsed() > QUIET { touches.end() } else { touches.still() };
                inject(&c);
                continue;
            }
            Err(RecvTimeoutError::Disconnected) => return inject(&touches.end()),
        };
        heard = Instant::now();
        if m["stop"] == true {
            if let Some((c, _)) = last.take().filter(|l| !touches.any() && l.1.elapsed() < Duration::from_secs(4)) {
                inject(&[Contact { phase: Phase::Down, ..c }]);
                inject(&[Contact { phase: Phase::Off, ..c }]);
            }
            continue;
        }
        if let Some(t) = m["t"].as_f64() {
            let due = pace.due(t, !touches.any(), heard);
            std::thread::sleep(due.saturating_duration_since(Instant::now()));
        }
        let now = touches.read(&m, |x, y| within(x, y, EDGE), |x, y| within(x, y, 0.0));
        if let Some(c) = now.iter().rfind(|c| c.phase == Phase::Up).filter(|_| !touches.any()) {
            last = Some((*c, Instant::now()));
        }
        inject(&now);
    }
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
                Phase::Off => POINTER_FLAG_UPDATE | POINTER_FLAG_CANCELED,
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
