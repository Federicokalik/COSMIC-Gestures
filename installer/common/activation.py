# SPDX-License-Identifier: MIT
"""Resolve the newest compatible compositor and its per-user deferrals."""

import os
from pathlib import Path

from common import catalog
from common.launcher import installed, needs_update
from common.platforms import BINARY, DATA, adapter, binary_hash, digest

MAX_SNOOZES = 3


def remaining(token, consume=False):
    folder = DATA / "snoozes" / token
    if consume:
        folder.mkdir(parents=True, exist_ok=True)
    for index in range(MAX_SNOOZES):
        slot = folder / str(index)
        if consume:
            try:
                slot.touch(exist_ok=False)
                return MAX_SNOOZES - index - 1
            except FileExistsError:
                continue
        elif not slot.exists():
            return MAX_SNOOZES - index
    if consume:
        raise ValueError("Rinvii esauriti. Aggiorna per continuare.")
    return 0


def running(current):
    for exe in Path("/proc").glob("[0-9]*/exe"):
        try:
            if exe.parent.stat().st_uid != os.getuid():
                continue
            if (
                str(exe.readlink()).removesuffix(" (deleted)") == str(BINARY)
                and digest(exe) == current
            ):
                return True
        except OSError:
            continue
    return False


def expected(token, item):
    if "binary_sha256" in item:
        return item["binary_sha256"]
    # First Nightly only signed the archive digest.
    package = item["compositor"]
    path = catalog.CACHE / token.split("/")[0] / package["name"]
    if path.is_file() and digest(path) == package["sha256"]:
        return binary_hash(path)
    return None


def resolve(state, builds):
    token = builds[0][0]
    version = state["versions"]["cosmic-comp"]
    current = digest(BINARY)
    for key, item, _ in builds:
        if version != item["target"] or expected(key, item) != current:
            continue
        if not running(current):
            return "relogin"
        if key == token:
            return "ready"
        return f"update:{remaining(token)}"
    return "install"


def check(state, snooze=None):
    records = list(catalog.releases())
    builds = [(k, i, p) for k, i, p, ok in catalog.choices(records, state) if ok]
    if not builds:
        raise ValueError("Nessuna build compatibile con i pacchetti COSMIC installati.")
    token, item, pre = builds[0]
    status = resolve(state, builds)
    launcher = next(
        (k, i, p) for k, i, p, ok in catalog.choices(records, state, True) if ok
    )
    target = launcher[1]["manager"].get("version")
    if target and needs_update(installed(adapter(state["profile"])), target):
        token, item, pre = launcher
        count = (
            remaining(token) if status == "ready" or status.startswith("update:") else 0
        )
        if snooze and snooze == token and count:
            remaining(token, True)
            status = "launcher-deferred"
        else:
            status = f"manager:{count}"
        print(f"{token} {status} COSMIC Gestures · {target} · {token.split('/')[0]}")
        return
    if snooze:
        if snooze != token or not status.startswith("update:"):
            raise ValueError("Versione cambiata. Ripeti la verifica.")
        remaining(token, True)
        status = "deferred"
    label = "Nightly" if pre else "Stabile"
    print(
        f"{token} {status} {label} · COSMIC {item['cosmic']} · {item['profile']} {item['system']} · {token.split('/')[0]}"
    )
