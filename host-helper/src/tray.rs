//! What the icon by the clock says and looks like; windows/tray.rs shows it.

/// From the pack in duo/icons, as they are: idle or connected, for a dark or a
/// light taskbar.
pub const ICONS: [[&[u8]; 2]; 2] = [
    [include_bytes!("../windows/tray/idle-dark-taskbar.ico"), include_bytes!("../windows/tray/idle-light-taskbar.ico")],
    [include_bytes!("../windows/tray/connected-dark-taskbar.ico"), include_bytes!("../windows/tray/connected-light-taskbar.ico")],
];
pub fn text(who: &[String]) -> String {
    match who {
        [] => "No device connected".into(),
        [one] => format!("{one} is connected"),
        [all @ .., last] => format!("{} and {last} are connected", all.join(", ")),
    }
}

/// The picture in the .ico that fits best, never one that has to grow if there is
/// a bigger one.
pub fn part(ico: &[u8], side: i32) -> Option<&[u8]> {
    let number = |at: usize| Some(u32::from_le_bytes(ico.get(at..at + 4)?.try_into().ok()?) as usize);
    let count = usize::from(*ico.get(4)?);
    let all = (0..count).map(|i| 6 + 16 * i);
    let big = |e: &usize| i32::from(ico[*e]);
    let e = all.clone().filter(|e| big(e) >= side).min_by_key(big).or(all.max_by_key(big))?;
    let (len, from) = (number(e + 8)?, number(e + 12)?);
    ico.get(from..from + len)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn who_is_here() {
        let say = |n: &[&str]| text(&n.iter().map(|s| s.to_string()).collect::<Vec<_>>());
        assert_eq!(say(&[]), "No device connected");
        assert_eq!(say(&["iPhone"]), "iPhone is connected");
        assert_eq!(say(&["iPhone", "MacBook Pro"]), "iPhone and MacBook Pro are connected");
    }

    #[test]
    fn the_right_size_of_each() {
        for ico in ICONS.iter().flatten() {
            for (side, want) in [(16, 16), (17, 20), (32, 32), (36, 40), (64, 48)] {
                let png = part(ico, side).unwrap();
                assert_eq!(&png[1..4], b"PNG");
                assert_eq!(u32::from_be_bytes(png[16..20].try_into().unwrap()), want);
            }
        }
    }
}
