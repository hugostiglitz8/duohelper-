//! Reads and presses toolbars through UI Automation, for toolbar.rs.

use super::fields::{Control, WindowsFields};
use super::*;
use crate::desk::Rect;
use crate::toolbar::{Kind, Tool, Toolbars, Win, STRIP};
use std::collections::VecDeque;
use windows::Win32::Graphics::Dwm::DWMWA_CAPTION_BUTTON_BOUNDS;

const MOST: usize = 80;

pub struct WindowsToolbars {
    uia: IUIAutomation,
    fields: WindowsFields,
    all: IUIAutomationCacheRequest,
}

fn rect(r: RECT) -> Rect {
    Rect::new(r.left, r.top, r.right - r.left, r.bottom - r.top)
}

fn meets(a: &Rect, b: &Rect) -> bool {
    a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h
}

/// Where the window's own three buttons are. Windows knows it for most.
fn caption(h: HWND) -> Option<Rect> {
    let (mut r, mut all) = (RECT::default(), RECT::default());
    unsafe {
        DwmGetWindowAttribute(h, DWMWA_CAPTION_BUTTON_BOUNDS, (&mut r as *mut RECT).cast(), size_of::<RECT>() as u32).ok()?;
        GetWindowRect(h, &mut all).ok()?;
    }
    (r.right > r.left && r.bottom > r.top).then(|| rect(RECT {
        left: r.left + all.left, top: r.top + all.top, right: r.right + all.left, bottom: r.bottom + all.top,
    }))
}

impl WindowsToolbars {
    pub fn start() -> Option<WindowsToolbars> {
        let fields = WindowsFields::start()?;
        let uia = automation()?;
        let all = unsafe {
            let c = uia.CreateCacheRequest().ok()?;
            for p in [UIA_ControlTypePropertyId, UIA_NamePropertyId, UIA_BoundingRectanglePropertyId, UIA_IsEnabledPropertyId,
                UIA_IsOffscreenPropertyId, UIA_IsExpandCollapsePatternAvailablePropertyId, UIA_ExpandCollapseExpandCollapseStatePropertyId,
                UIA_ToggleToggleStatePropertyId, UIA_SelectionItemIsSelectedPropertyId, UIA_AutomationIdPropertyId] {
                c.AddProperty(p).ok()?;
            }
            c
        };
        Some(WindowsToolbars { uia, fields, all })
    }

    fn children(&self, el: &IUIAutomationElement) -> Vec<IUIAutomationElement> {
        let all = || unsafe {
            let all = el.FindAllBuildCache(TreeScope_Children, &self.uia.ControlViewCondition().ok()?, &self.all).ok()?;
            Some((0..all.Length().ok()?.min(300)).filter_map(|i| all.GetElement(i).ok()).collect())
        };
        all().unwrap_or_default()
    }

    fn kind(el: &IUIAutomationElement, t: UIA_CONTROLTYPE_ID) -> Option<Kind> {
        let flag = |p| unsafe { el.GetCachedPropertyValue(p) }.is_ok_and(|v| bool::try_from(&v).unwrap_or(false));
        Some(match t {
            t if t == UIA_EditControlTypeId || t == UIA_ComboBoxControlTypeId => Kind::Field,
            t if t == UIA_TabItemControlTypeId || t == UIA_CheckBoxControlTypeId || t == UIA_RadioButtonControlTypeId => Kind::Toggle,
            t if t == UIA_MenuItemControlTypeId || t == UIA_SplitButtonControlTypeId => Kind::Menu,
            t if t == UIA_ButtonControlTypeId => {
                if flag(UIA_IsExpandCollapsePatternAvailablePropertyId) { Kind::Menu } else { Kind::Button }
            }
            t if t == UIA_HyperlinkControlTypeId => Kind::Button,
            _ => return None,
        })
    }

    /// Those are the page's or the app's content, or the window's own.
    fn skipped(t: UIA_CONTROLTYPE_ID) -> bool {
        [UIA_TitleBarControlTypeId, UIA_MenuControlTypeId, UIA_StatusBarControlTypeId, UIA_ScrollBarControlTypeId, UIA_TreeControlTypeId,
            UIA_DataGridControlTypeId, UIA_TableControlTypeId, UIA_HeaderControlTypeId, UIA_ToolTipControlTypeId].contains(&t)
    }
}

impl Toolbars for WindowsToolbars {
    type Id = Control;

    fn front(&mut self) -> Option<Win> {
        let h = unsafe { GetAncestor(GetForegroundWindow(), GA_ROOTOWNER) };
        let (screen, m) = desk::main_screen();
        unsafe {
            if !in_alt_tab(h) || IsIconic(h).as_bool() || IsHungAppWindow(h).as_bool()
                || MonitorFromWindow(h, MONITOR_DEFAULTTONEAREST) != screen {
                return None;
            }
        }
        let screen_at = rect(m.rcMonitor);
        let mut r = desk::boxes(h)?.1;
        // A maximized window goes on beside the screen.
        r.top = r.top.max(m.rcMonitor.top);
        r.left = r.left.max(m.rcMonitor.left);
        r.right = r.right.min(m.rcMonitor.right);
        r.bottom = r.bottom.min(m.rcMonitor.bottom);
        (r.right > r.left && r.bottom > r.top)
            .then(|| Win { n: number(h), at: rect(r), screen: screen_at, k: desk::scale(screen) })
    }

    fn tools(&mut self, w: &Win) -> Vec<Tool<Control>> {
        let h = window(w.n);
        let Ok(top) = (unsafe { self.uia.ElementFromHandle(h) }) else { return vec![] };
        let strip = Rect { h: ((STRIP + 10.0) * w.k) as i32, ..w.at };
        let caption = caption(h);
        let end = Instant::now() + Duration::from_millis(1200);
        let mut out: Vec<Tool<Control>> = vec![];
        let mut look: VecDeque<(IUIAutomationElement, usize, bool)> = self.children(&top).into_iter().map(|e| (e, 0, false)).collect();
        while let Some((el, depth, web)) = look.pop_front() {
            if out.len() >= MOST || Instant::now() > end {
                break;
            }
            let t = unsafe { el.CachedControlType() }.unwrap_or_default();
            let at = unsafe { el.CachedBoundingRectangle() }.map(rect).unwrap_or(Rect::new(0, 0, 0, 0));
            let hidden = unsafe { el.CachedIsOffscreen() }.is_ok_and(|b| b.as_bool());
            let sized = at.w > 0 && at.h > 0;
            if hidden || Self::skipped(t) || sized && !meets(&at, &strip) {
                continue;
            }
            let mut web = web;
            if t == UIA_DocumentControlTypeId {
                // A browser's page starts below its toolbar, that of an app at the top.
                if f64::from(at.y - w.at.y) > 30.0 * w.k {
                    continue;
                }
                web = true;
            }
            if let Some(kind) = Self::kind(&el, t).filter(|_| sized) {
                let (x, y) = (at.x + at.w / 2, at.y + at.h / 2);
                let own = caption.is_some_and(|c| meets(&c, &Rect::new(x, y, 1, 1)));
                if own || !meets(&strip, &Rect::new(x, y, 1, 1)) {
                    continue;
                }
                let number = |p| unsafe { el.GetCachedPropertyValue(p) }.ok();
                let picked = number(UIA_ToggleToggleStatePropertyId).and_then(|v| i32::try_from(&v).ok()) == Some(ToggleState_On.0)
                    || number(UIA_SelectionItemIsSelectedPropertyId).is_some_and(|v| bool::try_from(&v).unwrap_or(false));
                let name = unsafe { el.CachedName() }.map(|s| s.to_string()).unwrap_or_default();
                let on = unsafe { el.CachedIsEnabled() }.map_or(true, |b| b.as_bool());
                let press = !web && kind == Kind::Menu;
                if let Some(id) = self.fields.control(el) {
                    out.push(Tool { id, name: name.trim().chars().take(60).collect(), kind, on, picked, at, press, web });
                }
                continue;
            }
            // Discord's are more than 20 deep.
            if depth < 32 {
                look.extend(self.children(&el).into_iter().map(|e| (e, depth + 1, web)));
            }
        }
        // The parts of the File Explorer's address: a click goes there, pressed they list what is in it.
        let fields: Vec<_> = out.iter().filter(|t| t.kind == Kind::Field).map(|t| t.at).collect();
        for t in out.iter_mut().filter(|t| t.kind == Kind::Menu) {
            let (x, y) = (t.at.x + t.at.w / 2, t.at.y + t.at.h / 2);
            if fields.iter().any(|f| meets(f, &Rect::new(x, y, 1, 1))) {
                (t.kind, t.press) = (Kind::Button, false);
            }
        }
        out
    }

    /// Only menus: the phone clicks everything else in the picture.
    fn press(&mut self, t: &Tool<Control>) -> bool {
        let el = &t.id.el;
        unsafe {
            let same = el.CurrentName().is_ok_and(|n| n.to_string().trim().chars().take(60).eq(t.name.chars()));
            let on = el.CurrentIsEnabled().is_ok_and(|b| b.as_bool());
            let near = el.CurrentBoundingRectangle().is_ok_and(|r| {
                let r = rect(r);
                (r.x + r.w / 2 - t.at.x - t.at.w / 2).abs() < 60 && (r.y + r.h / 2 - t.at.y - t.at.h / 2).abs() < 60
            });
            if !same || !on || !near {
                return false;
            }
            // One that opens a menu may not answer in time.
            let done = |r: windows::core::Result<()>| r.map_or_else(|e| e.code().0 as u32 == 0x8013_1505, |_| true);
            let opens = el.GetCurrentPatternAs::<IUIAutomationExpandCollapsePattern>(UIA_ExpandCollapsePatternId);
            opens.is_ok_and(|p| done(p.Expand()))
                || el.GetCurrentPatternAs::<IUIAutomationInvokePattern>(UIA_InvokePatternId).is_ok_and(|p| done(p.Invoke()))
        }
    }
}
