#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail
depends='python3, openssl, cosmic-term, sudo, libwayland-client0, libxkbcommon0, libfontconfig1'
if [[ $NAME == cosmic-comp ]]; then
    depends=$(dpkg-query -W -f='${Depends}' cosmic-comp)
fi
mkdir -p "$PAYLOAD/DEBIAN"
cat > "$PAYLOAD/DEBIAN/control" <<CONTROL
Package: $NAME
Version: $TARGET
Architecture: amd64
Maintainer: COSMIC Gestures <noreply@github.com>
Depends: $depends
Description: COSMIC Gestures ($LICENSE_ID)
CONTROL
dpkg-deb --root-owner-group --build "$PAYLOAD" "$OUTPUT"
