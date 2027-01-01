//! What scrolls at a place on the screen, how far it is and how much of it shows
//! (feature "scrolls"), through UI Automation: the phone draws its own scroll bars
//! from that, because the computer's can be off the phone's screen, and it knows
//! where a page ends.

use super::*;
use crate::typing::OnAnswer;
use serde_json::{json, Value};
use std::sync::mpsc::{channel, Sender};
use windows::Win32::System::Com::{CoInitializeEx, COINIT_MULTITHREADED};

pub type Ask = (f64, f64, OnAnswer);

pub fn start() -> Sender<Ask> {
    let (tx, rx) = channel::<Ask>();
    std::thread::spawn(move || {
        let _ = unsafe { CoInitializeEx(None, COINIT_MULTITHREADED) };
        let Some(uia) = automation() else { return };
        while let Ok(mut ask) = rx.recv() {
            // An app took its time: only the last one counts.
            while let Ok(later) = rx.try_recv() {
                ask = later;
            }
            let (x, y, answer) = ask;
            answer(look(&uia, x, y).unwrap_or(json!({"type": "scrolls"})));
        }
    });
    tx
}

fn look(uia: &IUIAutomation, x: f64, y: f64) -> Option<Value> {
    let s = desk::main_screen().1.rcMonitor;
    let (w, h) = (f64::from(s.right - s.left), f64::from(s.bottom - s.top));
    let at = POINT { x: s.left + (x * w) as i32, y: s.top + (y * h) as i32 };
    let mut aside = false;
    unsafe {
        let up = uia.ControlViewWalker().ok()?;
        let mut el = uia.ElementFromPoint(at).ok()?;
        let mut best = None;
        for _ in 0..40 {
            if let Ok(p) = el.GetCurrentPatternAs::<IUIAutomationScrollPattern>(UIA_ScrollPatternId) {
                let goes = |b: windows::core::Result<windows::core::BOOL>| b.is_ok_and(|b| b.as_bool());
                if goes(p.CurrentVerticallyScrollable()) {
                    // Something in it that only goes sideways has its own place there.
                    aside = best.is_some();
                    best = Some((el, p));
                    break;
                }
                if best.is_none() && goes(p.CurrentHorizontallyScrollable()) {
                    best = Some((el.clone(), p));
                }
            }
            let Ok(next) = up.GetParentElement(&el) else { break };
            el = next;
        }
        let (el, p) = best?;
        let r = el.CurrentBoundingRectangle().ok()?;
        // Both in percent; no number is below zero.
        let bar = |at: f64, part: f64| if at < 0.0 || part >= 99.5 { json!(false) } else { json!([at / 100.0, part / 100.0]) };
        let down = bar(p.CurrentVerticalScrollPercent().ok()?, p.CurrentVerticalViewSize().ok()?);
        let across = bar(p.CurrentHorizontalScrollPercent().ok()?, p.CurrentHorizontalViewSize().ok()?);
        Some(json!({
            "type": "scrolls",
            // In a website something else may scroll by itself.
            "sure": el.CurrentControlType().ok()? != UIA_DocumentControlTypeId,
            "at": [f64::from(r.left - s.left) / w, f64::from(r.top - s.top) / h, f64::from(r.right - r.left) / w, f64::from(r.bottom - r.top) / h],
            "v": down,
            "h": if aside { Value::Null } else { across },
        }))
    }
}
