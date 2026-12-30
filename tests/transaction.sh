#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Simulated transactions. Do not execute Pacman, makepkg or sudo on the host.
set -euo pipefail
export FAKE_ROOT=${2:?Temp directory required}
t=$FAKE_ROOT
mkdir "$t/bin" "$t/cache"
export PATH=$t/bin:$PATH
sed -e 's@binary=/usr/bin/cosmic-comp@binary=$FAKE_ROOT/installed@' \
    -e 's|^    identify "$file"|    identify "$FAKE_ROOT/test-release"|' "$1" > "$t/fixture.sh"
cp -r tools compositor packaging compatibility "$t/"
printf 'ID=example\nID_LIKE="arch"\n' > "$t/test-release"
printf '1:1.12.0-1.1\noriginal\n' > "$t/installed"
backup=$t/cache/cosmic-comp-1:1.12.0-1.1-x86_64.pkg.tar.zst
cp "$t/installed" "$backup"
cat > "$t/bin/mock" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
t=$FAKE_ROOT
case ${0##*/} in
  pacman)
    case $1 in
      -Q)
        if [[ $2 == cosmic-comp ]]; then echo "cosmic-comp $(head -1 "$t/installed")"
        elif [[ $2 == base-devel ]]; then echo 'base-devel 1'
        else echo "$2 1.12.0-1"; fi ;;
      -Qp) echo "cosmic-comp $(head -1 "$2")" ;;
      -Qip) echo "Architecture : x86_64" ;;
      -U) [[ $2 == --print ]] ;;
      *) exit 83 ;;
    esac ;;
  pacman-conf) echo "$t/cache" ;;
  bsdtar)
    case $1 in
      -tf) echo usr/bin/cosmic-comp ;;
      -xOf) cat "$2" ;;
      *) exit 84 ;;
    esac ;;
  makepkg)
    case $1 in
      --printsrcinfo) grep '^epoch=1$' PKGBUILD ;;
      -s) printf '1:1.12.0-1.10\npatched\n' > "$PWD/test.pkg.tar.zst" ;;
      --packagelist) echo "$PWD/test.pkg.tar.zst" ;;
      *) exit 85 ;;
    esac ;;
  sudo)
    [[ $# == 3 && $1 == pacman && $2 == -U && $3 == "$t/"* ]]
    cp -- "$3" "$t/installed"
    echo transaction >> "$t/history" ;;
  vercmp) echo 1 ;;
  uname) echo x86_64 ;;
  busctl) exit 86 ;;
esac
MOCK
chmod +x "$t/bin/mock"
for name in sudo pacman makepkg pacman-conf bsdtar vercmp uname busctl; do
    ln -s mock "$t/bin/$name"
    [[ $(command -v "$name") == "$t/bin/$name" ]]
done
run() { bash "$t/fixture.sh" "$@"; }
reject() { if run "$@" > "$t/error" 2>&1; then echo "Unexpected success $*"; exit 1; fi; }
echo ID=fedora > "$t/test-release"
reject --install --workdir "$t/blocked"
[[ ! -e $t/blocked && ! -e $t/history ]]
echo ID=cachyos > "$t/test-release"
echo '1:1.13.0-1' > "$t/installed"
reject --install --workdir "$t/newer"
[[ ! -e $t/newer ]]
cp "$backup" "$t/installed"
printf '1:1.12.0-1.1\nwrong\n' > "$t/wrong"
reject --install --rollback-package "$t/wrong"
[[ ! -e $t/history ]]
run --install --workdir "$t/build dir" > "$t/result"
grep -q patched "$t/installed"
archive="$t/build dir/rollback/original.pkg.tar"
echo invalid >> "$archive"
reject --rollback "$t/build dir"
grep -q checksum "$t/error"
cp "$backup" "$archive"
cp "$t/installed" "$t/target"
echo edited >> "$t/installed"
reject --rollback "$t/build dir"
[[ $(wc -l < "$t/history") == 1 ]]
cp "$t/target" "$t/installed"
run --rollback "$t/build dir" > "$t/result"
cmp "$backup" "$t/installed"
[[ $(wc -l < "$t/history") == 2 ]]
echo 'Mock installation, tampering checks and rollback passed'

# Exercise the GUI's terminal driver with the same isolated Pacman and sudo mocks.
export XDG_DATA_HOME="$t/manager data"
mkdir -p "$t/app/manager" "$t/app/build/rollback"
cp -r tools compositor packaging compatibility "$t/app/"
cp "$t/fixture.sh" "$t/app/cosmic-gestures.sh"
cp manager/transaction.sh "$t/app/manager/"
manage() { bash "$t/app/manager/transaction.sh" "$@" </dev/null; }
previous="$t/app/build/rollback/cosmic-comp-1:1.12.0-1.9-x86_64.pkg.tar.zst"
printf '1:1.12.0-1.9\nv8\n' > "$previous"
cp "$previous" "$t/installed"
[[ $(manage status) == install ]]
if manage restore > "$t/error" 2>&1; then exit 1; fi
manage install > "$t/result"
grep -q patched "$t/installed"
[[ $(manage status) == restore ]]
if manage install > "$t/error" 2>&1; then exit 1; fi
state="$XDG_DATA_HOME/cosmic-gestures/manager"
cmp "$previous" "$state/current/rollback/original.pkg.tar"
manage restore > "$t/result"
cmp "$previous" "$t/installed"
[[ $(manage status) == install && $(wc -l < "$t/history") == 4 ]]
echo 'Manager v8 upgrade and restore passed with simulated packages'
