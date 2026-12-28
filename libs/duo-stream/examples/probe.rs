//! Tries a Sunshine host from a terminal, without DuoDesk.
//!
//!   probe ADDRESS[:PORT] info
//!   probe ADDRESS pair PIN          type the PIN in Sunshine's page meanwhile
//!   probe ADDRESS name              what Sunshine lists us as while it waits
//!   probe ADDRESS stream SECONDS WIDTHxHEIGHTxFPS KBPS [h264|h265] [pad]
//!
//! Keeps who we are, and the host's certificate, in $DUO_PROBE (default ./duo-probe).
//! `stream` writes the video to stream.h264 or stream.h265 there; with `pad` a
//! controller is there too, which presses A and moves its left stick once. With
//! DUO_CURSOR set it hides the host's mouse pointer first, as the app does.

use duo_stream::*;
use std::{env, fs, io::Write, path::PathBuf, sync::mpsc, time::*};

struct Print;
impl log::Log for Print {
    fn enabled(&self, _: &log::Metadata) -> bool {
        true
    }
    fn log(&self, r: &log::Record) {
        if r.target().starts_with("duo_stream") {
            eprintln!("  {}", r.args());
        }
    }
    fn flush(&self) {}
}

fn main() -> std::result::Result<(), Box<dyn std::error::Error>> {
    log::set_logger(&Print).map_err(|e| e.to_string())?;
    log::set_max_level(log::LevelFilter::Debug);
    let args: Vec<String> = env::args().skip(1).collect();
    let arg = |i: usize| args.get(i).map(|s| s.as_str()).ok_or("see the top of probe.rs");
    let dir = PathBuf::from(env::var("DUO_PROBE").unwrap_or("duo-probe".into()));
    fs::create_dir_all(&dir)?;
    let (cert, key, theirs) = (dir.join("cert.pem"), dir.join("key.pem"), dir.join("host.der"));
    if !key.exists() {
        let me = Identity::new()?;
        fs::write(&cert, me.cert_pem)?;
        fs::write(&key, me.key_pem)?;
    }
    let me = Identity {
        cert_pem: fs::read_to_string(cert)?,
        key_pem: fs::read_to_string(key)?,
    };
    let (address, port) = match arg(0)?.split_once(':') {
        Some((a, p)) if !p.contains(':') => (a, p.parse()?),
        _ => (arg(0)?, DEFAULT_PORT),
    };
    let host = Host {
        address: address.into(),
        port,
        cert: fs::read(&theirs).ok(),
    };
    match arg(1)? {
        "info" => {
            let info = host.info(&me)?;
            println!("{info:?}");
            if info.paired {
                println!("{:?}", host.apps(&me, &info)?);
            }
        }
        "name" => println!("{}", me.device_name()),
        "pair" => {
            fs::write(theirs, host.pair(&me, arg(2)?)?)?;
            println!("paired");
        }
        "stream" => {
            let seconds: u64 = arg(2)?.parse()?;
            let mode: Vec<u32> = arg(3)?.split('x').map(|n| n.parse()).collect::<std::result::Result<_, _>>()?;
            let codec = arg(5).unwrap_or("");
            let settings = Settings {
                width: mode[0],
                height: mode[1],
                fps: mode[2],
                kbps: arg(4)?.parse()?,
                h264: codec != "h265",
                h265: codec != "h264",
                sound_there: false,
                slices: 1,
            };
            let (send, events) = mpsc::channel();
            let send = std::sync::Mutex::new(send);
            let began = Instant::now();
            let stream = Stream::start(&host, &me, &settings, || true, move |e| {
                send.lock().unwrap().send(e).ok();
            })?;
            println!("started after {} ms", began.elapsed().as_millis());
            if args.last().map_or(false, |a| a == "pad") {
                input::pad_arrived(0, 1, input::PadKind::Xbox, true);
                let pressed = input::Pad {
                    buttons: input::pad::A,
                    left: (i16::MAX, 0),
                    ..Default::default()
                };
                input::pad(0, 1, &pressed);
                std::thread::sleep(Duration::from_millis(200));
                input::pad(0, 1, &input::Pad::default());
            }
            let hide = env::var_os("DUO_CURSOR").is_some();
            if hide {
                stream.toggle_cursor();
            }
            let (mut second, mut seen) = (Instant::now(), stream.stats());
            let (mut file, mut sound, mut keys, mut first) = (None, 0, 0, None);
            let end = Instant::now() + Duration::from_secs(seconds);
            while let Some(left) = end.checked_duration_since(Instant::now()) {
                if second.elapsed() >= Duration::from_secs(1) {
                    let now = stream.stats();
                    println!(
                        "  {} frames, {} new, {} lost, {} KB",
                        now.frames - seen.frames,
                        now.fresh - seen.fresh,
                        now.lost - seen.lost,
                        (now.bytes - seen.bytes) / 1024
                    );
                    (second, seen) = (Instant::now(), now);
                }
                match events.recv_timeout(left) {
                    Ok(Event::Video { codec, key, data }) => {
                        first.get_or_insert_with(|| began.elapsed());
                        keys += key as u32;
                        let name = if codec == Codec::H264 { "stream.h264" } else { "stream.h265" };
                        if file.is_none() {
                            file = Some(fs::File::create(dir.join(name))?);
                        }
                        file.as_mut().unwrap().write_all(&data)?;
                    }
                    Ok(Event::Sound(_)) => sound += 1,
                    Ok(e) => {
                        println!("{e:?}");
                        if let Event::Ended(_) = e {
                            break;
                        }
                    }
                    Err(_) => break,
                }
            }
            let (s, rtt) = (stream.stats(), stream.round_trip_ms());
            let n = s.frames.max(1);
            println!(
                "{} frames ({keys} key), {} kbps, first after {:?}, computer {:.1} ms, receiving {:.1} ms, round trip {rtt:?} ms, {sound} sound packets",
                s.frames,
                s.bytes * 8 / 1000 / seconds.max(1),
                first,
                s.host_tenth_ms as f64 / 10.0 / n as f64,
                s.receive_us as f64 / 1000.0 / n as f64,
            );
            if hide {
                stream.toggle_cursor();
                std::thread::sleep(Duration::from_millis(100));
            }
            drop(stream);
            println!("stopped");
        }
        _ => return Err("info, pair or stream".into()),
    }
    Ok(())
}
