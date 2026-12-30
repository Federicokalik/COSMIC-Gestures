#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Federico Calicchia
# COSMIC Gestures 0.9.0-dev. The separate compositor patch and recipe are GPL-3.0-only.
set -euo pipefail

fail() { printf 'Error: %s\n' "$*" >&2; exit 1; }
usage() {
    cat <<'HELP'
COSMIC Gestures 0.9.0-dev | cosmic-comp 1.12.0
  --detect              Print distribution, Linux family and architecture
  --check               Check installed versions and prerequisites without writing
  --prepare-only        Export a verified patch and PKGBUILD
  --build               Build the Arch package (default)
  --install             Back up the current package, build and install via Pacman
  --rollback DIR        Restore the package saved by --install in DIR
Options
  --workdir DIR         Use a new directory for preparation, build or install
  --jobs N              Cargo parallelism, 1 to 32 (default 2)
  --rollback-package FILE   Trusted archive of the exact installed version
  --horizontal          Opt into horizontal workspaces on install
  --dock                Add the app button to a compatible custom dock on install
  --help                Show this help
Run as a regular user. Review all source files before building.
HELP
}

# Parse only distribution identifiers. Never execute the contents of os-release.
identify() {
    local file=$1 key raw item
    local -a parents=()
    distro=unknown family=unknown
    if [[ -r $file ]]; then
        while IFS='=' read -r key raw || [[ -n $key ]]; do
            case $key in ID|ID_LIKE) ;; *) continue ;; esac
            case $raw in
                \"*\"|\'*\') raw=${raw:1:${#raw}-2} ;;
            esac
            raw=${raw,,}
            [[ $raw =~ ^[a-z0-9._[:blank:]-]+$ ]] || continue
            if [[ $key == ID ]]; then
                [[ $raw =~ ^[a-z0-9._-]+$ ]] && distro=$raw
            else
                read -ra parents <<< "$raw"
            fi
        done < "$file"
    fi
    for item in "$distro" "${parents[@]}"; do
        case $item in
            arch|archlinux|cachyos|manjaro|endeavouros|garuda|artix|steamos) family=arch ;;
            debian|ubuntu|pop|linuxmint|zorin|kali|elementary|raspbian) family=debian ;;
            fedora|rhel|centos|rocky|almalinux|nobara|bazzite|bluefin) family=fedora ;;
            suse|opensuse|opensuse-*|sles) family=suse ;;
            nixos|gentoo|alpine|void|solus) family=$item ;;
            *) continue ;;
        esac
        break
    done
    arch=$(uname -m)
}
detect() {
    local file=/etc/os-release
    [[ -r $file ]] || file=/usr/lib/os-release
    identify "$file"
    printf 'Distribution: %s\nBase: %s\nArchitecture: %s\n' "$distro" "$family" "$arch"
}

need() { local exe; for exe in "$@"; do command -v "$exe" >/dev/null || fail "Missing $exe"; done; }
platform() {
    [[ $family == arch && $distro != steamos && $distro != unknown ]] ||
        fail "Detected $distro ($family). Packaging is available only for mutable Arch systems."
    [[ $arch == x86_64 ]] || fail 'The Arch package requires x86_64.'
    ((EUID != 0)) || fail 'Run as a regular user, without sudo.'
    need pacman vercmp sha256sum bsdtar realpath awk
}
versions() {
    local name record version
    for name in cosmic-comp cosmic-workspaces cosmic-app-library; do
        record=$(pacman -Q "$name") || fail "Missing $name"
        version=${record#* }
        [[ $record == "$name "* && $version =~ ^([0-9]+:)?1\.12\.0-[0-9]+(\.[0-9]+)?$ ]] ||
            fail "$record is outside the supported 1.12.0 series."
        printf '%s\n' "$record"
        if [[ $name == cosmic-comp ]]; then current=$version; fi
    done
    epoch=0
    [[ $current != *:* ]] || epoch=${current%%:*}
    target=1.12.0-1.10
    [[ $epoch == 0 ]] || target=$epoch:$target
    [[ $(vercmp "$target" "$current") != -1 ]] || fail 'A newer revision is installed. Refusing to downgrade.'
}
# BEGIN SOURCES
copy_sources() {
    cp -- "$base/packaging/arch/PKGBUILD" "$work/PKGBUILD"
    need python3
    python3 "$base/tools/compose.py" "$work/$patch"
    cp -- "$base/tools/settings.py" "$work/settings.py"
}
# END SOURCES
verify_sources() {
    (
        cd -- "$work"
        printf '%s  %s\n' '7935a3106f533d35dc642d96766b0f1bcc47fc859e237b7e9511df879e77612b' "$patch" \
            '2c016a953382ee6f34cec60f30841927e03911573b72a5292f5c0cae6ba5caa2' PKGBUILD '7d13460b95bf683a049d2bc857e299f6c44c3b1cf157a062ab8a22ead2f6d9ca' settings.py | sha256sum -c -
    )
}

file_sha() { sha256sum < "$1" | awk '{print $1}'; }
binary_sha() {
    bsdtar -xOf "$1" usr/bin/cosmic-comp | sha256sum | awk '{print $1}'
}
valid_archive() {
    local f=$1 expected=$2 metadata cpu
    [[ -f $f ]] || return 1
    metadata=$(pacman -Qp "$f" 2>/dev/null) || return 1
    [[ $metadata == "cosmic-comp $expected" ]] || return 1
    cpu=$(LC_ALL=C pacman -Qip "$f" | awk -F ': *' '/^Architecture[[:space:]]*:/ {print $2}') || return 1
    [[ $cpu == x86_64 ]] || return 1
    bsdtar -tf "$f" | grep -Fx 'usr/bin/cosmic-comp' >/dev/null
}
matches_installed() {
    local sha
    valid_archive "$1" "$current" || return 1
    sha=$(binary_sha "$1") || return 1
    [[ $sha == "$(file_sha "$binary")" ]]
}
find_original() {
    local cache archive
    if [[ -n $provided ]]; then
        matches_installed "$provided" || fail 'Supplied package differs from the installed compositor.'
        original=$provided
        return
    fi
    while IFS= read -r cache; do
        [[ -d $cache ]] || continue
        for archive in "$cache"/cosmic-comp-"$current"-x86_64.pkg.tar*; do
            [[ $archive != *.sig ]] || continue
            if matches_installed "$archive"; then original=$archive; return; fi
        done
    done < <(pacman-conf CacheDir)
    fail "No exact backup in Pacman's cache. Supply --rollback-package FILE from a trusted source."
}
save_original() {
    local dest=$work/rollback
    mkdir -m700 -- "$dest"
    cp -- "$original" "$dest/original.pkg.tar"
    if [[ -f $original.sig ]]; then cp -- "$original.sig" "$dest/original.pkg.tar.sig"; fi
    matches_installed "$dest/original.pkg.tar" || fail 'Backup verification failed.'
    file_sha "$dest/original.pkg.tar" > "$dest/original.sha256"
    printf '%s\n' "$current" > "$dest/original.version"
    printf '%s\n' "$target" > "$dest/target.version"
    printf 'Emergency recovery from a TTY: sudo pacman -U %q\n' "$dest/original.pkg.tar"
}
restore() {
    local dest=$work/rollback pkg old new expected
    pkg=$dest/original.pkg.tar
    [[ -f $dest/target.binary && -f $pkg ]] || fail 'Missing installation record or backup.'
    old=$(<"$dest/original.version")
    new=$(<"$dest/target.version")
    expected=$(<"$dest/target.binary")
    [[ ( ${new#*:} == 1.12.0-1.10 || ${new#*:} == 1.12.0-1.9 ) && ${old#*:} == 1.12.0-* ]] || fail 'Unexpected rollback versions.'
    [[ $(file_sha "$pkg") == "$(<"$dest/original.sha256")" ]] || fail 'Backup checksum mismatch.'
    valid_archive "$pkg" "$old" || fail 'Unexpected backup metadata.'
    if [[ $(pacman -Q cosmic-comp) == "cosmic-comp $new" && $(file_sha "$binary") == "$expected" ]]; then
        sudo pacman -U "$pkg"
    fi
    [[ $(pacman -Q cosmic-comp) == "cosmic-comp $old" && $(file_sha "$binary") == "$(binary_sha "$pkg")" ]] ||
        fail 'Compositor changed or restore cancelled. No settings restored.'
    if [[ -e $dest/settings.json ]]; then
        need python3
        [[ $(file_sha "$work/settings.py") == '7d13460b95bf683a049d2bc857e299f6c44c3b1cf157a062ab8a22ead2f6d9ca' ]] || fail 'Settings helper checksum mismatch.'
        python3 "$work/settings.py" restore "$dest"
    fi
    echo 'Original compositor restored. Save your work and log out, then log back in.'
}

main() {
    local action='' work='' provided='' jobs=2 horizontal=0 dock=0 original='' opt
    local patch=overview-gestures-v9.patch base binary=/usr/bin/cosmic-comp
    local distro family arch current epoch target
    local -a files
    while (($#)); do
        opt=$1; shift
        case $opt in
            -h|--help) usage; return ;;
            --detect|--check|--prepare-only|--install|--build|--rollback)
                [[ -z $action ]] || fail 'Choose one action.'
                action=$opt
                if [[ $action == --rollback ]]; then
                    [[ -z $work && -n ${1:-} ]] || fail 'Use --rollback DIR alone.'
                    work=$1; shift
                fi ;;
            --jobs|--workdir|--rollback-package)
                [[ -n ${1:-} ]] || fail "$opt requires a value."
                case $opt in
                    --jobs) jobs=$1 ;;
                    --workdir) [[ -z $work ]] || fail 'Specify only one directory.'; work=$1 ;;
                    --rollback-package) provided=$1 ;;
                esac
                shift ;;
            --horizontal) horizontal=1 ;;
            --dock) dock=1 ;;
            *) fail "Unknown option $opt (see --help)." ;;
        esac
    done
    action=${action:---build}
    [[ $jobs =~ ^[1-9][0-9]?$ ]] && ((jobs <= 32)) || fail 'Use --jobs 1 to 32.'
    [[ $action == --install || ( $dock == 0 && $horizontal == 0 && -z $provided ) ]] || fail 'This option requires --install.'
    detect
    if [[ $action == --detect ]]; then return 0; fi
    platform
    if [[ $action == --rollback ]]; then
        need sudo
        work=$(realpath -e -- "$work")
        restore
        return
    fi
    versions
    need makepkg pacman-conf busctl
    if [[ $action != --prepare-only ]]; then
        pacman -Q base-devel >/dev/null || fail 'Install base-devel first.'
    fi
    if [[ $action == --check ]]; then
        echo 'Platform checks passed. Installation also requires an exact rollback archive.'
        return 0
    fi
    if [[ $action == --install ]]; then
        need sudo
        if ((dock || horizontal)); then need python3; fi
        if [[ -n $provided ]]; then provided=$(realpath -e -- "$provided"); fi
        find_original
    fi
    base=$(cd -- "$(dirname -- "$0")" && pwd -P)
    if [[ -z $work ]]; then
        local parent=${XDG_DATA_HOME:-"$HOME/.local/share"}/cosmic-gestures
        mkdir -p -- "$parent"
        work=$(mktemp -d "$parent/v9.XXXXXXXX")
    else
        mkdir -m700 -- "$work" || fail 'Choose a new working directory.'
    fi
    work=$(realpath -e -- "$work")
    printf 'Working directory: %s\n' "$work"
    copy_sources
    verify_sources
    cd -- "$work"
    printf '\nepoch=%s\n' "$epoch" >> PKGBUILD
    makepkg --printsrcinfo > .SRCINFO
    if [[ $action == --prepare-only ]]; then return 0; fi
    if [[ $action == --install ]]; then save_original; fi
    export COSMIC_BUILD_JOBS=$jobs
    export PKGDEST=$work
    echo 'Building with makepkg. Pacman may ask to install build dependencies.'
    makepkg -s --log
    mapfile -t files < <(makepkg --packagelist)
    (("${#files[@]}" == 1)) || fail 'Expected one package.'
    local pkg=${files[0]}
    valid_archive "$pkg" "$target" || fail 'Unexpected build output.'
    pacman -U --print --print-format '%n %v' "$pkg"
    sha256sum "$pkg"
    if [[ $action == --build ]]; then echo 'Build complete. Compositor unchanged.'; return 0; fi
    [[ $(pacman -Q cosmic-comp) == "cosmic-comp $current" ]] && matches_installed rollback/original.pkg.tar ||
        fail 'Installed compositor changed during build.'
    [[ $(file_sha rollback/original.pkg.tar) == "$(<rollback/original.sha256)" ]] || fail 'Backup changed.'
    binary_sha "$pkg" > rollback/target.binary
    printf 'Recovery command: bash %q --rollback %q\n' "$base/${0##*/}" "$work"
    sudo pacman -U "$pkg"
    [[ $(pacman -Q cosmic-comp) == "cosmic-comp $target" && $(file_sha "$binary") == "$(<rollback/target.binary)" ]] ||
        fail 'Installation cancelled or installed binary differs.'
    if ((horizontal || dock)); then
        [[ $(file_sha settings.py) == '7d13460b95bf683a049d2bc857e299f6c44c3b1cf157a062ab8a22ead2f6d9ca' ]] || fail 'Settings helper checksum mismatch.'
        python3 settings.py apply "$work/rollback" "$horizontal" "$dock"
    fi
    echo 'Keep the working directory for rollback. Save your work, log out and log back in.'
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then main "$@"; fi
