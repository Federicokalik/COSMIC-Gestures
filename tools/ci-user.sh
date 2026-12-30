#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail
if [[ $1 == popos ]]; then
    curl -fsSL https://sh.rustup.rs | sh -s -- -y --profile minimal
    source "$HOME/.cargo/env"
fi
# Bound memory and disk use on hosted runners, as in the Arch recipe.
export CARGO_PROFILE_RELEASE_LTO=false CARGO_PROFILE_DEV_DEBUG=0 CARGO_INCREMENTAL=0
export CARGO_BUILD_JOBS=3
mkdir output
export PYTHONPATH=$PWD/installer
python3 - "$1" "$2" <<'PY'
import json,sys,tempfile
from pathlib import Path
from common.platforms import snapshot, series, adapter, PROFILES, POP_REVISIONS
from common.transaction import original
state=snapshot(("popos","24.04") if sys.argv[1]=="popos" else None)
if sys.argv[1]=="popos":
    version=state["versions"]["cosmic-comp"]
    Path("pop-sha").write_text(POP_REVISIONS[version]["commit"])
if (state['profile'],state['system'])!=tuple(sys.argv[1:]):
    raise SystemExit('Build host does not match profile')
# Require an exact, locally recoverable package before offering this profile.
with tempfile.TemporaryDirectory() as work:
    name=state['profile']
    original(adapter(name),state['versions']['cosmic-comp'],Path(work),PROFILES[name]['suffix'])
with open('output/profile.json','w') as f:
    json.dump(state,f)
Path('series').write_text(series(state['versions']['cosmic-comp']))
PY
series=$(cat series)
git init -q upstream
ref="refs/tags/epoch-$series"
if [[ $1 == popos ]]; then ref=$(cat pop-sha); fi
git -C upstream fetch --depth=1 https://github.com/pop-os/cosmic-comp.git "$ref"
git -C upstream checkout --detach FETCH_HEAD
sha=$(git -C upstream rev-parse HEAD)
if [[ $1 == popos ]]; then
    [[ $sha == "$ref" ]]
elif [[ $series == 1.12.0 ]]; then
    [[ $sha == 0681eaf68324d2afd8cac175d1e10a22b7d34cdf ]]
fi
bash tests/check.sh
bash tests/patch.sh upstream "$sha"
python3 tools/compose.py /tmp/gestures.patch --commit "$sha"
git -C upstream apply /tmp/gestures.patch
# Arch's 1.12.0-2 binding update is needed only with the newer system ABI.
if [[ $sha == 0681eaf68324d2afd8cac175d1e10a22b7d34cdf ]] &&
   pkg-config --atleast-version=0.4 libdisplay-info; then
    patch=compatibility/arch/libdisplay-info-0.4.patch
    echo "d53963550416a4ea50ba5633a79ad60fded11fe94915a3a00b4de6a1c1efd7a174fcf42255edf321d7ca3028e8eaeeeabffd9a2b6667919abf971a6cd86bf7e1  $patch" | b2sum -c -
    # The published Arch patch was based on a later Smithay pin. Adjust context only.
    sed 's/rev = "840be4e"/rev = "8a27023"/' "$patch" | git -C upstream apply -
fi
(cd upstream && cargo check --locked && just build-release --locked)
cargo test --locked --manifest-path manager/Cargo.toml
cargo build --locked --release --manifest-path manager/Cargo.toml
manager/target/release/cosmic-gestures --status
python3 tools/native.py upstream output "$sha" "$3"
