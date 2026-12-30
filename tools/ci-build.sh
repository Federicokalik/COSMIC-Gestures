#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Run only in the throwaway CI container with a copy of the checkout.
set -euo pipefail
[[ -f /.dockerenv && $PWD == /work && $EUID == 0 ]] || exit 2
case "$1" in
 arch)
    pacman -Syu --noconfirm --needed base-devel git rust just clang meson ninja libinput seatd libdisplay-info libxkbcommon pixman mesa wayland python openssl fontconfig ttf-dejavu dbus libxcb cosmic-comp cosmic-workspaces cosmic-app-library
    ;;
 fedora)
    dnf -y install dnf5-plugins git cargo rust just rpm-build gcc-c++ clang-devel make cmake meson ninja-build libinput-devel "pkgconfig(libseat)" libdisplay-info-devel libxkbcommon-devel pixman-devel mesa-libgbm-devel mesa-libEGL-devel wayland-devel fontconfig-devel dbus-devel libxcb-devel systemd-devel openssl openssl-devel bsdtar sudo cosmic-comp cosmic-workspaces cosmic-app-library
    ;;
 popos)
    export DEBIAN_FRONTEND=noninteractive
    apt-get update
    apt-get install -y curl ca-certificates gnupg
    if grep -q '^ID=ubuntu$' /etc/os-release; then
        curl -fsSL https://apt.pop-os.org/release/pool/noble/keyring/356a75e405d00a23889998d2e8f2508a9e67b535/pop-keyring_1.0.0~1641313934~24.04~356a75e_all.deb -o /tmp/keyring.deb
        echo 'c259ecb956c0eda137b3f71e2d547d5e3440b518f96b9fe7f925644039129081  /tmp/keyring.deb' | sha256sum -c -
        dpkg-deb -x /tmp/keyring.deb /tmp/popkeys
        install -m644 /tmp/popkeys/usr/share/keyrings/pop-archive-keyring.gpg /usr/share/keyrings/pop.gpg
        echo 'deb [signed-by=/usr/share/keyrings/pop.gpg] https://apt.pop-os.org/release noble main' > /etc/apt/sources.list.d/pop.list
        apt-get update
    fi
    apt-get install -y --no-install-recommends build-essential git curl ca-certificates just pkg-config libudev-dev libgbm-dev libxkbcommon-dev libegl1-mesa-dev libwayland-dev libinput-dev libdbus-1-dev libsystemd-dev libseat-dev libdisplay-info-dev libpixman-1-dev libfontconfig-dev libclang-dev libxcb1-dev meson ninja-build libssl-dev openssl cosmic-comp cosmic-workspaces cosmic-app-library
    ;;
 *) exit 2 ;;
esac
useradd -m builder
chown -R builder /work
exec runuser -u builder -- bash tools/ci-user.sh "$@"
