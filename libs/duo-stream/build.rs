use std::{env, path::Path};

fn main() {
    let root = Path::new("moonlight-common-c");
    if !root.join("enet/host.c").exists() {
        panic!("libs/duo-stream/moonlight-common-c is empty: git submodule update --init --recursive");
    }
    let os = env::var("CARGO_CFG_TARGET_OS").unwrap_or_default();
    let msvc = env::var("CARGO_CFG_TARGET_ENV").as_deref() == Ok("msvc");
    println!("cargo:rerun-if-changed=src/shim.c");
    println!("cargo:rerun-if-changed=moonlight-common-c/src");

    // What enet's CMakeLists.txt finds out by trying.
    let mut enet = cc::Build::new();
    enet.include(root.join("enet/include")).warnings(false);
    for f in ["callbacks", "compress", "host", "list", "packet", "peer", "protocol", "unix", "win32"] {
        enet.file(root.join(format!("enet/{f}.c")));
    }
    let has: &[&str] = if os == "windows" {
        &["GETADDRINFO", "GETNAMEINFO", "INET_PTON", "INET_NTOP", "QOS_FLOWID", "PQOS_FLOWID"]
    } else {
        &["FCNTL", "IOCTL", "POLL", "GETADDRINFO", "GETNAMEINFO", "INET_PTON", "INET_NTOP", "MSGHDR_FLAGS"]
    };
    for h in has {
        enet.define(&format!("HAS_{h}"), "1");
    }
    enet.define("HAS_SOCKLEN_T", "1");
    enet.compile("duo_enet");

    let mut lib = cc::Build::new();
    let mut sources: Vec<_> = std::fs::read_dir(root.join("src"))
        .unwrap()
        .map(|e| e.unwrap().path())
        .filter(|p| p.extension().map_or(false, |e| e == "c"))
        // Its cryptography needs OpenSSL or Mbed TLS; ours is src/crypto.rs.
        .filter(|p| !p.ends_with("PlatformCrypto.c"))
        .collect();
    sources.sort();
    lib.files(sources)
        .file(root.join("nanors/rs.c"))
        .file(root.join("nanors/deps/obl/oblas_common.c"))
        .file(root.join("nanors/deps/obl/oblas_lite.c"))
        .file("src/shim.c")
        .include(root.join("src"))
        .include(root.join("enet/include"))
        .include(root.join("nanors"))
        .include(root.join("nanors/deps"))
        .include(root.join("nanors/deps/obl"))
        .define("HAS_SOCKLEN_T", None)
        .define("NDEBUG", None)
        .warnings(false);
    if msvc {
        lib.std("c11").flag("/experimental:c11atomics");
    } else {
        lib.std("gnu11");
    }
    lib.compile("duo_moonlight");

    if os == "windows" {
        println!("cargo:rustc-link-lib=ws2_32");
        println!("cargo:rustc-link-lib=winmm");
    }
}
