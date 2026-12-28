#!/bin/bash
# DuoDesk for Linux, the app you connect to other computers with: RustDesk's own
# desktop app with the changes in src/duo_mac.rs, and HD mode (src/duo_hd.rs).
# For PCs (x86-64) with Ubuntu 22.04 or newer. Needs Docker, 20 GB and about an
# hour the first time; nothing is installed outside $WORK.
#
#   duo/build-linux.sh     -> $OUT/DuoDesk-Linux.tar.xz (default ~/dev/duodesk-linux-app)
#   DUO_GAME=1 duo/build-linux.sh   the same with Game mode, which is still being tried out
#
# The archive has an install.sh that puts the app into the user's own folders,
# beside a stock RustDesk (duo/linux/install.sh).
#
# The steps and versions are those of build-rustdesk-linux in flutter-build.yml and
# of bridge.yml: compare after taking a new RustDesk. Left out, because this app is
# never connected to: the service and the capture through DRM.
#
# VCPKG_OVERLAY_PORTS: folders with other recipes for the libraries, for a machine
# that can't reach googlesource.com, where aom and libyuv come from.
# DOCKER_ARGS: more for docker run, such as a proxy.
set -euo pipefail

if [[ "${1:-}" != inside ]]; then
  cd "$(dirname "$0")/.."
  work="${WORK:-$HOME/dev/duodesk-linux-build}"
  out="${OUT:-$HOME/dev/duodesk-linux-app}"
  [[ -z "$(git status --porcelain --untracked-files=no)" ]] || { echo "Commit first: this builds the last commit." >&2; exit 1; }
  commit="$(git rev-parse HEAD)"
  mkdir -p "$work" "$out"
  # A copy of its own, because some of RustDesk's files are changed for the build.
  [[ -d "$work/src" ]] || git clone --quiet --no-checkout "$PWD" "$work/src"
  git -C "$work/src" fetch --quiet "$PWD" "$commit"
  git -C "$work/src" checkout --quiet --force --detach "$commit"
  git -C "$work/src" submodule sync --quiet
  git -C "$work/src" submodule update --init --recursive
  source duo/server.sh # TESTERS=1: for other people, without the owner's server
  docker build --network host -t duodesk-linux ${DOCKER_BUILD_ARGS:-} duo/linux
  overlay=()
  [[ -z "${VCPKG_OVERLAY_PORTS:-}" ]] || overlay=(-v "$VCPKG_OVERLAY_PORTS:/overlay:ro" -e VCPKG_OVERLAY_PORTS=/overlay)
  docker run --rm --network host -e DUO_GAME -e DUO_SERVER -e DUO_SERVER_KEY -v "$work:/work" -v "$out:/out" "${overlay[@]}" ${DOCKER_ARGS:-} \
    duodesk-linux bash /work/src/duo/build-linux.sh inside
  echo "Built $out/DuoDesk-Linux.tar.xz from ${commit:0:9}"
  exit
fi

RUST=1.75.0
FLUTTER=3.24.5
FLUTTER_SHA256=a7c82f551a9eae018e078f6bb186171e5a77920d35a3d75a61d9a593d0a9e4ae
BRIDGE_FLUTTER=3.22.3
BRIDGE=1.80.1
EXPAND=1.0.95
VCPKG=9e593bb18ea69cc5095e012465dcd675a822ed0d
FEATURES=flutter,hwcodec,moonlight,unix-file-copy-paste

export HOME=/work/home RUSTUP_HOME=/work/rustup CARGO_HOME=/work/cargo VCPKG_ROOT=/work/vcpkg
export VCPKG_DEFAULT_BINARY_CACHE=/work/vcpkg-cache PUB_CACHE=/work/pub CARGO_INCREMENTAL=0
mkdir -p "$HOME" "$VCPKG_DEFAULT_BINARY_CACHE"
git config --global --replace-all safe.directory '*'
git config --global advice.detachedHead false
cd /work

flutter_sdk() { # version, SHA-256 or nothing
  [[ ! -x flutter-$1/bin/flutter ]] || return 0
  local f=flutter_linux_$1-stable.tar.xz
  curl -fsSLO "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/$f"
  [[ -z "${2:-}" ]] || sha256sum -c - <<<"$2  $f"
  rm -rf flutter-new && mkdir flutter-new
  tar xf "$f" -C flutter-new && rm "$f"
  mv flutter-new/flutter "flutter-$1" && rmdir flutter-new
}

if [[ ! -x cargo/bin/rustup ]]; then
  curl -fsSL https://static.rust-lang.org/rustup/dist/x86_64-unknown-linux-gnu/rustup-init -o rustup-init
  chmod +x rustup-init && ./rustup-init -y --no-modify-path --profile minimal --default-toolchain $RUST -c rustfmt
fi
export PATH=/work/cargo/bin:$PATH RUSTUP_TOOLCHAIN=$RUST

if [[ ! -x vcpkg/vcpkg ]]; then
  [[ -d vcpkg/.git ]] || git clone --quiet https://github.com/microsoft/vcpkg vcpkg
  git -C vcpkg checkout --quiet $VCPKG
  vcpkg/bootstrap-vcpkg.sh -disableMetrics
fi
# The recipes in vcpkg.json win over the variable, so it is given again. Takes long,
# so the bridge is made beside it.
(cd src && "$VCPKG_ROOT/vcpkg" install --triplet x64-linux --x-install-root="$VCPKG_ROOT/installed" \
  ${VCPKG_OVERLAY_PORTS:+--overlay-ports="$VCPKG_OVERLAY_PORTS"} >/work/libraries.log 2>&1) &
libraries=$!

flutter_sdk $FLUTTER $FLUTTER_SHA256
(cd flutter-$FLUTTER && git apply --reverse --check /work/src/.github/patches/flutter_3.24.4_dropdown_menu_enableFilter.diff 2>/dev/null ||
  git -C /work/flutter-$FLUTTER apply /work/src/.github/patches/flutter_3.24.4_dropdown_menu_enableFilter.diff)

# The bridge is made as RustDesk makes it, with an older Flutter, in a copy: that
# takes other versions of some packages.
want=$(cat src/src/flutter_ffi.rs src/.github/workflows/bridge.yml | sha256sum)
if [[ "$(cat bridge/done 2>/dev/null)" != "$want" ]]; then
  flutter_sdk $BRIDGE_FLUTTER
  [[ -x cargo/bin/cargo-expand ]] || cargo install cargo-expand --version $EXPAND --locked
  [[ -x cargo/bin/flutter_rust_bridge_codegen ]] ||
    cargo install flutter_rust_bridge_codegen --version $BRIDGE --features uuid --locked
  rm -rf bridge && mkdir bridge
  cp -a src bridge/src
  (
    export PATH=/work/flutter-$BRIDGE_FLUTTER/bin:$PATH
    cd bridge/src
    sed -i 's/extended_text: 14.0.0/extended_text: 13.0.0/' flutter/pubspec.yaml
    git apply .github/patches/flutter_3.22_bridge_pubspec.lock.diff
    (cd flutter && flutter pub get --enforce-lockfile)
    flutter_rust_bridge_codegen --rust-input ./src/flutter_ffi.rs \
      --dart-output ./flutter/lib/generated_bridge.dart --c-output ./flutter/macos/Runner/bridge_generated.h
    cp --parents src/bridge_generated.rs src/bridge_generated.io.rs \
      flutter/lib/generated_bridge.dart flutter/lib/generated_bridge.freezed.dart ..
  )
  rm -rf bridge/src/target
  echo "$want" > bridge/done
fi
cp bridge/src/src/bridge_generated*.rs src/src/
cp bridge/src/flutter/lib/generated_bridge*.dart src/flutter/lib/
wait $libraries || { tail -60 /work/libraries.log >&2; exit 1; }

cd src
export PATH=/work/flutter-$FLUTTER/bin:$PATH
# Its own name, so that Linux doesn't take it for the RustDesk beside it. Done here
# and not in the sources, which stay RustDesk's.
sed -i -e 's/set(BINARY_NAME "rustdesk")/set(BINARY_NAME "duodesk")/' \
  -e 's/set(APPLICATION_ID ".*")/set(APPLICATION_ID "io.github.hugostiglitz8.duodesk")/' flutter/linux/CMakeLists.txt
sed -i -e 's/load_icon(theme, "rustdesk"/load_icon(theme, "duodesk"/' \
  -e 's/_set_title(\(.*\), "rustdesk")/_set_title(\1, "DuoDesk")/' flutter/linux/my_application.cc

cargo build --locked --release --lib --features $FEATURES
(cd flutter && flutter pub get --enforce-lockfile && flutter build linux --release)

app=/work/package/DuoDesk
rm -rf /work/package && mkdir -p $app
cp -a flutter/build/linux/x64/release/bundle $app/app
# The window's corner shows this one before RustDesk's own.
cp duo/linux/duodesk.png $app/app/data/flutter_assets/assets/icon.png
cp duo/linux/install.sh duo/linux/uninstall.sh duo/linux/duodesk.desktop $app/
cp duo/linux/duodesk.png $app/
git rev-parse HEAD > $app/version.txt
# Small enough for Claude to hand over (25 MB).
tar -C /work/package -cf - DuoDesk | xz -9 -T0 > /out/DuoDesk-Linux.tar.xz
chown -R --reference=/out /out/DuoDesk-Linux.tar.xz
