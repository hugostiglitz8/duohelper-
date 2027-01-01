//! Moving the windows about from the phone: with a finger, by their corners, and
//! snapped to a side, one beside the other. The same on every system, which only
//! has to say where the windows are and put them somewhere (`Desk`). Same rules
//! as DuoDisplay's Unfolded.swift and WindowMove.

use serde_json::{json, Value};
use std::collections::{HashMap, VecDeque};
use std::time::{Duration, Instant};

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Rect {
    pub x: i32,
    pub y: i32,
    pub w: i32,
    pub h: i32,
}

impl Rect {
    pub const fn new(x: i32, y: i32, w: i32, h: i32) -> Self {
        Rect { x, y, w, h }
    }
    fn right(self) -> i32 {
        self.x + self.w
    }
    fn bottom(self) -> i32 {
        self.y + self.h
    }
    fn has(self, x: i32, y: i32) -> bool {
        (self.x..self.right()).contains(&x) && (self.y..self.bottom()).contains(&y)
    }
    fn shared(self, o: Rect) -> i64 {
        let w = self.right().min(o.right()) - self.x.max(o.x);
        let h = self.bottom().min(o.bottom()) - self.y.max(o.y);
        if w > 0 && h > 0 { i64::from(w) * i64::from(h) } else { 0 }
    }
    /// In the middle of `o`, across or down, where it sticks out but would fit.
    pub fn within(self, o: Rect) -> Rect {
        let side = |at: i32, size: i32, from: i32, room: i32| {
            if size <= room && (at < from || at + size > from + room) { from + (room - size) / 2 } else { at }
        };
        Rect { x: side(self.x, self.w, o.x, o.w), y: side(self.y, self.h, o.y, o.h), ..self }
    }
    /// In parts of the screen, as the phone wants it.
    fn part(self, s: Rect) -> Value {
        let p = |v: i32, of: i32| (f64::from(v) / f64::from(of.max(1)) * 1e5).round() / 1e5;
        json!([p(self.x - s.x, s.w), p(self.y - s.y, s.h), p(self.w, s.w), p(self.h, s.h)])
    }
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Win {
    pub n: i64,
    pub rect: Rect,
    /// Maximized or full screen.
    pub full: bool,
    pub moves: bool,
    pub sizes: bool,
}

/// The main screen.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Room {
    pub screen: Rect,
    /// Without the bars that windows keep clear of.
    pub area: Rect,
    /// Those that can be seen, front to back.
    pub windows: Vec<Win>,
    /// Menus and the like, in front of all of them.
    pub popups: Vec<Rect>,
}

/// What a system has to do.
pub trait Desk {
    fn room(&mut self) -> Option<Room>;
    /// Also takes one that is maximized. Returns where it really is then: some
    /// windows don't take every size.
    fn place(&mut self, n: i64, to: Rect) -> Rect;
    fn maximize(&mut self, n: i64);
    /// To the front, also if it is minimized.
    fn raise(&mut self, n: i64);
    /// Shows where a window goes when it is let go.
    fn outline(&mut self, at: Option<Rect>);
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Side {
    Full,
    Left,
    Right,
    Top,
    Bottom,
}
use Side::*;

impl Side {
    fn name(self) -> &'static str {
        match self {
            Full => "full",
            Left => "left",
            Right => "right",
            Top => "top",
            Bottom => "bottom",
        }
    }
    fn across(self) -> Side {
        match self {
            Left => Right,
            Right => Left,
            Top => Bottom,
            Bottom => Top,
            Full => Full,
        }
    }
    fn level(self) -> bool {
        matches!(self, Left | Right)
    }
    /// How far it reaches into the desktop from there.
    fn depth(self, r: Rect) -> i32 {
        if self.level() { r.w } else { r.h }
    }
    fn strip(self, z: i32, d: Rect) -> Rect {
        match self {
            Left => Rect { w: z, ..d },
            Right => Rect { x: d.right() - z, w: z, ..d },
            Top => Rect { h: z, ..d },
            Bottom => Rect { y: d.bottom() - z, h: z, ..d },
            Full => d,
        }
    }
    fn half(self, d: Rect) -> Rect {
        self.strip((self.depth(d) + 1) / 2, d)
    }
    /// The screen was turned: the left half becomes the upper one, and back.
    fn turned(self, d: Rect) -> Side {
        match (self, d.w >= d.h) {
            (Top, true) => Left,
            (Bottom, true) => Right,
            (Left, false) => Top,
            (Right, false) => Bottom,
            _ => self,
        }
    }
}

/// Along one side of the desktop, from one end to the other, however deep.
fn docked(f: Rect, d: Rect) -> Option<Side> {
    let at = |a: i32, b: i32| (a - b).abs() < 6;
    let about = |a: i32, b: i32| (a - b).abs() < 40; // sizes in steps, as terminals have
    let some = |v: i32, of: i32| (0.12..=0.9).contains(&(f64::from(v) / f64::from(of.max(1))));
    if at(f.y, d.y) && about(f.bottom(), d.bottom()) && some(f.w, d.w) {
        return if at(f.x, d.x) { Some(Left) } else { about(f.right(), d.right()).then_some(Right) };
    }
    if at(f.x, d.x) && about(f.right(), d.right()) && some(f.h, d.h) {
        return if at(f.y, d.y) { Some(Top) } else { about(f.bottom(), d.bottom()).then_some(Bottom) };
    }
    None
}

/// Which part of the screen a window goes to when the finger lets go here. Full
/// only in the middle of the top. `k`: pixels to a point.
fn zone(x: i32, y: i32, s: Rect, top: i32, k: i32) -> Option<Side> {
    if y - s.y <= top && (x - s.x - s.w / 2).abs() < s.w / 5 {
        return Some(Full);
    }
    let edge = 36 * k;
    let (l, r) = (x - s.x <= edge, s.right() - x <= edge);
    if !l && !r {
        return None;
    }
    // Held upright there is no room side by side.
    Some(if s.w < s.h {
        if y < s.y + s.h / 2 { Top } else { Bottom }
    } else if l {
        Left
    } else {
        Right
    })
}

/// The window itself is up at the top, in the middle, and the finger goes on
/// towards the middle of the top. `already`: it stays until the window clearly goes.
fn up_top(w: Rect, high: bool, up: i32, trail: &VecDeque<(Instant, i32, i32)>, already: bool, s: Rect) -> bool {
    let off = f64::from((w.x + w.w / 2 - s.x - s.w / 2).abs()) / f64::from(s.w.max(1));
    if !high || up <= 20 || off >= if already { 0.2 } else { 0.14 } {
        return false;
    }
    if already {
        return true;
    }
    let (Some(a), Some(b)) = (trail.front(), trail.back()) else { return false };
    if a.2 - b.2 <= 4 {
        return false;
    }
    // Where it would reach the top.
    let x = f64::from(b.1) + f64::from(b.1 - a.1) * f64::from(b.2 - s.y) / f64::from(a.2 - b.2);
    (x - f64::from(s.x + s.w / 2)).abs() < f64::from(s.w) * 0.3
}

/// Clearly a window, with room for others around it.
fn sensible(d: Rect) -> (i32, i32) {
    let p = |v: i32, k: f64| (f64::from(v) * k).round() as i32;
    if d.w >= d.h { (p(d.w, 0.66), p(d.h, 0.8)) } else { (p(d.w, 0.86), p(d.h, 0.58)) }
}

struct Grab {
    n: i64,
    from: Rect,
    /// The room, as it was when the finger came.
    screen: Rect,
    area: Rect,
    corner: Option<String>,
    /// Its free edge is dragged, not the window; and the window beyond that edge.
    side: Option<(Side, Option<i64>)>,
    /// Its size from before it was snapped, until it is pulled out.
    old: Option<(i32, i32)>,
    landed: Option<i32>,
    trail: VecDeque<(Instant, i32, i32)>,
    to: Option<Side>,
}

/// Until an app that was asked for has a window.
struct Opening {
    app: String,
    beside: i64,
    since: Instant,
}

#[derive(Default)]
pub struct Mover {
    grab: Option<Grab>,
    /// The size a snapped window had before.
    unsnapped: HashMap<i64, (i32, i32)>,
    /// Laid at a side, though they couldn't take that size.
    laid: HashMap<i64, (Side, Rect, Rect)>,
    opening: Option<Opening>,
    /// Put there lately: a window that is only just opening moves once more.
    settling: Option<(i64, Side, i64, Instant)>,
    /// Where they go on a screen that was turned.
    turning: Vec<(i64, Option<Side>, Rect)>,
}

fn no() -> Vec<Value> {
    vec![json!({"type": "move", "ok": false})]
}

impl Mover {
    fn side(&self, w: &Win, d: Rect) -> Option<Side> {
        if w.full {
            return None;
        }
        docked(w.rect, d).or_else(|| {
            let (k, r, on) = self.laid.get(&w.n)?;
            let near = |a: i32, b: i32| (a - b).abs() < 24;
            (*on == d && near(r.x, w.rect.x) && near(r.y, w.rect.y) && near(r.w, w.rect.w) && near(r.h, w.rect.h))
                .then_some(*k)
        })
    }

    /// The window snapped at the other side, unless another lies over it.
    fn partner(&self, n: i64, f: Rect, k: Side, room: &Room) -> Option<Win> {
        let d = room.area;
        let rest = k.across().strip((k.depth(d) - k.depth(f)).max(0), d);
        for w in room.windows.iter().filter(|w| w.n != n) {
            if self.side(w, d) == Some(k.across()) {
                return Some(w.clone());
            }
            if w.rect.shared(rest) > i64::from(rest.w) * i64::from(rest.h) / 2 {
                return None;
            }
        }
        None
    }

    fn meet(a: Rect, b: Rect, k: Side, d: Rect) -> bool {
        (k.depth(a) + k.depth(b) - k.depth(d)).abs() < 44
    }

    /// A half, or what the one at the other side leaves.
    fn target(&self, k: Side, n: i64, room: &Room) -> Rect {
        let h = k.half(room.area);
        match self.partner(n, h, k, room) {
            Some(p) if k != Full => k.strip(k.depth(room.area) - k.depth(p.rect), room.area),
            _ => h,
        }
    }

    /// Puts it at that side, `z` deep. Some windows take more or less; it stays
    /// at its side all the same. Returns what it took.
    fn lay(&mut self, desk: &mut dyn Desk, n: i64, k: Side, z: i32, d: Rect) -> i32 {
        let mut got = desk.place(n, k.strip(z, d));
        let took = k.depth(got);
        if matches!(k, Right | Bottom) && (took - z).abs() > 1 {
            let at = k.strip(took, d);
            got = desk.place(n, Rect { w: got.w, h: got.h, ..at });
        }
        self.laid.insert(n, (k, got, d));
        took
    }

    /// Both, with `z` for the first. The one that gets smaller goes first, since
    /// it may not want to be that small.
    fn share(&mut self, desk: &mut dyn Desk, a: i64, k: Side, z: i32, b: i64, now: i32, d: Rect) {
        let all = k.depth(d);
        if z < now {
            let took = self.lay(desk, a, k, z, d);
            self.lay(desk, b, k.across(), all - took, d);
        } else {
            let took = self.lay(desk, b, k.across(), all - z, d);
            self.lay(desk, a, k, all - took, d);
        }
    }

    /// One message of the phone's. `k`: pixels to a point. Returns what to answer.
    pub fn handle(&mut self, desk: &mut dyn Desk, v: &Value, k: i32) -> Vec<Value> {
        let flag = |s: &str| v[s] == true;
        self.turning.clear();
        if flag("snap") {
            return self.snap_front(desk);
        }
        if flag("begin") {
            return self.begin(desk, v);
        }
        if flag("end") {
            let out = self.drop(desk);
            self.grab = None;
            return out;
        }
        if flag("drop") {
            return self.drop(desk);
        }
        if let Some(n) = v["fill"].as_i64() {
            self.fill(desk, n);
            return vec![];
        }
        if let (Some(x), Some(y)) = (v["x"].as_f64(), v["y"].as_f64()) {
            let f = v["finger"].as_array().and_then(|f| Some((f.first()?.as_f64()?, f.get(1)?.as_f64()?)));
            return self.drag(desk, x.round() as i32, y.round() as i32, f, k);
        }
        vec![]
    }

    fn begin(&mut self, desk: &mut dyn Desk, v: &Value) -> Vec<Value> {
        self.grab = None;
        self.settling = None;
        desk.outline(None);
        let Some(room) = desk.room() else { return no() };
        let (s, d) = (room.screen, room.area);
        let corner = v["corner"].as_str().map(String::from);
        let edge = v["edge"] == true;
        let mut w = room.windows.first().cloned();
        if let Some(p) = v["at"].as_array() {
            let at = |i: usize, z: i32| (p.get(i).and_then(Value::as_f64).unwrap_or(-1.0) * f64::from(z)) as i32;
            let (x, y) = (s.x + at(0, s.w), s.y + at(1, s.h));
            w = room.windows.iter().find(|w| w.rect.has(x, y)).cloned().filter(|w| !w.full);
            let Some(w) = &w else { return vec![json!({"type": "move", "ok": false, "none": true})] };
            desk.raise(w.n);
        }
        let Some(mut w) = w else { return no() };
        if w.full && v["shrink"] == true && w.sizes {
            let z = sensible(d);
            let r = Rect::new(d.x + (d.w - z.0) / 2, d.y + (d.h - z.1) / 2, z.0, z.1);
            w.rect = desk.place(w.n, r);
            w.full = false;
        }
        if w.full || !w.moves || (edge || corner.is_some()) && !w.sizes {
            return no();
        }
        let at = self.side(&w, d);
        let side = if edge {
            let Some(k) = at else { return no() };
            let other = self.partner(w.n, w.rect, k, &room).filter(|p| Self::meet(w.rect, p.rect, k, d));
            Some((k, other.map(|p| p.n)))
        } else {
            None
        };
        let old = if at.is_some() && !edge && corner.is_none() { self.unsnapped.get(&w.n).copied() } else { None };
        self.grab = Some(Grab {
            n: w.n, from: w.rect, screen: s, area: d, corner, side, old,
            landed: None, trail: VecDeque::new(), to: None,
        });
        vec![json!({"type": "move", "ok": true, "w": s.w, "h": s.h})]
    }

    fn drag(&mut self, desk: &mut dyn Desk, x: i32, y: i32, finger: Option<(f64, f64)>, k: i32) -> Vec<Value> {
        let Some(mut g) = self.grab.take() else { return vec![] };
        let out = self.drag_it(desk, &mut g, x, y, finger, k);
        self.grab = Some(g);
        out
    }

    fn drag_it(&mut self, desk: &mut dyn Desk, g: &mut Grab, x: i32, y: i32, finger: Option<(f64, f64)>, k: i32) -> Vec<Value> {
        let (s, d) = (g.screen, g.area);
        if let Some((side, other)) = g.side {
            let all = side.depth(d);
            let by = if side.level() { x } else { y };
            let by = if matches!(side, Left | Top) { by } else { -by };
            let z = (side.depth(g.from) + by).clamp(all / 5, all * 4 / 5);
            match other {
                Some(o) => {
                    let now = desk.room().and_then(|r| r.windows.into_iter().find(|w| w.n == g.n));
                    let now = now.map_or(z, |w| side.depth(w.rect));
                    self.share(desk, g.n, side, z, o, now, d);
                }
                None => {
                    self.lay(desk, g.n, side, z, d);
                }
            }
            return vec![];
        }
        if let Some(c) = &g.corner {
            // The corner across from the finger stays where it is.
            let (left, top) = (c.ends_with('l'), c.starts_with('t'));
            let most_w = if left { g.from.right() - s.x } else { s.right() - g.from.x };
            let most_h = if top { g.from.bottom() - s.y } else { s.bottom() - g.from.y };
            let w = (g.from.w + if left { -x } else { x }).clamp(160 * k, most_w.max(160 * k));
            let h = (g.from.h + if top { -y } else { y }).clamp(100 * k, most_h.max(100 * k));
            let at = |w: i32, h: i32| Rect {
                x: if left { g.from.right() - w } else { g.from.x },
                y: if top { g.from.bottom() - h } else { g.from.y },
                w, h,
            };
            let got = desk.place(g.n, at(w, h));
            // Many windows only go down to a size of their own.
            if (left || top) && (got.w, got.h) != (w, h) {
                desk.place(g.n, at(got.w, got.h));
            }
            self.laid.remove(&g.n);
            return vec![];
        }
        let on_screen = finger.map(|f| (s.x + (f.0 * f64::from(s.w)) as i32, s.y + (f.1 * f64::from(s.h)) as i32));
        if let Some((w, h)) = g.old {
            // Snapped: it comes loose, at the size it had, under the finger.
            if x.abs().max(y.abs()) <= 6 * k {
                return vec![];
            }
            g.old = None;
            self.unsnapped.remove(&g.n);
            self.laid.remove(&g.n);
            let (px, py) = on_screen.map_or((g.from.x + g.from.w / 2, g.from.y), |p| (p.0 - x, p.1 - y));
            let along = f64::from(px - g.from.x) / f64::from(g.from.w.max(1));
            let down = f64::from(py - g.from.y) / f64::from(g.from.h.max(1));
            g.from = Rect::new(px - (along * f64::from(w)) as i32, py - (down * f64::from(h)) as i32, w, h);
        }
        // Some of its title bar always stays where a finger can get at it.
        let free = (g.from.x + x, g.from.y + y);
        let r = Rect {
            x: free.0.clamp(s.x + 80 * k - g.from.w, s.right() - 80 * k),
            y: free.1.clamp(d.y, s.bottom() - 40 * k),
            ..g.from
        };
        desk.place(g.n, r);
        let Some((fx, fy)) = on_screen else { return vec![] };
        let start = *g.landed.get_or_insert(fy);
        let now = Instant::now();
        while g.trail.front().is_some_and(|t| now - t.0 > Duration::from_millis(250)) {
            g.trail.pop_front();
        }
        g.trail.push_back((now, fx, fy));
        let top = (start - s.y - 30 * k).max(24 * k).min(90 * k);
        let high = free.1 <= d.y + 4;
        let to = zone(fx, fy, s, top, k)
            .or_else(|| up_top(r, high, start - fy, &g.trail, g.to == Some(Full), s).then_some(Full));
        if to == g.to {
            return vec![];
        }
        g.to = to;
        let room = desk.room();
        desk.outline(to.zip(room.as_ref()).map(|(t, room)| self.target(t, g.n, room)));
        to.map(|t| json!({"type": "snap", "to": t.name()})).into_iter().collect()
    }

    /// The finger is up; it may be put down again.
    fn drop(&mut self, desk: &mut dyn Desk) -> Vec<Value> {
        desk.outline(None);
        let Some(g) = &mut self.grab else { return vec![] };
        g.landed = None;
        g.trail.clear();
        let (n, to, size) = (g.n, g.to.take(), (g.from.w, g.from.h));
        to.map_or(vec![], |k| self.snap(desk, n, k, size))
    }

    fn snap(&mut self, desk: &mut dyn Desk, n: i64, k: Side, size: (i32, i32)) -> Vec<Value> {
        if k == Full {
            desk.maximize(n);
            return vec![];
        }
        let Some(room) = desk.room() else { return vec![] };
        self.unsnapped.insert(n, size);
        let z = k.depth(self.target(k, n, &room));
        let took = self.lay(desk, n, k, z, room.area);
        let d = room.area;
        let partner = self.partner(n, k.strip(took, d), k, &room);
        if let Some(p) = partner.as_ref().filter(|_| took > z + 4) {
            self.lay(desk, p.n, k.across(), k.depth(d) - took, d);
        }
        let rest = k.across().strip(k.depth(d) - took, d);
        vec![json!({"type": "snapped", "n": n, "to": k.name(), "rest": rest.part(room.screen), "taken": partner.is_some()})]
    }

    /// The front one to the upper half, or the left one on a wide screen.
    fn snap_front(&mut self, desk: &mut dyn Desk) -> Vec<Value> {
        self.grab = None;
        let Some(room) = desk.room() else { return no() };
        let Some(w) = room.windows.first().filter(|w| w.moves && w.sizes).cloned() else { return no() };
        let (s, d) = (room.screen, room.area);
        self.grab = Some(Grab {
            n: w.n, from: w.rect, screen: s, area: d, corner: None, side: None, old: None,
            landed: None, trail: VecDeque::new(), to: None,
        });
        let size = if w.full { sensible(d) } else { (w.rect.w, w.rect.h) };
        let mut out = vec![json!({"type": "move", "ok": true, "w": s.w, "h": s.h})];
        out.extend(self.snap(desk, w.n, if d.w < d.h { Top } else { Left }, size));
        out
    }

    /// This one into what the snapped window leaves.
    fn fill(&mut self, desk: &mut dyn Desk, n: i64) {
        let Some((a, room)) = self.grab.as_ref().map(|g| g.n).zip(desk.room()) else { return };
        let Some(first) = room.windows.iter().find(|w| w.n == a).cloned() else { return };
        let d = room.area;
        let Some(k) = self.side(&first, d).filter(|_| a != n) else { return };
        if let Some(w) = room.windows.iter().find(|w| w.n == n && !w.full) {
            self.unsnapped.insert(n, (w.rect.w, w.rect.h));
        }
        desk.raise(n);
        self.beside(desk, n, k.across(), a, d);
        self.settling = Some((n, k.across(), a, Instant::now()));
        let from = desk.room().and_then(|r| r.windows.into_iter().find(|w| w.n == n)).map_or(first.rect, |w| w.rect);
        self.grab = Some(Grab {
            n, from, screen: room.screen, area: d, corner: None, side: None, old: None,
            landed: None, trail: VecDeque::new(), to: None,
        });
    }

    /// `n` at that side, up to the window `a` across from it.
    fn beside(&mut self, desk: &mut dyn Desk, n: i64, k: Side, a: i64, d: Rect) {
        let Some(other) = desk.room().and_then(|r| r.windows.into_iter().find(|w| w.n == a)) else { return };
        let room = k.depth(d) - k.depth(other.rect);
        let took = self.lay(desk, n, k, room, d);
        if took > room + 4 {
            self.lay(desk, a, k.across(), k.depth(d) - took, d);
        }
    }

    /// Asked for an app that may have to open first.
    pub fn fill_app(&mut self, app: &str) {
        if let Some(g) = &self.grab {
            self.opening = Some(Opening { app: app.into(), beside: g.n, since: Instant::now() });
        }
    }

    /// Ten times a second. `windows`: which app each window belongs to.
    pub fn tick(&mut self, desk: &mut dyn Desk, windows: &[crate::server::Window]) {
        if let Some(o) = &self.opening {
            let found = windows.iter().find(|w| w.app == o.app && w.n != o.beside).map(|w| w.n);
            if found.is_some() || o.since.elapsed() > Duration::from_secs(12) {
                self.opening = None;
            }
            if let Some(n) = found {
                self.fill(desk, n);
            }
        }
        if let Some((n, k, a, since)) = self.settling {
            let Some(room) = desk.room() else { return };
            let find = |n: i64| room.windows.iter().find(|w| w.n == n);
            let still = find(a).is_some_and(|w| self.side(w, room.area) == Some(k.across()));
            if !still || since.elapsed() > Duration::from_millis(2500) {
                self.settling = None;
            } else if find(n).is_some_and(|w| self.side(w, room.area) != Some(k)) {
                self.beside(desk, n, k, a, room.area);
            }
        }
    }

    /// The screen has another size now, `was` is from before: the snapped ones are
    /// snapped again, the others stay in proportion. In one go, because some apps
    /// are still getting used to the new screen; `again` puts them there once more.
    pub fn turned(&mut self, desk: &mut dyn Desk, was: &Room) {
        self.turning.clear();
        let Some(now) = desk.room() else { return };
        let (from, to) = (was.area, now.area);
        if from == to || from.w == 0 || from.h == 0 {
            return;
        }
        self.grab = None;
        // From the back, so that a pair meets once the front one is there.
        for w in was.windows.iter().rev().filter(|w| !w.full && w.moves) {
            if let Some(k) = self.side(w, from) {
                let t = k.turned(to);
                let z = f64::from(k.depth(w.rect)) / f64::from(k.depth(from)) * f64::from(t.depth(to));
                self.turning.push((w.n, Some(t), t.strip(z.round() as i32, to)));
                continue;
            }
            // One that has only one size keeps it, and shows its start.
            let (ww, h) = if w.sizes { (w.rect.w.min(to.w), w.rect.h.min(to.h)) } else { (w.rect.w, w.rect.h) };
            let mid = |v: i32, z: i32, o: i32, of: i32, on: i32, span: i32, size: i32| {
                let m = f64::from(v + z / 2 - o) / f64::from(of) * f64::from(span);
                (on + m.round() as i32 - size / 2).min(on + span - size).max(on)
            };
            let x = mid(w.rect.x, w.rect.w, from.x, from.w, to.x, to.w, ww);
            let y = mid(w.rect.y, w.rect.h, from.y, from.h, to.y, to.h, h);
            self.turning.push((w.n, None, Rect::new(x, y, ww, h)));
        }
        self.again(desk);
    }

    pub fn again(&mut self, desk: &mut dyn Desk) {
        let Some(now) = desk.room() else { return };
        for (n, side, r) in self.turning.clone() {
            // Not those that were closed or made full in the meantime.
            let Some(w) = now.windows.iter().find(|w| w.n == n && !w.full) else { continue };
            match side {
                Some(k) if self.side(w, now.area) != Some(k) => {
                    self.lay(desk, n, k, k.depth(r), now.area);
                }
                None if w.rect != r => {
                    desk.place(n, r);
                }
                _ => {}
            }
        }
    }

    /// One that is bigger than the screen is pulled along, its corner to `x`, `y` in
    /// parts of the screen: only where it doesn't fit, and without a gap at an edge.
    pub fn pan(&self, desk: &mut dyn Desk, front: i64, x: f64, y: f64) {
        let Some(room) = desk.room() else { return };
        let Some(w) = room.windows.iter().find(|w| w.n == front && !w.full) else { return };
        let (s, r) = (room.screen, w.rect);
        let to = |part: f64, now: i32, size: i32, from: i32, span: i32| {
            // Partly off the screen the other way: that is where it starts from.
            let (least, most) = ((from + span - size).min(now), from.max(now));
            if f64::from(size) > f64::from(span) * 1.004 { (from + (part * f64::from(span)).round() as i32).clamp(least, most) } else { now }
        };
        let at = Rect { x: to(x, r.x, r.w, s.x, s.w), y: to(y, r.y, r.h, s.y, s.h), ..r };
        if at != r {
            desk.place(w.n, at);
        }
    }

    /// The front window, if it doesn't fill the screen, and what is around it.
    pub fn frame(&self, room: &Room, front: i64, k: i32) -> Value {
        let s = room.screen;
        // Others can lie on top of it: those that always do.
        let i = room.windows.iter().position(|w| w.n == front && !w.full);
        let Some(i) = i else { return json!({"type": "front-frame", "n": 0}) };
        let w = &room.windows[i];
        let above = room.windows[..i].iter().map(|w| w.rect);
        let clear: Vec<_> = std::iter::once(w.rect).chain(above).chain(room.popups.iter().copied()).take(13).map(|r| r.part(s)).collect();
        let behind = room.windows[i + 1..].iter().any(|o| o.rect.w >= 200 * k && o.rect.h >= 150 * k && o.rect.shared(s) > 0);
        let mut can = vec!["close", "min"];
        if w.sizes {
            can.extend(["full", "resize"]);
        }
        let mut m = json!({
            "type": "front-frame", "n": w.n, "at": w.rect.part(s), "clear": clear, "behind": behind, "can": can,
            "size": [w.rect.w / k, w.rect.h / k],
        });
        if let Some(side) = self.side(w, room.area) {
            let p = self.partner(w.n, w.rect, side, room);
            m["dock"] = side.name().into();
            m["pair"] = p.is_some_and(|p| Self::meet(w.rect, p.rect, side, room.area)).into();
        }
        m
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    struct Fake(Room, Option<Rect>);
    impl Fake {
        fn new(w: i32, h: i32) -> Self {
            let win = |n, x| Win { n, rect: Rect::new(x, 200, 600, 400), full: false, moves: true, sizes: true };
            let screen = Rect::new(0, 0, w, h);
            Fake(Room { screen, area: Rect::new(0, 30, w, h - 30), windows: vec![win(1, 100), win(2, 300)], popups: vec![] }, None)
        }
        fn at(&self, n: i64) -> Rect {
            self.0.windows.iter().find(|w| w.n == n).unwrap().rect
        }
    }
    impl Desk for Fake {
        fn room(&mut self) -> Option<Room> {
            Some(self.0.clone())
        }
        fn place(&mut self, n: i64, to: Rect) -> Rect {
            let w = self.0.windows.iter_mut().find(|w| w.n == n).unwrap();
            w.full = false;
            // Number 2 doesn't get narrower than 500.
            w.rect = if n == 2 { Rect { w: to.w.max(500), ..to } } else { to };
            w.rect
        }
        fn maximize(&mut self, n: i64) {
            self.0.windows.iter_mut().find(|w| w.n == n).unwrap().full = true;
        }
        fn raise(&mut self, n: i64) {
            let i = self.0.windows.iter().position(|w| w.n == n).unwrap();
            let w = self.0.windows.remove(i);
            self.0.windows.insert(0, w);
        }
        fn outline(&mut self, at: Option<Rect>) {
            self.1 = at;
        }
    }

    fn go(m: &mut Mover, d: &mut Fake, v: Value) -> Vec<Value> {
        m.handle(d, &v, 1)
    }

    #[test]
    fn a_window_that_sticks_out() {
        let screen = Rect::new(0, 64, 2912, 1972);
        assert_eq!(Rect::new(1168, 461, 2850, 1240).within(screen), Rect::new(31, 461, 2850, 1240));
        assert_eq!(Rect::new(1168, 1900, 1000, 500).within(screen), Rect::new(1168, 800, 1000, 500));
        // All of it shows, or it is too big for the screen: as it is.
        for r in [Rect::new(10, 70, 900, 800), Rect::new(-163, 462, 2950, 1240)] {
            assert_eq!(r.within(screen), r);
        }
    }

    #[test]
    fn a_finger_moves_and_snaps() {
        let (mut m, mut d) = (Mover::default(), Fake::new(1600, 1000));
        assert_eq!(go(&mut m, &mut d, json!({"begin": true}))[0]["ok"], true);
        go(&mut m, &mut d, json!({"x": 50.0, "y": 20.0, "finger": [0.3, 0.4]}));
        assert_eq!(d.at(1), Rect::new(150, 220, 600, 400));
        let r = go(&mut m, &mut d, json!({"x": -400.0, "y": 20.0, "finger": [0.01, 0.5]}));
        assert_eq!(r[0], json!({"type": "snap", "to": "left"}));
        assert_eq!(d.1, Some(Rect::new(0, 30, 800, 970)));
        let r = go(&mut m, &mut d, json!({"drop": true}));
        assert_eq!((r[0]["to"].as_str(), r[0]["taken"].as_bool()), (Some("left"), Some(false)));
        assert_eq!((d.at(1), d.1), (Rect::new(0, 30, 800, 970), None));
        // The other one beside it, and the edge between them.
        go(&mut m, &mut d, json!({"fill": 2}));
        assert_eq!(d.at(2), Rect::new(800, 30, 800, 970));
        let f = m.frame(&d.0, 2, 1);
        assert_eq!((f["dock"].as_str(), f["pair"].as_bool()), (Some("right"), Some(true)));
        go(&mut m, &mut d, json!({"begin": true, "edge": true}));
        go(&mut m, &mut d, json!({"x": 400.0, "y": 0.0}));
        assert_eq!((d.at(1), d.at(2)), (Rect::new(0, 30, 1100, 970), Rect::new(1100, 30, 500, 970)));
        go(&mut m, &mut d, json!({"end": true}));
        // Pulled out, it has its own size again.
        go(&mut m, &mut d, json!({"begin": true, "at": [0.1, 0.5]}));
        go(&mut m, &mut d, json!({"x": 100.0, "y": 50.0, "finger": [0.3, 0.5]}));
        assert_eq!((d.at(1).w, d.at(1).h), (600, 400));
    }

    #[test]
    fn upright_it_is_above_and_below() {
        let (mut m, mut d) = (Mover::default(), Fake::new(1000, 1600));
        d.0.windows[0].full = true;
        let r = go(&mut m, &mut d, json!({"snap": true}));
        assert_eq!(r[1]["to"], "top");
        assert_eq!(d.at(1), Rect::new(0, 30, 1000, 785));
        let was = d.0.clone();
        d.0.screen = Rect::new(0, 0, 1600, 1000);
        d.0.area = Rect::new(0, 30, 1600, 970);
        m.turned(&mut d, &was);
        assert_eq!(d.at(1), Rect::new(0, 30, 800, 970));
        assert_eq!((d.at(2).w, d.at(2).h), (600, 400));
    }

    #[test]
    fn one_that_is_too_wide_is_pulled_along() {
        let (m, mut d) = (Mover::default(), Fake::new(1000, 1600));
        let was = Rect::new(-100, 200, 1500, 400);
        d.0.windows[0].rect = was;
        for (x, at) in [(0.3, 0), (-0.25, -250), (-3.0, -500), (0.0, 0)] {
            m.pan(&mut d, 1, x, 0.9);
            assert_eq!(d.at(1), Rect { x: at, ..was });
        }
        m.pan(&mut d, 2, -0.5, 0.0);
        assert_eq!(d.at(2).x, 300);
    }

    #[test]
    fn one_under_another_that_is_always_on_top_still_has_its_frame() {
        let d = Fake::new(1600, 1000);
        let f = Mover::default().frame(&d.0, 2, 1);
        assert_eq!((&f["n"], f["clear"].as_array().unwrap().len(), &f["behind"]), (&json!(2), 2, &json!(false)));
        assert_eq!(Mover::default().frame(&d.0, 1, 1)["behind"], true);
    }

    #[test]
    fn the_middle_of_the_top_is_full() {
        let (mut m, mut d) = (Mover::default(), Fake::new(1600, 1000));
        go(&mut m, &mut d, json!({"begin": true}));
        go(&mut m, &mut d, json!({"x": 0.0, "y": 0.0, "finger": [0.5, 0.3]}));
        let r = go(&mut m, &mut d, json!({"x": 0.0, "y": -280.0, "finger": [0.5, 0.02]}));
        assert_eq!(r[0]["to"], "full");
        go(&mut m, &mut d, json!({"end": true}));
        assert!(d.0.windows[0].full);
        assert_eq!(go(&mut m, &mut d, json!({"begin": true}))[0]["ok"], false);
        assert_eq!(go(&mut m, &mut d, json!({"begin": true, "shrink": true}))[0]["ok"], true);
        assert!(!d.0.windows[0].full);
    }

    #[test]
    fn a_corner_stays_put() {
        let (mut m, mut d) = (Mover::default(), Fake::new(1600, 1000));
        go(&mut m, &mut d, json!({"begin": true, "corner": "tl"}));
        go(&mut m, &mut d, json!({"x": 50.0, "y": 30.0}));
        assert_eq!(d.at(1), Rect::new(150, 230, 550, 370));
    }
}
