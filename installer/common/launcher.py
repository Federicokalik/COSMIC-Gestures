# SPDX-License-Identifier: MIT
"""Shared launcher installer for the desktop and curl entry points."""

import re
import subprocess as sp

from common import catalog
from common.platforms import adapter, detect, digest

NAME = "cosmic-gestures"


def installed(native):
    try:
        return native.version(NAME)
    except sp.CalledProcessError:
        return None


def needs_update(current, target):
    if not current:
        return True

    def parts(value):
        match = re.fullmatch(r"(?:0:)?(\d+)\.(\d+)\.(\d+)-(\d+)", value)
        if not match:
            raise ValueError(f"Versione del gestore non riconosciuta: {value}")
        return tuple(map(int, match.groups()))

    return parts(current) < parts(target)


def install():
    profile, system = detect()
    state = {"profile": profile, "system": system, "arch": "x86_64"}
    native = adapter(profile)
    current = installed(native)
    for token, item, _, ok in catalog.choices(catalog.releases(), state, True):
        if not ok:
            continue
        target = item["manager"].get("version")
        if target and not needs_update(current, target):
            print("Gestore già aggiornato.", current)
            return
        path = catalog.download(token, state, True)
        name, version = native.metadata(path)
        if name != NAME or (target and target != version):
            raise ValueError("Pacchetto del gestore inatteso")
        if not needs_update(current, version):
            print("Gestore già aggiornato.", current)
            return
        print("COSMIC Gestures", current or "non installato", "→", version)
        if input(f"Installare il gestore {token}? [s/N] ").strip().lower() != "s":
            return
        if installed(native) != current or digest(path) != item["manager"]["sha256"]:
            raise ValueError("Stato o pacchetto modificato. Riprova.")
        command = {
            "fedora": ["dnf", "install", path],
            "popos": ["apt-get", "install", path],
        }.get(profile, native.command(path))
        sp.run(["sudo", *command], check=True)
        if installed(native) != version:
            raise ValueError("Verifica del gestore fallita")
        print("Gestore installato. Chiudi e riapri COSMIC Gestures.")
        return
    raise ValueError("Nessuna build disponibile")
