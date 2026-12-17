#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail
repo=$(cd -- "$(dirname -- "$0")"/.. && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export TRACE=$tmp/trace
mkdir "$tmp/bin"
cat > "$tmp/bin/mock" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
case ${0##*/} in
    busctl) echo "${!#}" >> "$TRACE" ;;
    cosmic-app-library) echo "$1" >> "$TRACE" ;;
    cosmic-screenshot)
        if [[ -n ${STOP_EARLY:-} ]]; then exit 6; fi
        touch "${!#}/screenshot.png"
        echo capture >> "$TRACE" ;;
    sleep) : ;;
    *) exit 70 ;;
esac
MOCK
chmod +x "$tmp/bin/mock"
export PATH=$tmp/bin:$PATH WAYLAND_DISPLAY=test-only
for tool in cosmic-screenshot cosmic-app-library busctl sleep; do
    ln -s mock "$tmp/bin/$tool"
    [[ $(command -v "$tool") == "$tmp/bin/$tool" ]]
done
bash "$repo/tools/capture.sh" "$tmp/views" >/dev/null
diff -u <(printf '%s\n' Show capture Hide input capture close) "$TRACE"
: > "$TRACE"
if STOP_EARLY=yes bash "$repo/tools/capture.sh" "$tmp/views" >/dev/null; then exit 1; fi
diff -u <(printf '%s\n' Show Hide) "$TRACE"
echo 'Capture sequence and cleanup passed with simulated desktop commands'
