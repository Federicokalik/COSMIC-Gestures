# SPDX-License-Identifier: MIT
import hashlib
import importlib
import json
import os
import platform
import re
import subprocess as sp
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PROFILES = json.loads((ROOT / "compatibility/profiles.json").read_text())
BINARY = Path("/usr/bin/cosmic-comp")
DATA = (
    Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share")
    / "cosmic-gestures/manager"
)


def digest(path):
    with path.open("rb") as f:
        h = hashlib.sha256()
        while chunk := f.read(1024 * 1024):
            h.update(chunk)
        return h.hexdigest()


def query(*args):
    return sp.check_output(args, text=True, stderr=sp.PIPE).strip()


def detect(info=None, arch=None):
    info = platform.freedesktop_os_release() if info is None else info
    distro = info.get("ID")
    if (arch or platform.machine()) != "x86_64" or Path("/run/ostree-booted").exists():
        raise ValueError("Richiesto sistema modificabile x86_64")
    for name, cfg in PROFILES.items():
        if distro in cfg["ids"]:
            system = (
                "rolling" if cfg["system"] == "rolling" else info.get("VERSION_ID", "")
            )
            return name, system
    if distro in ("ubuntu", "debian") or "debian" in info.get("ID_LIKE", "").split():
        raise ValueError(
            "Compatibilità teorica, non testata. Segnala bug su GitHub. Nessuna build verificata."
        )
    raise ValueError("Distribuzione non supportata")


def adapter(name):
    if name not in PROFILES:
        raise ValueError("Profilo sconosciuto")
    return importlib.import_module(name + ".native")


POP_REVISIONS = json.loads((ROOT / "compatibility/popos/revisions.json").read_text())


def series(version):
    if version in POP_REVISIONS:
        return POP_REVISIONS[version]["series"]
    if version.endswith(".cg1") and version[:-4] in POP_REVISIONS:
        return POP_REVISIONS[version[:-4]]["series"]
    m = re.match(r"^(?:\d+:)?(\d+\.\d+\.\d+)(?:[-+~.]|$)", version)
    if not m or tuple(map(int, m[1].split("."))) < (1, 12, 0):
        raise ValueError("Versione COSMIC non supportata: " + version)
    return m[1]


def snapshot(build_profile=None):
    name, system = build_profile or detect()
    native = adapter(name)
    versions = {
        key: native.version(key)
        for key in ("cosmic-comp", "cosmic-workspaces", "cosmic-app-library")
    }
    if len({series(v) for v in versions.values()}) != 1:
        raise ValueError("Versioni COSMIC non allineate")
    return {"profile": name, "system": system, "arch": "x86_64", "versions": versions}


def binary_hash(path):
    # libarchive reads RPM and Arch payloads. Debian has an outer ar archive.
    cmd = ["bsdtar", "-xOf", path]
    if path.suffix == ".deb":
        with sp.Popen(["dpkg-deb", "--fsys-tarfile", path], stdout=sp.PIPE) as proc:
            data = sp.check_output(
                ["tar", "-xOf", "-", "./usr/bin/cosmic-comp"], stdin=proc.stdout
            )
            if proc.wait():
                raise ValueError("Archivio DEB non valido")
    else:
        member = (
            "./usr/bin/cosmic-comp" if path.suffix == ".rpm" else "usr/bin/cosmic-comp"
        )
        data = sp.check_output(cmd + [member])
    if not data:
        raise ValueError("Compositor mancante")
    return hashlib.sha256(data).hexdigest()
