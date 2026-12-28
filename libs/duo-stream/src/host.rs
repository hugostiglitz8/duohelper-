//! Talking to Sunshine (or Apollo) before the picture: who are you, pairing with
//! a PIN, start and end of a stream. GameStream's protocol: small XML answers
//! over HTTP, and over HTTPS where each side knows the other's certificate.

use crate::{crypto::random, Error, Result};
use aes::cipher::{generic_array::GenericArray, BlockDecrypt, BlockEncrypt, KeyInit};
use ring::{rand::SystemRandom, signature};
use rustls::{
    client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier},
    crypto::{ring::default_provider, verify_tls12_signature, verify_tls13_signature, CryptoProvider},
    pki_types::{pem::PemObject, CertificateDer, PrivateKeyDer, ServerName, UnixTime},
    ClientConfig, ClientConnection, DigitallySignedStruct, SignatureScheme, StreamOwned,
};
use sha2::{Digest, Sha256};
use std::{
    io::{Read, Write},
    net::{IpAddr, TcpStream, ToSocketAddrs},
    sync::Arc,
    time::Duration,
};

pub const DEFAULT_PORT: u16 = 47989;
const TIMEOUT: Duration = Duration::from_secs(5);
/// Starting a stream can wake displays and try encoders.
const LAUNCH_TIMEOUT: Duration = Duration::from_secs(60);
/// The host answers once somebody typed the PIN there.
const PIN_TIMEOUT: Duration = Duration::from_secs(180);
const LONGEST_ANSWER: u64 = 1 << 20;

/// Who we are to every host: made once, then kept.
#[derive(Clone, Debug, PartialEq)]
pub struct Identity {
    pub cert_pem: String,
    pub key_pem: String,
}

impl Identity {
    pub fn new() -> Result<Self> {
        let key = rcgen::KeyPair::generate().map_err(other)?;
        let mut params = rcgen::CertificateParams::new(Vec::new()).map_err(other)?;
        let mut name = rcgen::DistinguishedName::new();
        name.push(rcgen::DnType::CommonName, "DuoDesk");
        params.distinguished_name = name;
        params.not_before = rcgen::date_time_ymd(2025, 1, 1);
        params.not_after = rcgen::date_time_ymd(2055, 1, 1);
        Ok(Self {
            cert_pem: params.self_signed(&key).map_err(other)?.pem(),
            key_pem: key.serialize_pem(),
        })
    }

    /// Tells our pairing from somebody else's.
    fn unique_id(&self) -> String {
        hex(&Sha256::digest(&self.cert_pem)[..8])
    }

    /// What a host lists us as while it waits for our PIN.
    pub fn device_name(&self) -> String {
        format!("DuoDesk-{}", &self.unique_id()[..8])
    }

    fn sign(&self, data: &[u8]) -> Result<Vec<u8>> {
        let key = PrivateKeyDer::from_pem_slice(self.key_pem.as_bytes()).map_err(other)?;
        let rng = SystemRandom::new();
        let key = signature::EcdsaKeyPair::from_pkcs8(
            &signature::ECDSA_P256_SHA256_ASN1_SIGNING,
            key.secret_der(),
            &rng,
        )
        .map_err(other)?;
        Ok(key.sign(&rng, data).map_err(other)?.as_ref().to_vec())
    }
}

/// What a host says about itself.
#[derive(Clone, Debug, Default)]
pub struct Info {
    pub name: String,
    pub app_version: String,
    pub gfe_version: String,
    pub https_port: u16,
    pub codecs: u32,
    pub paired: bool,
    /// The app that is being streamed, or 0.
    pub running: u32,
}

#[derive(Clone, Debug, PartialEq)]
pub struct App {
    pub id: u32,
    pub name: String,
}

/// Size and speed to ask for, and the keys of this one stream.
#[derive(Clone, Debug)]
pub struct Launch {
    pub app: u32,
    pub width: u32,
    pub height: u32,
    pub fps: u32,
    /// Keep the sound on the host's own speakers and send none.
    pub sound_there: bool,
    pub key: [u8; 16],
    pub key_id: i32,
}

/// The IPv4 address of a computer, or its name if it has none. Every request and
/// the stream itself look their address up anew, so look a name up once and give
/// `Host` the result. Apple's lookup of a ".local" name waits 5 seconds for an IPv6 address that most
/// computers don't have, so this asks for IPv4 alone first.
pub fn look_up(name: &str) -> Result<String> {
    if name.parse::<IpAddr>().is_ok() {
        return Ok(name.to_owned());
    }
    #[cfg(unix)]
    if let Some(ip) = ipv4(name) {
        return Ok(ip.to_string());
    }
    let found: Vec<_> = (name, 0).to_socket_addrs()?.collect();
    match found.iter().find(|a| a.is_ipv4()).or(found.first()) {
        Some(a) if a.is_ipv4() => Ok(a.ip().to_string()),
        // An IPv6 address may need its network interface, which only the name brings.
        Some(_) => Ok(name.to_owned()),
        None => Err(Error::Answer("no such computer")),
    }
}

#[cfg(unix)]
fn ipv4(name: &str) -> Option<IpAddr> {
    let name = std::ffi::CString::new(name).ok()?;
    // SAFETY: all zeros is a valid addrinfo. The list is read only after the call
    // succeeded, and AF_INET entries point to a sockaddr_in.
    unsafe {
        let mut want: libc::addrinfo = std::mem::zeroed();
        want.ai_family = libc::AF_INET;
        want.ai_socktype = libc::SOCK_STREAM;
        let mut list = std::ptr::null_mut();
        if libc::getaddrinfo(name.as_ptr(), std::ptr::null(), &want, &mut list) != 0 || list.is_null() {
            return None;
        }
        let first = &*list;
        let ip = (first.ai_family == libc::AF_INET && !first.ai_addr.is_null()).then(|| {
            let a = first.ai_addr.cast::<libc::sockaddr_in>().read_unaligned();
            std::net::Ipv4Addr::from(u32::from_be(a.sin_addr.s_addr)).into()
        });
        libc::freeaddrinfo(list);
        ip
    }
}

#[derive(Clone, Debug)]
pub struct Host {
    /// An IP address, see `look_up`; a name works too, but slower.
    pub address: String,
    pub port: u16,
    /// Its certificate since pairing (DER). Any other is refused.
    pub cert: Option<Vec<u8>>,
}

impl Host {
    pub fn info(&self, me: &Identity) -> Result<Info> {
        // HTTP says where HTTPS is; only HTTPS says whether we are paired.
        let mut info = self.info_at(me, None)?;
        if self.cert.is_some() {
            match self.info_at(me, Some(info.https_port)) {
                Ok(i) => info = i,
                Err(Error::Refused(401, _)) => {}
                Err(e) => return Err(e),
            }
        }
        Ok(info)
    }

    fn info_at(&self, me: &Identity, https: Option<u16>) -> Result<Info> {
        let x = self.get(me, https, "serverinfo", "", TIMEOUT)?;
        let number = |t| tag(&x, t).and_then(|v| v.trim().parse::<u32>().ok());
        Ok(Info {
            name: tag(&x, "hostname").unwrap_or_default(),
            app_version: tag(&x, "appversion").ok_or(Error::Answer("no version"))?,
            gfe_version: tag(&x, "GfeVersion").unwrap_or_default(),
            https_port: number("HttpsPort").filter(|p| *p != 0).unwrap_or(47984) as _,
            codecs: number("ServerCodecModeSupport").unwrap_or(1),
            paired: https.is_some() && number("PairStatus") == Some(1),
            // Some hosts keep naming the last app after it ended.
            running: number("currentgame")
                .filter(|_| tag(&x, "state").map_or(false, |s| s.ends_with("_SERVER_BUSY")))
                .unwrap_or(0),
        })
    }

    /// Returns once the PIN was entered on the host, and gives its certificate.
    /// The PIN proves both ends to each other, so nobody between can join in.
    pub fn pair(&self, me: &Identity, pin: &str) -> Result<Vec<u8>> {
        let result = self.pair_steps(me, pin);
        if result.is_err() {
            self.get(me, None, "unpair", "", TIMEOUT).ok();
        }
        result
    }

    fn pair_steps(&self, me: &Identity, pin: &str) -> Result<Vec<u8>> {
        let info = self.info_at(me, None)?;
        let version = info.app_version.split('.').next().and_then(|v| v.parse::<u32>().ok());
        if version.unwrap_or(0) < 7 {
            return Err(Error::Answer("too old"));
        }
        let step = |https, query: String, timeout| -> Result<String> {
            let x = self.get(me, https, "pair", &format!("devicename={}&updateState=1&{query}", me.device_name()), timeout)?;
            match tag(&x, "paired").as_deref() {
                Some("1") => Ok(x),
                _ => Err(Error::NotPaired),
            }
        };

        let mut salt = [0; 16];
        random(&mut salt);
        let secret_key = Sha256::new().chain_update(salt).chain_update(pin).finalize();
        let ecb = aes::Aes128::new_from_slice(&secret_key[..16]).map_err(other)?;

        // 1. Certificates. The answer comes when the PIN has been typed.
        let x = step(
            None,
            format!("phrase=getservercert&salt={}&clientcert={}", hex(&salt), hex(me.cert_pem.as_bytes())),
            PIN_TIMEOUT,
        )?;
        let theirs = CertificateDer::from_pem_slice(&hex_tag(&x, "plaincert")?).map_err(other)?;
        let their_sign = cert_signature(&theirs)?;
        let mine = CertificateDer::from_pem_slice(me.cert_pem.as_bytes()).map_err(other)?;

        // 2. They prove that they know the PIN, checked at step 4.
        let mut challenge = [0; 16];
        random(&mut challenge);
        let mut sent = challenge.to_vec();
        encrypt(&ecb, &mut sent);
        let x = step(None, format!("clientchallenge={}", hex(&sent)), TIMEOUT)?;
        let mut answer = hex_tag(&x, "challengeresponse")?;
        if answer.len() < 48 || answer.len() % 16 != 0 {
            return Err(Error::Answer("bad challenge"));
        }
        decrypt(&ecb, &mut answer);
        let (their_hash, their_challenge) = (&answer[..32], &answer[32..48]);

        // 3. We prove it to them.
        let mut secret = [0; 16];
        random(&mut secret);
        let mut hash = Sha256::new()
            .chain_update(their_challenge)
            .chain_update(cert_signature(&mine)?)
            .chain_update(secret)
            .finalize()
            .to_vec();
        encrypt(&ecb, &mut hash);
        let x = step(None, format!("serverchallengeresp={}", hex(&hash)), TIMEOUT)?;

        // 4. What they hashed in step 2 has to be this secret, signed by their certificate.
        let their_secret = hex_tag(&x, "pairingsecret")?;
        if their_secret.len() <= 16 {
            return Err(Error::Answer("bad secret"));
        }
        let (their_secret, sign) = their_secret.split_at(16);
        if !signed_by(&theirs, their_secret, sign)? {
            return Err(Error::WrongCertificate);
        }
        let expected = Sha256::new()
            .chain_update(challenge)
            .chain_update(&their_sign)
            .chain_update(their_secret)
            .finalize();
        if expected[..] != *their_hash {
            return Err(Error::WrongPin);
        }
        let mut mine = secret.to_vec();
        mine.extend(me.sign(&secret)?);
        step(None, format!("clientpairingsecret={}", hex(&mine)), TIMEOUT)?;

        // 5. Over HTTPS, which only works if both kept the other's certificate.
        let there = Host {
            cert: Some(theirs.to_vec()),
            ..self.clone()
        };
        let query = format!("devicename={}&updateState=1&phrase=pairchallenge", me.device_name());
        let x = there.get(me, Some(info.https_port), "pair", &query, TIMEOUT)?;
        if tag(&x, "paired").as_deref() != Some("1") {
            return Err(Error::NotPaired);
        }
        Ok(theirs.to_vec())
    }

    pub fn apps(&self, me: &Identity, info: &Info) -> Result<Vec<App>> {
        let x = self.get(me, Some(info.https_port), "applist", "", TIMEOUT)?;
        Ok(x.split("<App>")
            .skip(1)
            .filter_map(|a| {
                Some(App {
                    id: tag(a, "ID")?.trim().parse().ok()?,
                    name: tag(a, "AppTitle")?,
                })
            })
            .collect())
    }

    /// Gives the address of the stream. With something already running there,
    /// that is what we join: the picture is the whole screen either way.
    pub fn launch(&self, me: &Identity, info: &Info, l: &Launch, extra: &str) -> Result<String> {
        let (verb, app) = match info.running {
            0 => ("launch", l.app),
            running => ("resume", running),
        };
        let query = format!(
            "appid={app}&mode={}x{}x{}&additionalStates=1&sops=0&rikey={}&rikeyid={}\
             &localAudioPlayMode={}&surroundAudioInfo=196610&remoteControllersBitmap=0&gcmap=0&gcpersist=0{extra}",
            l.width, l.height, l.fps, hex(&l.key), l.key_id, l.sound_there as u8,
        );
        let x = self.get(me, Some(info.https_port), verb, &query, LAUNCH_TIMEOUT)?;
        Ok(tag(&x, "sessionUrl0").unwrap_or_default())
    }

    /// Ends the app that is being streamed. Only for one that we launched.
    pub fn quit(&self, me: &Identity, info: &Info) -> Result<()> {
        self.get(me, Some(info.https_port), "cancel", "", LAUNCH_TIMEOUT)
            .map(|_| ())
    }

    fn get(&self, me: &Identity, https: Option<u16>, path: &str, query: &str, timeout: Duration) -> Result<String> {
        let mut unique = [0; 16];
        random(&mut unique);
        let and = if query.is_empty() { "" } else { "&" };
        let path = format!("/{path}?uniqueid={}&uuid={}{and}{query}", me.unique_id(), hex(&unique));
        let port = https.unwrap_or(self.port);
        let mut tcp = self.connect(port)?;
        tcp.set_read_timeout(Some(timeout))?;
        tcp.set_write_timeout(Some(TIMEOUT))?;
        let host = if self.address.contains(':') {
            format!("[{}]", self.address)
        } else {
            self.address.clone()
        };
        let request = format!("GET {path} HTTP/1.1\r\nHost: {host}:{port}\r\nConnection: close\r\n\r\n");
        let answer = if https.is_some() {
            let cert = self.cert.clone().ok_or(Error::NotPaired)?;
            let tls = ClientConnection::new(tls_config(me, cert)?, ServerName::try_from("sunshine").map_err(other)?)
                .map_err(other)?;
            exchange(&mut StreamOwned::new(tls, tcp), &request)?
        } else {
            exchange(&mut tcp, &request)?
        };
        check(answer)
    }

    fn connect(&self, port: u16) -> Result<TcpStream> {
        let mut last = None;
        for a in (self.address.as_str(), port).to_socket_addrs()? {
            match TcpStream::connect_timeout(&a, TIMEOUT) {
                Ok(s) => return Ok(s),
                Err(e) => last = Some(e),
            }
        }
        Err(last.map_or(Error::Answer("no such computer"), Error::Io))
    }
}

/// Sends a request and gives the body of the answer.
fn exchange(s: &mut (impl Read + Write), request: &str) -> Result<String> {
    s.write_all(request.as_bytes())?;
    s.flush()?;
    let (mut all, mut part) = (Vec::new(), [0; 8192]);
    loop {
        if let Some(body) = whole_body(&all) {
            return body;
        }
        match s.read(&mut part) {
            Ok(n) if n > 0 && all.len() as u64 + n as u64 <= LONGEST_ANSWER => all.extend_from_slice(&part[..n]),
            // The end, which for some answers is what closes the connection.
            Ok(_) => break,
            Err(e) if e.kind() == std::io::ErrorKind::UnexpectedEof => break,
            Err(e) => return Err(e.into()),
        }
    }
    let (head, body) = split_head(&all).ok_or(Error::Answer("no answer"))?;
    if length(head).map_or(false, |l| body.len() < l) {
        return Err(Error::Answer("cut off"));
    }
    text(head, body)
}

fn split_head(all: &[u8]) -> Option<(&str, &[u8])> {
    let end = all.windows(4).position(|w| w == b"\r\n\r\n")?;
    Some((std::str::from_utf8(&all[..end]).ok()?, &all[end + 4..]))
}

fn length(head: &str) -> Option<usize> {
    head.lines().find_map(|l| {
        let (name, value) = l.split_once(':')?;
        name.eq_ignore_ascii_case("content-length").then(|| value.trim().parse().ok())?
    })
}

fn whole_body(all: &[u8]) -> Option<Result<String>> {
    let (head, body) = split_head(all)?;
    Some(text(head, body.get(..length(head)?)?))
}

fn text(head: &str, body: &[u8]) -> Result<String> {
    let status = head.split_whitespace().nth(1).and_then(|s| s.parse().ok()).unwrap_or(0);
    if status != 200 {
        return Err(Error::Refused(status, String::new()));
    }
    String::from_utf8(body.to_vec()).map_err(other)
}

/// The host's own yes or no is in the XML.
fn check(x: String) -> Result<String> {
    let status = attribute(&x, "status_code").and_then(|s| s.parse::<i64>().ok());
    match status {
        Some(200) => Ok(x),
        Some(s) => Err(Error::Refused(s as _, attribute(&x, "status_message").unwrap_or_default())),
        None => Err(Error::Answer("not a streaming host")),
    }
}

fn attribute(x: &str, name: &str) -> Option<String> {
    let rest = x.split_once(&format!("{name}=\""))?.1;
    Some(plain(rest.split_once('"')?.0))
}

fn tag(x: &str, name: &str) -> Option<String> {
    let rest = x.split_once(&format!("<{name}>"))?.1;
    Some(plain(rest.split_once(&format!("</{name}>"))?.0))
}

fn plain(s: &str) -> String {
    s.replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&apos;", "'")
        .replace("&amp;", "&")
}

fn hex(b: &[u8]) -> String {
    b.iter().map(|b| format!("{b:02x}")).collect()
}

fn hex_tag(x: &str, name: &str) -> Result<Vec<u8>> {
    let h = tag(x, name).ok_or(Error::NotPaired)?;
    let h = h.trim().as_bytes();
    if h.len() % 2 != 0 {
        return Err(Error::Answer("bad hex"));
    }
    h.chunks(2)
        .map(|c| {
            std::str::from_utf8(c)
                .ok()
                .and_then(|c| u8::from_str_radix(c, 16).ok())
                .ok_or(Error::Answer("bad hex"))
        })
        .collect()
}

fn encrypt(key: &aes::Aes128, data: &mut [u8]) {
    for b in data.chunks_exact_mut(16) {
        key.encrypt_block(GenericArray::from_mut_slice(b));
    }
}

fn decrypt(key: &aes::Aes128, data: &mut [u8]) {
    for b in data.chunks_exact_mut(16) {
        key.decrypt_block(GenericArray::from_mut_slice(b));
    }
}

fn cert_signature(der: &[u8]) -> Result<Vec<u8>> {
    let (_, cert) = x509_parser::parse_x509_certificate(der).map_err(other)?;
    Ok(cert.signature_value.data.to_vec())
}

fn signed_by(der: &[u8], data: &[u8], sign: &[u8]) -> Result<bool> {
    let (_, cert) = x509_parser::parse_x509_certificate(der).map_err(other)?;
    let key = signature::UnparsedPublicKey::new(
        &signature::RSA_PKCS1_2048_8192_SHA256,
        &cert.public_key().subject_public_key.data,
    );
    Ok(key.verify(data, sign).is_ok())
}

/// The host's certificate is its own, so only the one from pairing will do.
#[derive(Debug)]
struct OnlyThis(CertificateDer<'static>, Arc<CryptoProvider>);

impl ServerCertVerifier for OnlyThis {
    fn verify_server_cert(
        &self,
        cert: &CertificateDer<'_>,
        _: &[CertificateDer<'_>],
        _: &ServerName<'_>,
        _: &[u8],
        _: UnixTime,
    ) -> std::result::Result<ServerCertVerified, rustls::Error> {
        if *cert == self.0 {
            Ok(ServerCertVerified::assertion())
        } else {
            Err(rustls::CertificateError::ApplicationVerificationFailure.into())
        }
    }

    fn verify_tls12_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> std::result::Result<HandshakeSignatureValid, rustls::Error> {
        verify_tls12_signature(message, cert, dss, &self.1.signature_verification_algorithms)
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> std::result::Result<HandshakeSignatureValid, rustls::Error> {
        verify_tls13_signature(message, cert, dss, &self.1.signature_verification_algorithms)
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        self.1.signature_verification_algorithms.supported_schemes()
    }
}

fn tls_config(me: &Identity, cert: Vec<u8>) -> Result<Arc<ClientConfig>> {
    let provider = Arc::new(default_provider());
    let mine = CertificateDer::from_pem_slice(me.cert_pem.as_bytes()).map_err(other)?;
    let key = PrivateKeyDer::from_pem_slice(me.key_pem.as_bytes()).map_err(other)?;
    let mut config = ClientConfig::builder_with_provider(provider.clone())
        .with_safe_default_protocol_versions()
        .map_err(other)?
        .dangerous()
        .with_custom_certificate_verifier(Arc::new(OnlyThis(cert.into(), provider)))
        .with_client_auth_cert(vec![mine], key)
        .map_err(other)?;
    config.enable_sni = false;
    Ok(Arc::new(config))
}

fn other(e: impl std::fmt::Display) -> Error {
    Error::Other(e.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn xml() {
        let x = "<?xml version=\"1.0\"?>\n<root status_code=\"400\" status_message=\"a &amp; b\"><n>5</n></root>";
        assert_eq!(tag(x, "n").as_deref(), Some("5"));
        assert!(matches!(check(x.into()), Err(Error::Refused(400, m)) if m == "a & b"));
        assert!(matches!(check("<html>".into()), Err(Error::Answer(_))));
    }

    #[test]
    fn names() {
        assert_eq!(look_up("192.168.0.5").unwrap(), "192.168.0.5");
        assert_eq!(look_up("fe80::1").unwrap(), "fe80::1");
        assert_eq!(look_up("localhost").unwrap(), "127.0.0.1");
        assert!(look_up("no such name").is_err());
    }

    #[test]
    fn answers() {
        struct Fake(std::io::Cursor<Vec<u8>>);
        impl Read for Fake {
            fn read(&mut self, b: &mut [u8]) -> std::io::Result<usize> {
                let n = b.len().min(7);
                self.0.read(&mut b[..n])
            }
        }
        impl Write for Fake {
            fn write(&mut self, b: &[u8]) -> std::io::Result<usize> {
                Ok(b.len())
            }
            fn flush(&mut self) -> std::io::Result<()> {
                Ok(())
            }
        }
        let ask = |a: &str| exchange(&mut Fake(std::io::Cursor::new(a.into())), "");
        assert_eq!(ask("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nhi!").unwrap(), "hi");
        assert_eq!(ask("HTTP/1.1 200 OK\r\n\r\nhi!").unwrap(), "hi!");
        assert!(matches!(ask("HTTP/1.1 401 No\r\n\r\n"), Err(Error::Refused(401, _))));
        assert!(matches!(ask("HTTP/1.1 200 OK\r\nContent-Length: 9\r\n\r\nhi"), Err(Error::Answer(_))));
        assert!(ask("").is_err());
    }

    #[test]
    fn identity_signs() {
        let me = Identity::new().unwrap();
        let der = CertificateDer::from_pem_slice(me.cert_pem.as_bytes()).unwrap();
        assert!(!cert_signature(&der).unwrap().is_empty());
        assert!(!me.sign(b"x").unwrap().is_empty());
        assert_eq!(me.unique_id().len(), 16);
        assert_eq!(me.device_name().len(), 16);
    }
}
