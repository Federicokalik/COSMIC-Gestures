#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
# makepkg must run as a regular user.
cat > PKGBUILD <<'RECIPE'
pkgname=$NAME
pkgver=$VERSION
pkgrel=$REVISION
epoch=$EPOCH
arch=(x86_64)
license=("$LICENSE_ID")
pkgdesc='COSMIC Gestures'
options=('!strip' '!debug')
if [[ $NAME == cosmic-comp ]]; then
    depends=(fontconfig glibc libdisplay-info seatd libinput libxcb libxkbcommon mesa pixman systemd-libs wayland)
else
    depends=(python openssl libarchive cosmic-terminal sudo libxkbcommon wayland fontconfig)
fi
package() {
    cp -a --no-preserve=ownership "$PAYLOAD/." "$pkgdir/"
}
RECIPE
PKGDEST=$PWD makepkg --nodeps --noconfirm
mv ./*.pkg.tar.zst "$OUTPUT"
