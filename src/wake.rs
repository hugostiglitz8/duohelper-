//! Waking other computers on this network for the phone, which may be far away and
//! couldn't send it itself: iOS lets no app send to a whole network without Apple's
//! permission. The usual signal ("magic packet", Wake-on-LAN) goes out on every
//! network this computer is in. Nothing answers it.
//!
//! The phone knows the other computer's addresses from its own helper, which puts
//! them into `hello`. DuoDisplay's Wake.swift does the same on a Mac.

use serde_json::Value;
use std::net::{Ipv4Addr, UdpSocket};

pub type Mac = [u8; 6];
const MOST: usize = 8;
/// "Discard": nobody listens there, the network card looks at every packet.
const PORT: u16 = 9;

/// A network this computer is in: its address there and everybody's.
#[derive(Debug, PartialEq)]
pub struct Net {
    pub own: Ipv4Addr,
    pub all: Ipv4Addr,
}

impl Net {
    pub fn new(own: Ipv4Addr, bits: u8) -> Option<Self> {
        // Two computers or one: a tunnel, not a network.
        if own.is_loopback() || own.is_unspecified() || own.is_link_local() || !(1..=30).contains(&bits) {
            return None;
        }
        Some(Self { own, all: Ipv4Addr::from(u32::from(own) | u32::MAX >> bits) })
    }
}

/// One card's address, not a group's and not an empty one.
pub fn read(s: &str) -> Option<Mac> {
    let mut mac = [0; 6];
    let mut parts = s.split([':', '-']);
    for b in &mut mac {
        let p = parts.next().filter(|p| p.len() == 2 && p.bytes().all(|c| c.is_ascii_hexdigit()))?;
        *b = u8::from_str_radix(p, 16).ok()?;
    }
    (parts.next().is_none() && usable(&mac)).then_some(mac)
}

pub fn usable(mac: &[u8]) -> bool {
    mac.len() == 6 && mac[0] & 1 == 0 && mac.iter().any(|b| *b != 0)
}

pub fn write(mac: &Mac) -> String {
    mac.map(|b| format!("{b:02x}")).join(":")
}

pub fn packet(mac: &Mac) -> Vec<u8> {
    let mut p = vec![0xff; 6];
    p.extend(mac.repeat(16));
    p
}

/// {"cmd":"wake","macs":[..]}: true if it went out on at least one network. That
/// says nothing about the other computer.
pub fn wake(v: &Value) -> bool {
    let macs: Vec<Mac> = v["macs"].as_array().into_iter().flatten().take(MOST).filter_map(|m| read(m.as_str()?)).collect();
    send(&macs, &platform_nets(), PORT)
}

fn send(macs: &[Mac], nets: &[Net], port: u16) -> bool {
    let mut sent = false;
    for net in nets {
        // From this address, so that it leaves by this card.
        let Ok(s) = UdpSocket::bind((net.own, 0)) else { continue };
        if s.set_broadcast(true).is_err() {
            continue;
        }
        for mac in macs {
            // One can get lost. The phone asks again as well.
            for _ in 0..3 {
                sent |= s.send_to(&packet(mac), (net.all, port)).is_ok();
            }
        }
    }
    sent
}

/// This computer's own, for the phone to keep.
pub fn own() -> Vec<String> {
    let mut all: Vec<String> = platform_macs().iter().filter(|m| usable(&m[..])).map(write).collect();
    all.sort();
    all.dedup();
    all.truncate(MOST);
    all
}

/// Real cards that are in a network now. Not those of virtual machines.
#[cfg(target_os = "linux")]
fn platform_macs() -> Vec<Mac> {
    let cards = std::fs::read_dir("/sys/class/net").into_iter().flatten().flatten().map(|e| e.path());
    cards
        .filter(|p| p.join("device").exists())
        .filter(|p| std::fs::read_to_string(p.join("operstate")).is_ok_and(|s| s.trim() == "up"))
        .filter_map(|p| read(std::fs::read_to_string(p.join("address")).ok()?.trim()))
        .collect()
}

#[cfg(target_os = "linux")]
fn platform_nets() -> Vec<Net> {
    let mut nets = vec![];
    let mut first = std::ptr::null_mut();
    // SAFETY: getifaddrs fills a list that stays valid until freeifaddrs; every
    // pointer in it is checked before it is read, and only read as IPv4 if it is.
    unsafe {
        if libc::getifaddrs(&mut first) != 0 {
            return nets;
        }
        let v4 = |a: *const libc::sockaddr| {
            (!a.is_null() && (*a).sa_family as i32 == libc::AF_INET)
                .then(|| u32::from_be((*a.cast::<libc::sockaddr_in>()).sin_addr.s_addr))
        };
        let mut at = first;
        while let Some(i) = at.as_ref() {
            at = i.ifa_next;
            let flags = i.ifa_flags as i32;
            if flags & libc::IFF_UP == 0 || flags & libc::IFF_BROADCAST == 0 {
                continue;
            }
            if let (Some(own), Some(mask)) = (v4(i.ifa_addr), v4(i.ifa_netmask)) {
                nets.extend(Net::new(own.into(), mask.count_ones() as u8));
            }
        }
        libc::freeifaddrs(first);
    }
    nets
}

#[cfg(windows)]
fn platform_macs() -> Vec<Mac> {
    windows_cards().into_iter().filter_map(|(mac, _)| mac).collect()
}

#[cfg(windows)]
fn platform_nets() -> Vec<Net> {
    windows_cards().into_iter().flat_map(|(_, nets)| nets).collect()
}

/// Cable and Wi-Fi cards that are in a network now. The virtual ones of Hyper-V and
/// the like count as cable too: asking them as well does no harm.
#[cfg(windows)]
fn windows_cards() -> Vec<(Option<Mac>, Vec<Net>)> {
    use windows::Win32::NetworkManagement::IpHelper::*;
    use windows::Win32::NetworkManagement::Ndis::IfOperStatusUp;
    use windows::Win32::Networking::WinSock::{AF_INET, SOCKADDR_IN};
    const CABLE: u32 = 6;
    const WIFI: u32 = 71;
    let flags = GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST | GAA_FLAG_SKIP_DNS_SERVER;
    let mut size = 32 * 1024u32;
    let mut cards = vec![];
    // It may have grown between two calls.
    for _ in 0..4 {
        let mut room = vec![0u64; (size as usize).div_ceil(8)];
        let first = room.as_mut_ptr().cast::<IP_ADAPTER_ADDRESSES_LH>();
        // SAFETY: `room` has `size` bytes, is aligned for the list, and outlives
        // every pointer into it.
        unsafe {
            match GetAdaptersAddresses(AF_INET.0 as u32, flags, None, Some(first), &mut size) {
                0 => {}
                111 => continue, // ERROR_BUFFER_OVERFLOW: `size` says how much
                _ => return cards,
            }
            let mut at = first.cast_const();
            while let Some(a) = at.as_ref() {
                at = a.Next;
                if a.OperStatus != IfOperStatusUp || ![CABLE, WIFI].contains(&a.IfType) {
                    continue;
                }
                let mac = a.PhysicalAddress.get(..a.PhysicalAddressLength as usize).and_then(|m| m.try_into().ok());
                let mut nets = vec![];
                let mut ip = a.FirstUnicastAddress.cast_const();
                while let Some(u) = ip.as_ref() {
                    ip = u.Next;
                    let Some(sa) = u.Address.lpSockaddr.as_ref().filter(|s| s.sa_family == AF_INET) else { continue };
                    let own = (*std::ptr::from_ref(sa).cast::<SOCKADDR_IN>()).sin_addr.S_un.S_addr;
                    nets.extend(Net::new(u32::from_be(own).into(), u.OnLinkPrefixLength));
                }
                cards.push((mac, nets));
            }
        }
        break;
    }
    cards
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn addresses() {
        let mac = [0x02, 0xab, 0, 1, 2, 0xff];
        assert_eq!(read("02:AB:00:01:02:ff"), Some(mac));
        assert_eq!(read("02-ab-00-01-02-ff"), Some(mac));
        assert_eq!(write(&mac), "02:ab:00:01:02:ff");
        for no in ["", "02:ab:00:01:02", "02:ab:00:01:02:ff:00", "02:ab:00:01:02:+f", "00:00:00:00:00:00", "ff:ff:ff:ff:ff:ff", "2:ab:0:1:2:ff"] {
            assert_eq!(read(no), None, "{no}");
        }
        assert!(own().iter().all(|m| read(m).is_some()));
    }

    #[test]
    fn networks() {
        let net = |a: [u8; 4], bits| Net::new(a.into(), bits).map(|n| n.all.octets());
        assert_eq!(net([192, 0, 2, 7], 24), Some([192, 0, 2, 255]));
        assert_eq!(net([10, 1, 2, 3], 22), Some([10, 1, 3, 255]));
        assert_eq!(net([127, 0, 0, 1], 8), None);
        assert_eq!(net([169, 254, 3, 4], 16), None);
        assert_eq!(net([100, 64, 0, 1], 32), None);
    }

    #[test]
    fn goes_out() {
        let there = UdpSocket::bind("127.0.0.1:0").unwrap();
        there.set_read_timeout(Some(std::time::Duration::from_secs(2))).unwrap();
        let port = there.local_addr().unwrap().port();
        let mac = [2, 0, 0, 0, 0, 9];
        let here = Net { own: Ipv4Addr::LOCALHOST, all: Ipv4Addr::LOCALHOST };
        assert!(send(&[mac], &[here], port));
        let mut buf = [0; 200];
        let n = there.recv(&mut buf).unwrap();
        assert_eq!(n, 102);
        assert_eq!(buf[..6], [0xff; 6]);
        assert!(buf[6..n].chunks(6).all(|c| c == mac));
        // Nothing to send isn't a success.
        assert!(!wake(&json!({"cmd": "wake", "macs": ["nonsense"]})));
        assert!(!wake(&json!({"cmd": "wake"})));
    }
}
