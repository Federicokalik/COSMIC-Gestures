#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
import os
import subprocess as sp
import sys

from common import catalog
from common.platforms import snapshot
from common.transaction import recovery, transact


def main(args):
    os.umask(0o077)
    if os.geteuid() == 0:
        raise ValueError("Avvia come utente normale")
    action = args[0]
    if action == "manager":
        from common.launcher import install

        return install()
    if action == "check":
        from common.activation import check

        return check(snapshot(), args[1] if len(args) > 1 else None)
    if action == "list":
        try:
            state = snapshot()
        except (ValueError, OSError, sp.SubprocessError):
            state = None
        for token, item, pre, ok in catalog.choices(catalog.releases(), state):
            label = "Nightly" if pre else "Stabile"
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
