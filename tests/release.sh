#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Exercise signing and idempotence in an extracted tree with an isolated fake GitHub CLI.
set -euo pipefail
source_tree=${1:?extracted test tree}
temp=$(mktemp -d)
trap 'rm -rf -- "$temp"' EXIT
cp -r "$source_tree" "$temp/tree"
cd "$temp/tree"
export PATH="$temp:$PATH" GITHUB_SHA=fixture GITHUB_RUN_ID=123 GITHUB_RUN_ATTEMPT=1
cat > "$temp/gh" <<'MOCK'
#!/usr/bin/env bash
set -eu
if [[ $1 == api ]]; then
    if [[ -f history ]]; then cat history; fi
else
    [[ $1 == release && $2 == create && $3 == cg-123-1 && ! -f history ]]
    printf '%s\n' "$@" > history
fi
MOCK
chmod +x "$temp/gh"
[[ $(command -v gh) == "$temp/gh" ]]
openssl genrsa -out "$temp/key" 2048 2>/dev/null
openssl pkey -in "$temp/key" -pubout -out compatibility/release.pem
export SIGNING_KEY
SIGNING_KEY=$(cat "$temp/key")
python3 - <<'PY'
from pathlib import Path
import json, hashlib
d=Path('incoming/native-arch-rolling')
d.mkdir(parents=True)
build=dict(commit='0'*40,profile='arch',system='rolling',arch='x86_64',cosmic='1.12.0',
           versions={'cosmic-comp':'1.12.0-1'},target='1.12.0-1.100')
for kind,pkg in [('manager','cosmic-gestures'),('compositor','cosmic-comp')]:
    f=d/(pkg+'-arch-rolling.pkg.tar.zst')
    f.write_bytes(b'fixture')
    build[kind]=dict(name=f.name,sha256=hashlib.sha256(f.read_bytes()).hexdigest())
(d/'build.json').write_text(json.dumps(build))
PY
python3 tools/publish.py
test -s history
grep -q 'COSMIC Gestures 0.9 · Nightly' history
grep -qx -- '--prerelease' history
grep -q "tag='cg-123-1'" publish/install.sh
bash -n publish/install.sh
# Exercise the bootstrap from a pipe without invoking a package manager.
mkdir "$temp/bootstrap"
printf '[{"tag_name":"cg-123-1","draft":false}]' >publish/releases
export FIXTURE="$PWD/publish" PUBKEY="$PWD/compatibility/release.pem" REAL_PYTHON="$(command -v python3)"
cat > "$temp/bootstrap/curl" <<'MOCK'
#!/usr/bin/env bash
set -eu
url=${@: -3:1}
out=${@: -1}
case "$url" in
    */release.pem) cp "$PUBKEY" "$out" ;;
    */releases\?*) cp "$FIXTURE/releases" "$out" ;;
    *) cp "$FIXTURE/${url##*/}" "$out" ;;
esac
MOCK
cat > "$temp/bootstrap/python3" <<'MOCK'
#!/usr/bin/env bash
set -eu
if [[ $1 == cosmic-gestures/installer/cli.py ]]; then
    [[ -f $1 && $2 == manager ]]
    cmp "$PUBKEY" cosmic-gestures/compatibility/release.pem
    exit
fi
exec "$REAL_PYTHON" "$@"
MOCK
chmod +x "$temp/bootstrap/"*
for script in install.sh publish/install.sh; do
    sed -e "s/local key_hash=.*/local key_hash=$(sha256sum "$PUBKEY" | cut -d' ' -f1)/" \
        -e 's@</dev/tty@</dev/null@' "$script" > "$temp/bootstrap/test.sh"
    PATH="$temp/bootstrap:$PATH" bash "$temp/bootstrap/test.sh"
done
cp publish/catalog.sig "$temp/good.sig"
printf 'invalid' > publish/catalog.sig
if PATH="$temp/bootstrap:$PATH" bash "$temp/bootstrap/test.sh" >/dev/null 2>&1; then
    echo 'Invalid catalog accepted' >&2
    exit 1
fi
cp "$temp/good.sig" publish/catalog.sig
PYTHONPATH=installer python3 - <<'PYTHON'
import json
from pathlib import Path
from unittest.mock import patch
from common import catalog

root=Path("publish")
catalog.CACHE=Path("cache")
catalog.KEY=Path("compatibility/release.pem")
tag="cg-123-1"
obj=catalog.verify(root,tag)
state=obj["builds"][0]
class Response:
    def __init__(self,url):
        self.url=url
        data=json.dumps([dict(tag_name=tag,draft=False,prerelease=True)]).encode() if url.startswith(catalog.API) else (root/url.split("/")[-1]).read_bytes()
        from io import BytesIO
        self.read=BytesIO(data).read
        self.headers={"Content-Length":len(data)}
    def __enter__(self): return self
    def __exit__(self,*args): pass

with patch("urllib.request.urlopen",side_effect=lambda url,**kwargs:Response(url)):
    token,item,pre,ok=next(catalog.choices(catalog.releases(),state))
    assert pre and ok
    path=catalog.download(token,state)
    assert path.read_bytes()==b"fixture"
    (root/item["compositor"]["name"]).write_bytes(b"edited")
    try:
        catalog.download(token,state)
    except ValueError:
        assert path.read_bytes()==b"fixture"
    else:
        raise AssertionError("Corrupt download accepted")
PYTHON
mv publish first
python3 tools/publish.py
test ! -e publish/catalog.json
echo 'Simulated publication, signature and duplicate check passed'
