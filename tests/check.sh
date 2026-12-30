#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail
cd "$(dirname "$0")"/..
repo=$PWD
t=$(mktemp -d)
trap 'rm -rf -- "$t"' EXIT
export XDG_DATA_HOME=$t/data XDG_CONFIG_HOME=$t/config HOME=$t
for script in install.sh packaging/*/*.sh cosmic-gestures.sh tests/*.sh tools/*.sh manager/*.sh; do bash -n "$script"; done
source ./cosmic-gestures.sh
fixture() {
    printf '%s\n' "$1" > "$t/os-release"
    identify "$t/os-release"
    [[ $distro/$family == "$2" ]] || fail "$distro/$family != $2"
}
fixture $'ID=cachyos\nID_LIKE=arch' cachyos/arch
fixture 'ID="arch"' arch/arch
fixture "ID='manjaro'" manjaro/arch
fixture 'ID=endeavouros' endeavouros/arch
fixture $'ID=custom\nID_LIKE="other arch linux"' custom/arch
fixture $'ID=linuxmint\nID_LIKE="ubuntu debian"' linuxmint/debian
fixture $'ID=ubuntu\nID_LIKE=debian' ubuntu/debian
fixture $'ID=pop\nID_LIKE="ubuntu debian"' pop/debian
fixture $'ID=RHEL\nID_LIKE=fedora' rhel/fedora
fixture $'ID=opensuse-tumbleweed\nID_LIKE="suse opensuse"' opensuse-tumbleweed/suse
fixture 'ID=gentoo' gentoo/gentoo
fixture 'ID=nixos' nixos/nixos
fixture 'ID=alpine' alpine/alpine
fixture 'ID=void' void/void
fixture $'ID=custom\nID_LIKE="unknown debian arch"' custom/debian
fixture $'ID=unknownos\nID_LIKE=notarch' unknownos/unknown
fixture 'ID=steamos' steamos/arch
if (platform) 2>/dev/null; then fail 'SteamOS accepted'; fi
fixture 'ID=$(touch "$HOME/unsafe")' unknown/unknown
[[ ! -e $HOME/unsafe ]]
identify "$t/missing"
[[ $distro/$family == unknown/unknown ]]
echo '19 distribution checks passed'
python3 tools/bundle.py "$t/source.tar.gz"
python3 tools/bundle.py "$t/repeated.tar.gz"
cmp "$t/source.tar.gz" "$t/repeated.tar.gz"
mkdir "$t/source tree"
tar xzf "$t/source.tar.gz" -C "$t/source tree"
tree="$t/source tree/cosmic-gestures"
script="$tree/cosmic-gestures.sh"
bash -n "$script"
"$script" --detect
if "$script" --install --check 2>/dev/null; then fail 'Conflicting actions accepted'; fi
if "$script" --jobs 0 2>/dev/null; then fail 'Invalid parallelism accepted'; fi
if "$script" --build --dock 2>/dev/null; then fail 'Unexpected settings changes'; fi
base=$tree
patch=overview-gestures-v9.patch
work="$t/package sources"
mkdir "$work"
(
    source "$script"
    copy_sources
    verify_sources
)
cmp "$work/PKGBUILD" packaging/arch/PKGBUILD
python3 tools/compose.py "$t/export.patch"
cmp "$work/$patch" "$t/export.patch"
cmp "$work/settings.py" tools/settings.py
cmp "$tree/LICENSE" LICENSE
cmp "$tree/$patch" "$t/export.patch"
cmp "$tree/LICENSES/GPL-3.0-only.txt" LICENSES/GPL-3.0-only.txt
echo 'tamper' >> "$work/$patch"
if verify_sources >/dev/null 2>&1; then fail 'Modified patch accepted'; fi
dock=$XDG_CONFIG_HOME/cosmic/com.system76.CosmicPanel.Dock/v1/plugins_center
ws=$XDG_CONFIG_HOME/cosmic/com.system76.CosmicComp/v1/workspaces
mkdir -p "$(dirname "$dock")" "$t/restore"
printf '%s\n' 'Some(["com.system76.CosmicAppList",])' > "$dock"
cp "$dock" "$t/before"
python3 tools/settings.py apply "$t/restore" 1 1
grep -q CosmicPanelAppButton "$dock"
grep -q Horizontal "$ws"
python3 tools/settings.py restore "$t/restore"
cmp "$dock" "$t/before"
[[ ! -e $ws ]]
mkdir "$t/restore2"
printf '%s\n' '(workspace_layout: Vertical, workspace_wraparound: false)' > "$ws"
cp "$ws" "$t/vertical"
python3 tools/settings.py apply "$t/restore2" 1 1
grep -q Horizontal "$ws"
echo 'subsequent edit' > "$dock"
python3 tools/settings.py restore "$t/restore2"
grep -q 'subsequent edit' "$dock"
cmp "$ws" "$t/vertical"
echo 'Bundle integrity and settings checks passed'
bash tests/transaction.sh "$script" "$t"
bash tests/capture.sh
python3 tests/native.py
bash tests/release.sh "$tree"
