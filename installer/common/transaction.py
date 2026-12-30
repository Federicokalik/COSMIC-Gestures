# SPDX-License-Identifier: MIT
"""Keep verified recovery data outside the checkout and never follow a stale backup."""

import fcntl
import json
import shutil
import subprocess as sp
import tempfile
from pathlib import Path

from common import catalog
from common.platforms import (
    BINARY,
    DATA,
    PROFILES,
    ROOT,
    adapter,
    binary_hash,
    digest,
    snapshot,
)


def original(native, version, directory, suffix):
    expected = digest(BINARY)
    sources = [ROOT / "build/rollback", catalog.CACHE]

    def candidates():
        for folder in sources:
            yield from folder.rglob("*." + suffix)
        yield from native.candidates(version, directory)

    for path in candidates():
        try:
            if (
                native.metadata(path) == ["cosmic-comp", version]
                and binary_hash(path) == expected
            ):
                dest = directory / ("previous." + suffix)
                shutil.copyfile(path, dest)
                if digest(dest) == digest(path) and binary_hash(dest) == expected:
                    return dest
        except (OSError, sp.CalledProcessError):
            continue
    raise ValueError(
        "Pacchetto originale esatto non disponibile. Installazione bloccata."
    )


def recovery():
    # A power loss after package replacement may leave only the pending journal.
    for pointer in ("pending", "active"):
        link = DATA / pointer
        if not link.is_symlink():
            continue
        entry = json.loads((link / "state.json").read_text())
        if digest(BINARY) == entry["after_hash"] and snapshot() == entry["after"]:
            return link.resolve(), entry
    return None


def confirm(
    native,
    package,
    expected,
    before,
    before_hash,
    after,
    after_hash,
    offline=False,
    backup=None,
):
    print(
        "cosmic-comp:",
        before["versions"]["cosmic-comp"],
        "→",
        after["versions"]["cosmic-comp"],
    )
    if input("Confermi la sostituzione? [s/N] ").strip().lower() != "s":
        raise ValueError("Operazione annullata")
    if (
        snapshot() != before
        or digest(BINARY) != before_hash
        or digest(package) != expected
    ):
        raise ValueError("Stato o pacchetto modificato")
    if backup is not None and digest(backup[0]) != backup[1]:
        raise ValueError("Backup modificato dopo la verifica")
    sp.run(["sudo", *native.command(package, offline)], check=True)
    if snapshot() != after or digest(BINARY) != after_hash:
        raise ValueError("Verifica finale fallita. Conserva il backup per il recupero.")
    print("Operazione completata. Accedi nuovamente a COSMIC.")


def transact(token=None):
    DATA.mkdir(parents=True, exist_ok=True)
    with (DATA / "lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        state = snapshot()
        profile = state["profile"]
        native = adapter(profile)
        if token is None:
            current = recovery()
            if not current:
                raise ValueError("Nessun backup compatibile con il sistema attuale")
            directory, entry = current
            path = directory / entry["file"]
            if (
                digest(path) != entry["sha256"]
                or binary_hash(path) != entry["before_hash"]
            ):
                raise ValueError("Backup danneggiato")
            confirm(
                native,
                path,
                entry["sha256"],
                state,
                entry["after_hash"],
                entry["before"],
                entry["before_hash"],
                True,
            )
            for pointer in ("active", "pending"):
                link = DATA / pointer
                if link.resolve() == directory:
                    link.unlink()
            return
        item, path, checksum = catalog.selected(token, state)
        if digest(path) != checksum or native.metadata(path) != [
            "cosmic-comp",
            item["target"],
        ]:
            raise ValueError("Pacchetto non valido")
        after_hash = binary_hash(path)
        if after_hash == digest(BINARY):
            raise ValueError("Build già installata")
        pending = DATA / "pending"
        if pending.is_symlink():
            current = recovery()
            if current and current[0] == pending.resolve():
                pending.replace(DATA / "active")
            else:
                pending.unlink()
        directory = Path(tempfile.mkdtemp(dir=DATA, prefix="backup-"))
        before_hash = digest(BINARY)
        backup = original(
            native,
            state["versions"]["cosmic-comp"],
            directory,
            PROFILES[profile]["suffix"],
        )
        after = dict(
            state, versions={**state["versions"], "cosmic-comp": item["target"]}
        )
        entry = {
            "before": state,
            "after": after,
            "before_hash": before_hash,
            "after_hash": after_hash,
            "file": backup.name,
            "sha256": digest(backup),
        }
        (directory / "state.json").write_text(json.dumps(entry))
        pending.symlink_to(directory)
        print("Backup verificato:", directory)
        confirm(
            native,
            path,
            checksum,
            state,
            before_hash,
            after,
            after_hash,
            backup=(backup, entry["sha256"]),
        )
        pending.replace(DATA / "active")
