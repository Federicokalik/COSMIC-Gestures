#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Call only on screenshots reviewed for public release. Does not stage or upload.
set -euo pipefail
[[ $# == 2 ]] || { echo "Usage: bash tools/screenshots.sh OVERVIEW.png APPS.png" >&2; exit 2; }
root=$(cd -- "$(dirname -- "$0")"/.. && pwd -P)
for path in "$@"; do
    [[ -f $path && $(file -b --mime-type -- "$path") == image/png ]] ||
        { echo 'Both inputs must be PNG files.' >&2; exit 1; }
done
if cmp -s -- "$1" "$2"; then echo 'The screenshots are identical.' >&2; exit 1; fi
cd_dir="$root/docs/screenshots"
mkdir -p "$cd_dir"
temp=$(mktemp "$root/.readme.XXXXXXXX")
trap 'rm -f -- "$temp"' EXIT
awk '
    /^<!-- screens:start -->$/ {
        print; inside=1; starts++
        print "| Workspace overview | App library |"
        print "| --- | --- |"
        print "| [![Open windows below the workspace strip](docs/screenshots/overview.png)](docs/screenshots/overview.png) | [![Installed apps in the COSMIC app library](docs/screenshots/apps.png)](docs/screenshots/apps.png) |"
        next
    }
    /^<!-- screens:end -->$/ { inside=0; ends++ }
    !inside { print }
    END { if (inside || starts != 1 || ends != 1) exit 1 }
' "$root/README.md" > "$temp"
install -m644 -- "$1" "$cd_dir/overview.png"
install -m644 -- "$2" "$cd_dir/apps.png"
chmod 644 "$temp"
mv -- "$temp" "$root/README.md"
echo 'Updated both local README images. No upload performed.'
