//! DuoDesk for Mac, Windows and Linux: what makes this build ours and not RustDesk's own app.
//!
//! Only for connecting to other computers. One that is connected *to* keeps
//! stock RustDesk, which can sit beside this app: the name keeps settings, logs
//! and sockets apart, and nothing here is installed as a service. Every line
//! below uses what RustDesk itself offers for branded clients
//! (`read_custom_client`), so a new RustDesk version needs no work here.

use base::config::keys;
use hbb_common::config;

/// Another name when built for trying things out, so that it has settings of its own.
const APP_NAME: &str = match option_env!("DUO_APP_NAME") {
    Some(name) => name,
    None => "DuoDesk",
};
#[cfg(target_os = "macos")]
const ORG: &str = "io.github.hugostiglitz8";

/// The server a build starts with, and its public key, if it has one: duo/server.sh.
/// Without it RustDesk's own public server is the default, as in RustDesk.
const SERVER: Option<&str> = option_env!("DUO_SERVER");
const SERVER_KEY: Option<&str> = option_env!("DUO_SERVER_KEY");

/// The same two, one to a line, from `server.txt` beside the program. The Windows
/// app is built in public, without them; its installer brings this file.
fn server_file() -> Option<(String, String)> {
    let path = std::env::current_exe().ok()?.with_file_name("server.txt");
    two_lines(&std::fs::read_to_string(path).ok()?)
}

fn two_lines(text: &str) -> Option<(String, String)> {
    let mut lines = text.lines().map(|l| l.trim().to_owned());
    let server = lines.next().filter(|s| !s.is_empty())?;
    Some((server, lines.next().unwrap_or_default()))
}

/// Before anything reads a setting.
pub fn apply() {
    *config::APP_NAME.write().unwrap() = APP_NAME.to_owned();
    #[cfg(target_os = "macos")]
    {
        *config::ORG.write().unwrap() = ORG.to_owned();
    }

    let mut hard = config::HARD_SETTINGS.write().unwrap();
    hard.insert("conn-type".to_owned(), "outgoing".to_owned());
    hard.insert("disable-installation".to_owned(), "Y".to_owned());
    drop(hard);

    // On a Mac, DuoDisplay's icon in the menu bar is the one for all of it (the owner).
    config::BUILTIN_SETTINGS
        .write()
        .unwrap()
        .insert(keys::OPTION_HIDE_TRAY.to_owned(), "Y".to_owned());

    // Defaults: what is set in the app's own settings wins.
    let mut defaults = config::DEFAULT_SETTINGS.write().unwrap();
    // the owner's Linux PC couldn't go to sleep while RustDesk had its Nvidia card
    // open for this (2026-11-29). The processor decodes HD instead; the box in the
    // settings turns the card on.
    #[cfg(target_os = "linux")]
    defaults.insert(keys::OPTION_ENABLE_HWCODEC.to_owned(), "N".to_owned());
    let file = server_file();
    let (server, key) = match &file {
        Some((server, key)) => (Some(server.as_str()), Some(key.as_str())),
        None => (SERVER, SERVER_KEY),
    };
    for (key, value) in [
        (keys::OPTION_CUSTOM_RENDEZVOUS_SERVER, server),
        (keys::OPTION_RELAY_SERVER, server),
        (keys::OPTION_KEY, key),
    ] {
        if let Some(value) = value.filter(|v| !v.is_empty()) {
            defaults.insert(key.to_owned(), value.to_owned());
        }
    }
    drop(defaults);

    // On a Mac RustDesk makes an image of every frame, which can't keep up with
    // HD and leaves frames out. The box in the settings still turns it off.
    #[cfg(feature = "moonlight")]
    config::DEFAULT_LOCAL_SETTINGS
        .write()
        .unwrap()
        .insert(keys::OPTION_TEXTURE_RENDER.to_owned(), "Y".to_owned());

    // Whole in the window, with black bars where the shape differs.
    config::DEFAULT_DISPLAY_SETTINGS
        .write()
        .unwrap()
        .insert(keys::OPTION_VIEW_STYLE.to_owned(), "adaptive".to_owned());
}

#[cfg(test)]
mod tests {
    use super::two_lines;

    #[test]
    fn duo_server_file() {
        let two = |a: &str, b: &str| Some((a.to_owned(), b.to_owned()));
        assert_eq!(
            two_lines("host.example\r\nkey=\r\n"),
            two("host.example", "key=")
        );
        assert_eq!(two_lines("host.example"), two("host.example", ""));
        assert_eq!(two_lines("\nkey="), None);
        assert_eq!(two_lines(""), None);
    }
}
