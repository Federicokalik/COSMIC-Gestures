#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail
mkdir -p rpm
cat > native.spec <<SPEC
Name: $NAME
Version: $VERSION
Release: $REVISION
Epoch: $EPOCH
Summary: COSMIC Gestures
License: $LICENSE_ID
%global debug_package %{nil}
%global __os_install_post %{nil}
SPEC
if [[ $NAME == cosmic-gestures ]]; then
    echo 'Requires: python3, openssl, bsdtar, cosmic-term, sudo, dnf5-plugins' >> native.spec
fi
cat >> native.spec <<'SPEC'
%description
COSMIC Gestures for the COSMIC desktop
%install
cp -a "$PAYLOAD/." "%{buildroot}/"
%files
SPEC
(cd "$PAYLOAD"; find usr -type f -o -type l) | sed 's@^@/@' >> native.spec
rpmbuild --define "_topdir $PWD/rpm" -bb native.spec
mv "rpm/RPMS/x86_64/"*.rpm "$OUTPUT"
