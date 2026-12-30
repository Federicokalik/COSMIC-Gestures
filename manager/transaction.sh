#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Keep the GUI unprivileged. All package operations stay in the existing installer.
set -euo pipefail
root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
data=${XDG_DATA_HOME:-"$HOME/.local/share"}/cosmic-gestures/manager
installer=$root/cosmic-gestures.sh
command=${1:?status, install or restore}
if [[ $command == apply || $command == recover || $command == manager ]]; then
    trap 'if [[ -t 0 ]]; then read -r -p "Premi Invio per chiudere." || true; fi' EXIT
    if [[ $command == manager ]]; then
        python3 "$root/installer/cli.py" manager
    elif [[ $command == apply ]]; then
        python3 "$root/installer/cli.py" apply "${2:?release}"
    else
        python3 "$root/installer/cli.py" restore
    fi
    exit
fi
status() {
    local installed
    installed=$(pacman -Q cosmic-comp) || return 1
    installed=${installed#* }
    if [[ ${installed#*:} == 1.12.0-1.10 ]]; then
        if [[ -f $data/current/rollback/target.binary && -f $data/current/rollback/original.pkg.tar ]]; then
            echo restore
        else
            echo unmanaged
        fi
    else
        bash "$installer" --check >/dev/null || return 1
        echo install
    fi
}
if [[ $command == status ]]; then status; exit; fi
[[ $command == install || $command == restore ]] || exit 2
finish() {
    local result=$?
    if ((result != 0)); then echo 'Operazione interrotta. Controlla il messaggio qui sopra.' >&2; fi
    if [[ -t 0 ]]; then read -r -p 'Premi Invio per chiudere.' _ || true; fi
}
trap finish EXIT
(umask 077; mkdir -p -- "$data")
exec 9>"$data/lock"
flock -n 9 || { echo 'Operazione già in corso.' >&2; exit 1; }
[[ $(status) == "$command" ]] || { echo 'Stato cambiato. Aggiorna il gestore.' >&2; exit 1; }
if [[ $command == restore ]]; then
    bash "$installer" --rollback "$data/current"
else
    current=$(pacman -Q cosmic-comp)
    archive="$root/build/rollback/cosmic-comp-${current#* }-x86_64.pkg.tar.zst"
    args=()
    if [[ -f $archive ]]; then
        printf 'Archivio locale per il ripristino: %s\n' "$archive"
        args+=(--rollback-package "$archive")
    fi
    dir=$(mktemp -d "$data/v9.XXXXXXXX")
    # Keep every backup, including interrupted builds. The pointer also works from a TTY.
    bash "$installer" --install --workdir "$dir/build" "${args[@]}"
    ln -s -- "$dir/build" "$dir/new"
    mv -Tf -- "$dir/new" "$data/current"
fi
