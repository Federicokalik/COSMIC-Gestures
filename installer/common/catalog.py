# SPDX-License-Identifier: MIT
"""Release metadata is untrusted until verified against the installed public key."""

import json
import platform
import re
import subprocess as sp
import tempfile
import urllib.request
from pathlib import Path

from common.platforms import DATA, ROOT, digest, series

REPO = "Federicokalik/COSMIC-Gestures"
API = "https://api.github.com/repos/" + REPO
BASE = "https://github.com/" + REPO + "/releases/download/"
KEY = ROOT / "compatibility/release.pem"
CACHE = DATA / "downloads"


def fetch(url, dest, limit, progress=False):
    with urllib.request.urlopen(url, timeout=30) as response, dest.open("wb") as out:
        if not response.url.startswith("https://"):
            raise ValueError("Richiesto HTTPS")
        total = int(response.headers.get("Content-Length", 0))
        while chunk := response.read(256 * 1024):
            if out.tell() + len(chunk) > limit:
                raise ValueError("Download troppo grande")
            out.write(chunk)
            if progress:
                print("progress", out.tell(), total, flush=True)
        if total and out.tell() != total:
            raise ValueError("Download incompleto")


def verify(directory, tag):
    if not KEY.is_file():
        raise ValueError("Chiave pubblica delle release non configurata")
    document = directory / "catalog.json"
    sp.run(
        [
            "openssl",
            "dgst",
            "-sha256",
            "-verify",
            KEY,
            "-signature",
            directory / "catalog.sig",
            document,
        ],
        stdout=sp.DEVNULL,
        stderr=sp.PIPE,
        check=True,
    )
    obj = json.loads(document.read_bytes())
    if not re.fullmatch(r"cg-[0-9]+-[0-9]+", tag) or obj["tag"] != tag:
        raise ValueError("Identificatore release non valido")
    for item in obj["builds"]:
        series(item["cosmic"])
        for kind in ("manager", "compositor"):
            f = item[kind]
            if not re.fullmatch(
                r"[A-Za-z0-9][A-Za-z0-9._-]+", f["name"]
            ) or not re.fullmatch("[a-f0-9]{64}", f["sha256"]):
                raise ValueError("Voce del catalogo non valida")
    return obj


def releases():
    if not KEY.is_file():
        raise ValueError("Chiave pubblica delle release non configurata")
    CACHE.mkdir(parents=True, exist_ok=True)
    page = 1
    while True:
        with urllib.request.urlopen(
            f"{API}/releases?per_page=100&page={page}", timeout=20
        ) as r:
            results = json.load(r)
        for release in results:
            tag = release["tag_name"]
            if release["draft"] or not re.fullmatch(r"cg-[0-9]+-[0-9]+", tag):
                continue
            folder = CACHE / tag
            folder.mkdir(exist_ok=True)
            if not (folder / "catalog.json").exists():
                with tempfile.TemporaryDirectory(dir=folder) as temp:
                    for name in ["catalog.sig", "catalog.json"]:
                        fetch(BASE + tag + "/" + name, Path(temp) / name, 1024 * 1024)
                    verify(Path(temp), tag)
                    for name in ["catalog.sig", "catalog.json"]:
                        (Path(temp) / name).replace(folder / name)
            yield verify(folder, tag), release["prerelease"]
        if len(results) < 100:
            return
        page += 1


def matches(item, state, manager=False):
    if not state or any(item[k] != state[k] for k in ("profile", "system", "arch")):
        return False
    if manager:
        return True
    versions = state["versions"]
    if not all(series(v) == item["cosmic"] for v in versions.values()):
        return False
    source = item["versions"]
    profiles = [source]
    # CachyOS rebuilds each of these Arch revisions with a .1 suffix.
    # Preserve the actual package identity for backup and offline recovery.
    if (
        item["profile"] == "arch"
        and source
        == {
            "cosmic-comp": "1:1.12.0-2",
            "cosmic-workspaces": "2:1.12.0-1",
            "cosmic-app-library": "1:1.12.0-1",
        }
        and platform.freedesktop_os_release().get("ID") == "cachyos"
    ):
        profiles.append({k: v + ".1" for k, v in source.items()})
    return any(
        versions == profile or versions == {**profile, "cosmic-comp": item["target"]}
        for profile in profiles
    )


def choices(records, state, manager=False):
    for obj, pre in sorted(
        records, key=lambda x: tuple(map(int, x[0]["tag"].split("-")[1:])), reverse=True
    ):
        for i, item in enumerate(obj["builds"]):
            yield obj["tag"] + "/" + str(i), item, pre, matches(item, state, manager)


def selected(token, state, manager=False):
    if not re.fullmatch(r"cg-\d+-\d+/\d+", token):
        raise ValueError("Selezione non valida")
    tag, index = token.split("/")
    item = verify(CACHE / tag, tag)["builds"][int(index)]
    if not matches(item, state, manager):
        raise ValueError("Build incompatibile con il sistema attuale")
    kind = "manager" if manager else "compositor"
    file = item[kind]
    return item, CACHE / tag / file["name"], file["sha256"]


def download(token, state, manager=False):
    _, path, expected = selected(token, state, manager)
    with tempfile.TemporaryDirectory(dir=path.parent) as temp:
        dest = Path(temp) / path.name
        fetch(BASE + path.parent.name + "/" + path.name, dest, 1024**3, True)
        if digest(dest) != expected:
            raise ValueError("Checksum errato")
        dest.replace(path)
    return path
