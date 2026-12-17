#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Save full-screen previews locally. No upload or change to desktop settings.
set -euo pipefail
umask 077
out=${1:-"$PWD/captures"}
[[ -n ${WAYLAND_DISPLAY:-} ]] || { echo 'Run from a COSMIC Wayland terminal.' >&2; exit 1; }
for tool in cosmic-screenshot busctl cosmic-app-library; do command -v "$tool" >/dev/null; done
mkdir -p -- "$out"
run=$(mktemp -d "$out/views.XXXXXXXX")
ws() { busctl --user --timeout=3s call com.system76.CosmicWorkspaces /com/system76/CosmicWorkspaces com.system76.CosmicWorkspaces "$1" >/dev/null; }
apps() { timeout 6s cosmic-app-library "$1" >/dev/null; }
view=none
close_view() {
    case $view in
        workspaces) ws Hide || true ;;
        apps) apps close || true ;;
    esac
    view=none
}
capture() {
    local dir=$run/$1
    mkdir "$dir"
    sleep 2
    timeout 45s cosmic-screenshot --interactive=false --modal=false --notify=false --save-dir "$dir"
    local images=("$dir"/*.png "$dir"/*.jpg "$dir"/*.jpeg)
    (("${#images[@]}" > 0)) || { echo "No screenshot in $dir" >&2; exit 1; }
    printf '%s\n' "${images[@]}"
}
shopt -s nullglob
echo 'Full-screen screenshots in 12 seconds. Hide private content on ALL workspaces and monitors.'
echo 'Keep this terminal visible for the demo or minimize it and show example windows. Ctrl+C cancels.'
sleep 12
demo=0
restore_terminal() {
    if ((demo)); then
        printf '\033[?25h\033[?1049l\033]0;COSMIC Terminal\007'
        demo=0
    fi
}
finish() { close_view; restore_terminal; }
trap finish EXIT
if [[ -t 1 && ${COSMIC_CAPTURE_DEMO:-1} == 1 ]]; then
    demo=1
    printf '\033[?1049h\033[?25l\033[2J\033[H\033]0;COSMIC Gestures\007'
    printf '\n\n   \033[1;96mCOSMIC Gestures\033[0m    \033[95m0.8.0-alpha\033[0m\n\n'
    printf '   Three-finger touchpad gestures for COSMIC 1.12.0\n\n'
    printf '   \033[1;96mUp\033[0m           Workspace overview\n'
    printf '   \033[1;96mUp again\033[0m     App library\n'
    printf '   \033[1;96mDown\033[0m         Return to the previous view\n'
    printf '   \033[1;96mLeft / Right\033[0m Switch workspaces\n\n'
    printf '   \033[95mOn an empty desktop, swipe up once to open apps.\033[0m\n\n'
fi
sleep 1
ws Show
view=workspaces
capture overview
close_view
sleep 1
apps input
view=apps
capture apps
close_view
restore_terminal
echo "Review both captures before sharing. Files saved in $run"
