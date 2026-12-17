#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail
repo=$(cd -- "$(dirname "$0")"/.. && pwd -P)
src=$(realpath -e -- "${1:?Provide the path to a cosmic-comp Git checkout}")
commit=0681eaf68324d2afd8cac175d1e10a22b7d34cdf
patch=$repo/patches/overview-gestures-v8.patch
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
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
