# What DuoDesk for Linux is built in: see duo/build-linux.sh. Ubuntu 22.04, so that
# the app runs there and on everything newer. The packages are those that RustDesk
# builds its own Linux app with (build-rustdesk-linux in flutter-build.yml).
FROM ubuntu:22.04
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
    autoconf automake build-essential ca-certificates clang cmake curl git \
    libasound2-dev libayatana-appindicator3-dev libclang-dev libdrm-dev \
    libgstreamer-plugins-base1.0-dev libgstreamer1.0-dev libgtk-3-dev libpam0g-dev \
    libpulse-dev libssl-dev libtool libunwind-dev libva-dev libvdpau-dev libxcb-randr0-dev \
    libxcb-shape0-dev libxcb-xfixes0-dev libxdo-dev libxfixes-dev llvm-dev nasm \
    ninja-build pkg-config python3 unzip wget xz-utils zip
