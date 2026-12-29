//! What is in Windows' taskbar, for the phone's dock: the pinned apps in their
//! order, then the other open ones in the order they were opened. Windows has no
//! way to ask for that. The pins are in the registry, and the rest is known from
//! the windows, so it doesn't matter how much of the taskbar fits on the screen.

/// A pinned app.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Pin {
    /// What starts it, and names it for the phone while it isn't open.
    pub id: String,
    pub name: String,
    /// The program its shortcut starts, and with what. Empty for store apps.
    pub program: String,
    pub args: String,
    /// The name Windows groups the windows in the taskbar by. May be missing.
    pub model: String,
}

/// An open app: its id everywhere else, and the name of the kind above.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Open {
    pub id: String,
    pub name: String,
    pub model: String,
}

/// The value "Favorites": for each pin a 0, its length and its item ID list. 255
/// ends it.
pub fn lists(mut data: &[u8]) -> Vec<&[u8]> {
    let mut out = vec![];
    while let [0, a, b, c, d, rest @ ..] = data {
        let n = u32::from_le_bytes([*a, *b, *c, *d]) as usize;
        // Ours to hand to Windows, which believes what is in there.
        if n < 4 || n > rest.len() || !whole(&rest[..n]) {
            break;
        }
        out.push(&rest[..n]);
        data = &rest[n..];
    }
    out
}

/// Every item says how long it is, and an empty one ends the list.
fn whole(mut list: &[u8]) -> bool {
    while let [a, b, ..] = list {
        let n = u16::from_le_bytes([*a, *b]) as usize;
        if n == 0 {
            return true;
        }
        if n < 2 || n > list.len() {
            return false;
        }
        list = &list[n..];
    }
    false
}

fn file(path: &str) -> &str {
    path.rsplit('\\').next().unwrap_or(path)
}

impl Pin {
    fn same_name(&self, o: &Open) -> bool {
        !self.model.is_empty() && self.model.eq_ignore_ascii_case(&o.model)
    }

    fn starts(&self, o: &Open) -> bool {
        if self.program.is_empty() {
            return false;
        }
        // One that updates itself is started through its updater (Discord, Slack).
        if let Some((_, exe)) = self.args.split_once("--processStart") {
            let exe = exe.trim_start_matches(['=', ' ']).trim_matches('"').split(['"', ' ']).next().unwrap_or_default();
            let folder = &self.program[..self.program.len() - file(&self.program).len()];
            return !exe.is_empty() && file(&o.id).eq_ignore_ascii_case(exe)
                && o.id.to_lowercase().starts_with(&folder.to_lowercase());
        }
        // A web page as an app is another pin of the same browser.
        !self.args.contains("--app") && self.program.eq_ignore_ascii_case(&o.id)
    }
}

/// In the taskbar's order, with the id of the open app where there is one.
pub fn line(pins: &[Pin], open: &[Open]) -> Vec<(String, String)> {
    let mut left: Vec<&Open> = open.iter().collect();
    let mut mine: Vec<Option<&Open>> = vec![None; pins.len()];
    // The sure ones first.
    for same in [Pin::same_name, Pin::starts] {
        for (pin, mine) in pins.iter().zip(&mut mine).filter(|(_, m)| m.is_none()) {
            if let Some(i) = left.iter().position(|o| same(pin, o)) {
                *mine = Some(left.remove(i));
            }
        }
    }
    let pinned = pins.iter().zip(mine).map(|(p, o)| (o.map_or(&p.id, |o| &o.id).clone(), p.name.clone()));
    pinned.chain(left.iter().map(|o| (o.id.clone(), o.name.clone()))).collect()
}

/// Keeps the order in which apps were opened: `now` in any order.
pub fn in_order(before: &mut Vec<String>, now: Vec<Open>) -> Vec<Open> {
    before.retain(|id| now.iter().any(|o| o.id == *id));
    for o in &now {
        if !before.contains(&o.id) {
            before.push(o.id.clone());
        }
    }
    let place = |o: &Open| before.iter().position(|id| *id == o.id);
    let mut now = now;
    now.sort_by_key(place);
    now
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pin(id: &str, program: &str, args: &str, model: &str) -> Pin {
        Pin { id: id.into(), name: id.to_uppercase(), program: program.into(), args: args.into(), model: model.into() }
    }

    fn open(id: &str, model: &str) -> Open {
        Open { id: id.into(), name: file(id).into(), model: model.into() }
    }

    #[test]
    fn the_pins_in_the_registry() {
        let list = |n: u8| vec![n + 2, 0].into_iter().chain(std::iter::repeat_n(7, n as usize)).chain([0, 0]).collect::<Vec<u8>>();
        let (a, b) = (list(3), list(9));
        let mut data = vec![];
        for l in [&a, &b] {
            data.push(0);
            data.extend((l.len() as u32).to_le_bytes());
            data.extend(l);
        }
        data.push(255);
        assert_eq!(lists(&data), [&a[..], &b[..]]);
        assert_eq!(lists(&data[..data.len() - 4]), [&a[..]]); // cut off
        data[5] = 200; // an item longer than its list
        assert!(lists(&data).is_empty());
        assert!(lists(&[255]).is_empty() && lists(&[]).is_empty());
    }

    #[test]
    fn pins_first_then_the_rest() {
        let pins = [
            pin("explorer.lnk", r"C:\Windows\explorer.exe", "", "Microsoft.Windows.Explorer"),
            pin("mail.lnk", r"C:\Chrome\chrome.exe", "--profile-directory=Default --app-id=abc", "Chrome._crx_abc"),
            pin("chrome.lnk", r"C:\Chrome\chrome.exe", "", "Chrome"),
            pin("chat.lnk", r"C:\Me\Chat\Update.exe", "--processStart \"Chat.exe\"", "com.chat"),
            pin(r"shell:AppsFolder\Term!App", "", "", "Term!App"),
        ];
        let now = [
            open(r"D:\Game\game.exe", ""),
            open(r"c:\chrome\Chrome.exe", ""),
            open(r"C:\Me\Chat\app-1.2\chat.exe", ""),
            open(r"C:\WindowsApps\Term\wt.exe", "Term!App"),
        ];
        let ids: Vec<_> = line(&pins, &now).into_iter().map(|l| l.0).collect();
        assert_eq!(ids, ["explorer.lnk", "mail.lnk", r"c:\chrome\Chrome.exe", r"C:\Me\Chat\app-1.2\chat.exe",
            r"C:\WindowsApps\Term\wt.exe", r"D:\Game\game.exe"]);
        // A pin keeps its own name.
        assert_eq!(line(&pins, &now)[2].1, "CHROME.LNK");
    }

    #[test]
    fn in_the_order_they_were_opened() {
        let mut before = vec![];
        let ids = |v: Vec<Open>| v.into_iter().map(|o| o.id).collect::<Vec<_>>();
        assert_eq!(ids(in_order(&mut before, vec![open("a", ""), open("b", "")])), ["a", "b"]);
        assert_eq!(ids(in_order(&mut before, vec![open("c", ""), open("b", ""), open("a", "")])), ["a", "b", "c"]);
        // Closed and opened again: at the end.
        in_order(&mut before, vec![open("c", ""), open("b", "")]);
        assert_eq!(ids(in_order(&mut before, vec![open("a", ""), open("c", ""), open("b", "")])), ["b", "c", "a"]);
    }
}
