#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
import os
import subprocess as sp
import sys

from common import catalog
from common.platforms import adapter, detect, snapshot
from common.transaction import recovery, transact


def main(args):
    os.umask(0o077)
    if os.geteuid() == 0:
        raise ValueError("Avvia come utente normale")
    action = args[0]
    if action == "manager":
        profile, system = detect()
        state = {"profile": profile, "system": system, "arch": "x86_64"}
        for token, item, pre, ok in catalog.choices(catalog.releases(), state, True):
            if ok:
                path = catalog.download(token, state, True)
                native = adapter(profile)
                if native.metadata(path)[0] != "cosmic-gestures":
                    raise ValueError("Pacchetto inatteso")
                if input(f"Installare il gestore {token}? [s/N] ").lower() == "s":
                    command = {
                        "fedora": ["dnf", "install", path],
                        "popos": ["apt-get", "install", path],
                    }.get(profile, native.command(path))
                    sp.run(["sudo", *command], check=True)
                return
        raise ValueError("Nessuna build disponibile")
    if action == "list":
        try:
            state = snapshot()
        except (ValueError, OSError, sp.SubprocessError):
            state = None
        for token, item, pre, ok in catalog.choices(catalog.releases(), state):
            label = "Prerelease" if pre else "Stabile"
            if not ok:
                label += " · Incompatibile"
            print(
                f"{token} {int(ok)} {label} · COSMIC {item['cosmic']} · {item['profile']} {item['system']} · {token.split('/')[0]}"
            )
    elif action == "status":
        state = snapshot()
        print("cosmic-comp", state["versions"]["cosmic-comp"])
        print("restore" if recovery() else "ready")
    elif action == "download":
        catalog.download(args[1], snapshot())
    elif action == "apply":
        transact(args[1])
    elif action == "restore":
        transact()
    else:
        raise ValueError("Comando sconosciuto")


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except (
        ValueError,
        OSError,
        sp.SubprocessError,
        KeyError,
        IndexError,
        EOFError,
    ) as err:
        sys.exit(str(err))
