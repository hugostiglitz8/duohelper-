//! Real touches: what one or two fingers do on the phone, the computer gets as
//! fingers on its own screen. So Windows scrolls, glides and zooms by itself.
//!
//!   {"cmd":"touch","t":1234,"at":[[1,310,900],[2,500,1200]]}
//!       the fingers that are down now, each with its number and where it is, in
//!       the computer's pixels; one that is missing was lifted. "t": when, in
//!       milliseconds of the phone's own clock.
//!   {"cmd":"touch","off":true}   it was something else after all: no tap, no glide
//!   {"cmd":"touch","stop":true}  a finger is on the phone: what still glides stops

use serde_json::Value;
use std::time::{Duration, Instant};

/// Two are enough to zoom. Windows takes up to ten.
const MOST: usize = 10;
/// How much later than on the phone, at most, so that the pace is right.
const SLACK: Duration = Duration::from_millis(80);

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Phase {
    Down,
    Move,
    Up,
    /// Gone, and it does nothing.
    Off,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Contact {
    /// From 0.
    pub id: usize,
    pub x: i32,
    pub y: i32,
    pub phase: Phase,
}

struct Finger {
    /// The phone's number for it.
    n: i64,
    /// It came down too close to the edge, so all of its way is a little beside.
    by: (f64, f64),
    at: (f64, f64),
}

#[derive(Default)]
pub struct Touches {
    down: [Option<Finger>; MOST],
}

impl Touches {
    pub fn any(&self) -> bool {
        self.down.iter().any(Option::is_some)
    }

    fn contact(id: usize, f: &Finger, phase: Phase) -> Contact {
        Contact { id, x: f.at.0.round() as i32, y: f.at.1.round() as i32, phase }
    }

    /// What Windows is to hear: always all fingers that are down. `lands` says
    /// where one that lands there should; `keeps` keeps it on the screen.
    pub fn read(
        &mut self,
        m: &Value,
        lands: impl Fn(f64, f64) -> (f64, f64),
        keeps: impl Fn(f64, f64) -> (f64, f64),
    ) -> Vec<Contact> {
        if m["off"] == true {
            return self.end();
        }
        let Some(at) = m["at"].as_array() else { return vec![] };
        let now: Vec<(i64, f64, f64)> =
            at.iter().filter_map(|f| Some((f[0].as_i64()?, f[1].as_f64()?, f[2].as_f64()?))).collect();
        let mut out = vec![];
        for (id, slot) in self.down.iter_mut().enumerate() {
            let Some(f) = slot else { continue };
            if let Some(&(_, x, y)) = now.iter().find(|n| n.0 == f.n) {
                f.at = keeps(x + f.by.0, y + f.by.1);
                out.push(Self::contact(id, f, Phase::Move));
            } else {
                out.push(Self::contact(id, f, Phase::Up));
                *slot = None;
            }
        }
        for &(n, x, y) in &now {
            if self.down.iter().flatten().any(|f| f.n == n) {
                continue;
            }
            // Not the place of one that is lifted right now.
            let free = |id: &usize| self.down[*id].is_none() && out.iter().all(|c| c.id != *id);
            let Some(id) = (0..MOST).find(free) else { break };
            let to = lands(x, y);
            let f = Finger { n, by: (to.0 - x, to.1 - y), at: to };
            out.push(Self::contact(id, &f, Phase::Down));
            self.down[id] = Some(f);
        }
        out
    }

    /// Windows forgets a finger that it doesn't hear of.
    pub fn still(&self) -> Vec<Contact> {
        self.all(Phase::Move)
    }

    pub fn end(&mut self) -> Vec<Contact> {
        let out = self.all(Phase::Off);
        *self = Self::default();
        out
    }

    fn all(&self, phase: Phase) -> Vec<Contact> {
        self.down.iter().enumerate().filter_map(|(id, f)| Some(Self::contact(id, f.as_ref()?, phase))).collect()
    }
}

/// How fast a page glides on depends on when the last moves came. On their way
/// some catch up with others, so they get the phone's pace again.
#[derive(Default)]
pub struct Pace {
    /// The phone's time, and ours for it.
    from: Option<(f64, Instant)>,
}

impl Pace {
    /// `first`: a new touch begins.
    pub fn due(&mut self, t: f64, first: bool, now: Instant) -> Instant {
        let (t0, start) = self.from.filter(|_| !first).unwrap_or((t, now));
        let due = start + Duration::from_secs_f64(((t - t0) / 1000.0).clamp(0.0, 3600.0));
        let due = due.clamp(now, now + SLACK);
        self.from = Some((t, due));
        due
    }
}

#[cfg(test)]
mod tests {
    use super::Phase::*;
    use super::*;
    use serde_json::json;

    fn read(t: &mut Touches, m: Value) -> Vec<(usize, i32, i32, Phase)> {
        // A screen of 1000 x 2000, whose own edges begin at 20.
        t.read(&m, |x, y| (x.clamp(20.0, 980.0), y.clamp(20.0, 1980.0)), |x, y| (x.clamp(0.0, 999.0), y.clamp(0.0, 1999.0)))
            .into_iter()
            .map(|c| (c.id, c.x, c.y, c.phase))
            .collect()
    }

    #[test]
    fn fingers() {
        let t = &mut Touches::default();
        assert_eq!(read(t, json!({"at": [[7, 100, 200]]})), [(0, 100, 200, Down)]);
        assert_eq!(read(t, json!({"at": [[7, 100, 180.4]]})), [(0, 100, 180, Move)]);
        assert_eq!(read(t, json!({"at": [[7, 100, 170], [9, 300, 400]]})), [(0, 100, 170, Move), (1, 300, 400, Down)]);
        assert_eq!(t.still().len(), 2);
        // The first one is lifted, where it was.
        assert_eq!(read(t, json!({"at": [[9, 310, 400]]})), [(0, 100, 170, Up), (1, 310, 400, Move)]);
        assert_eq!(read(t, json!({"at": []})), [(1, 310, 400, Up)]);
        assert!(!t.any());
        assert_eq!(read(t, json!({"at": []})), []);
        read(t, json!({"at": [[1, 50, 50]]}));
        assert_eq!(read(t, json!({"off": true})), [(0, 50, 50, Off)]);
        assert!(!t.any());
        assert_eq!(read(t, json!({"at": "x"})), []);
        assert_eq!(read(t, json!({"at": [[1, "x", 2], 4]})), []);
    }

    #[test]
    fn beside_the_edge() {
        let t = &mut Touches::default();
        assert_eq!(read(t, json!({"at": [[1, 2, 1999]]})), [(0, 20, 1980, Down)]);
        // Just as far as the finger.
        assert_eq!(read(t, json!({"at": [[1, 2, 1899]]})), [(0, 20, 1880, Move)]);
        assert_eq!(read(t, json!({"at": [[1, 2, 3000]]})), [(0, 20, 1999, Move)]);
    }

    #[test]
    fn many() {
        let t = &mut Touches::default();
        let all: Vec<_> = (0..14).map(|n| json!([n, n, 100])).collect();
        assert_eq!(read(t, json!({"at": all})).len(), MOST);
    }

    #[test]
    fn pace() {
        let mut p = Pace::default();
        let ms = Duration::from_millis;
        let a = Instant::now();
        assert_eq!(p.due(500.0, true, a), a);
        assert_eq!(p.due(508.0, false, a + ms(9)), a + ms(9));
        // Three at once, the first 30 too late.
        assert_eq!(p.due(516.0, false, a + ms(47)), a + ms(47));
        assert_eq!(p.due(524.0, false, a + ms(47)), a + ms(55));
        assert_eq!(p.due(532.0, false, a + ms(48)), a + ms(63));
        // Never far behind, and a clock that jumps does nothing.
        assert_eq!(p.due(9000.0, false, a + ms(70)), a + ms(150));
        assert_eq!(p.due(1.0, false, a + ms(160)), a + ms(160));
        assert_eq!(p.due(3.0, true, a + ms(200)), a + ms(200));
    }
}
