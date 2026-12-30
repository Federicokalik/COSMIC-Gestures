#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Release builds pin the archive hash and tag here. A checkout uses its local modules.
set -euo pipefail
root=$(cd -- "$(dirname -- "$0")" && pwd -P)
tag=''
sha=''
if [[ -n $tag ]]; then
    work=$(mktemp -d)
    trap 'rm -rf -- "$work"' EXIT
    curl -fsSL --proto '=https' --proto-redir '=https' \
        "https://github.com/Federicokalik/COSMIC-Gestures/releases/download/$tag/cosmic-gestures.tar.gz" \
        -o "$work/source.tar.gz"
    (cd "$work" && printf '%s  source.tar.gz\n' "$sha" | sha256sum --check -)
    tar -xzf "$work/source.tar.gz" -C "$work"
    root=$work/cosmic-gestures
fi
python3 "$root/installer/cli.py" manager
