#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail
repo=$(cd -- "$(dirname "$0")"/.. && pwd -P)
src=$(realpath -e -- "${1:?Provide the path to a cosmic-comp Git checkout}")
commit=${2:-0681eaf68324d2afd8cac175d1e10a22b7d34cdf}
[[ $commit =~ ^[0-9a-f]{40}$ ]]
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
patch=$tmp/gestures.patch
python3 "$repo/tools/compose.py" "$patch" --commit "$commit"
git -C "$src" archive "$commit" | tar -xf - -C "$tmp"
cd "$tmp"
git apply --check --whitespace=error-all "$patch"
git apply "$patch"
git apply -R --check "$patch"
rustc --edition 2024 --test src/input/gestures/overview_reversal_tests.rs -o "$tmp/motion"
"$tmp/motion"
cp "$repo/tests/stress.rs" "$tmp/stress.rs"
rustc --edition 2024 "$tmp/stress.rs" -o "$tmp/stress"
"$tmp/stress"
