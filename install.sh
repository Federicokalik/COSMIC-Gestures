#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
set -euo pipefail

install_manager() {
    (( EUID != 0 )) || { echo "Run without sudo." >&2; return 1; }
    local repo=Federicokalik/COSMIC-Gestures
    local tag='' sha='' url
    local key_hash=849e7a9341b0f96ef846806053f2b53c48f1a0ac381371a99059277c058b51db
    work=$(mktemp -d)
    trap 'rm -rf -- "$work"' EXIT
    cd "$work"
    fetch() { curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' "$1" -o "$2"; }
    if [[ -z $tag ]]; then
        fetch "https://api.github.com/repos/$repo/releases?per_page=100" releases
        tag=$(python3 -I -c '
import json,re
tags=[r["tag_name"] for r in json.load(open("releases")) if not r["draft"] and re.fullmatch(r"cg-[0-9]+-[0-9]+",r["tag_name"])]
if not tags: raise SystemExit("No signed COSMIC Gestures release available.")
print(max(tags,key=lambda t:tuple(map(int,t.split("-")[1:]))))')
    fi
    url="https://github.com/$repo/releases/download/$tag"
    fetch "https://raw.githubusercontent.com/$repo/$tag/compatibility/release.pem" public.pem
    printf '%s  public.pem\n' "$key_hash" | sha256sum --check -
    fetch "$url/catalog.json" catalog.json
    fetch "$url/catalog.sig" catalog.sig
    openssl dgst -sha256 -verify public.pem -signature catalog.sig catalog.json
    local signed
    signed=$(python3 -I -c '
import json,re,sys
doc=json.load(open("catalog.json"))
if doc["tag"]!=sys.argv[1] or not re.fullmatch("[a-f0-9]{64}",doc["archive"]): raise SystemExit("Invalid release metadata")
print(doc["archive"])' "$tag")
    [[ -z $sha || $sha == "$signed" ]] || return 1
    fetch "$url/cosmic-gestures.tar.gz" source.tar.gz
    printf '%s  source.tar.gz\n' "$signed" | sha256sum --check -
    tar -xzf source.tar.gz
    python3 cosmic-gestures/installer/cli.py manager
}

# Keep the interactive confirmation available when this script arrives on stdin.
if [[ -t 0 ]]; then install_manager; else install_manager </dev/tty; fi
