#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Stage two native packages in a disposable build directory."""

import json
import os
import shutil
import subprocess as sp
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "installer"))
from common.platforms import PROFILES, adapter, binary_hash, digest, series


def stage_manager(prefix, manager):
    base = prefix / "lib/cosmic-gestures"
    for folder in ("installer", "compatibility"):
        for src in (ROOT / folder).rglob("*"):
            if src.is_file() and (
                src.suffix == ".py"
                or src.name in ("profiles.json", "revisions.json", "release.pem")
            ):
                dst = base / src.relative_to(ROOT)
                dst.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy(src, dst)
    (base / "manager").mkdir()
    shutil.copy(ROOT / "manager/transaction.sh", base / "manager")
    shutil.copy(ROOT / "cosmic-gestures.sh", base)
    shutil.copy(manager, base / "cosmic-gestures")
    commands = prefix / "bin"
    commands.mkdir()
    (commands / "cosmic-gestures").symlink_to("../lib/cosmic-gestures/cosmic-gestures")
    recovery = commands / "cosmic-gestures-restore"
    recovery.write_text(
        "#!/bin/sh\nexec python3 /usr/lib/cosmic-gestures/installer/cli.py restore\n"
    )
    recovery.chmod(0o755)
    apps = prefix / "share/applications"
    apps.mkdir(parents=True)
    (apps / "io.github.Federicokalik.CosmicGestures.desktop").write_text(
        "[Desktop Entry]\nType=Application\nName=COSMIC Gestures\nExec=cosmic-gestures\n"
        "Icon=input-touchpad\nCategories=Settings;DesktopSettings;\n"
    )


def package(profile, name, target, payload, dest):
    epoch, _, full = target.rpartition(":")
    version, revision = (full, "1") if profile == "popos" else full.rsplit("-", 1)
    env = dict(
        os.environ,
        NAME=name,
        TARGET=target,
        EPOCH=epoch or "0",
        VERSION=version,
        REVISION=revision,
        PAYLOAD=str(payload),
        OUTPUT=str(dest),
        LICENSE_ID="MIT" if name == "cosmic-gestures" else "GPL-3.0-only",
    )
    sp.run(
        ["bash", ROOT / "packaging" / profile / "native.sh"],
        cwd=payload.parent,
        env=env,
        check=True,
    )
    if adapter(profile).metadata(dest) != [name, target]:
        raise ValueError("Wrong package identity")
    return {"name": dest.name, "sha256": digest(dest)}


def build(state, src, output, sha, number):
    profile = state["profile"]
    version = state["versions"]["cosmic-comp"]
    cosmic = series(version)
    target = version + (".100" if profile == "arch" else ".cg1")
    output.mkdir(parents=True, exist_ok=True)
    state.update(cosmic=cosmic, target=target, commit=sha)
    for name in ("cosmic-gestures", "cosmic-comp"):
        manager = name == "cosmic-gestures"
        with tempfile.TemporaryDirectory() as tmp:
            payload = Path(tmp) / "payload"
            prefix = payload / "usr"
            if manager:
                stage_manager(prefix, ROOT / "manager/target/release/cosmic-gestures")
            else:
                sp.run(
                    ["just", "rootdir=" + str(payload), "install"], cwd=src, check=True
                )
                marker = prefix / "share/cosmic-gestures/preferences-version"
                marker.parent.mkdir(parents=True, exist_ok=True)
                marker.write_text("1\n")
            licenses = prefix / "share/licenses" / name
            licenses.mkdir(parents=True, exist_ok=True)
            for path in ("LICENSE", "NOTICE.md", "LICENSES/GPL-3.0-only.txt"):
                shutil.copy(ROOT / path, licenses)
            dest = (
                output
                / f"{name}-{profile}-{state['system']}.{PROFILES[profile]['suffix']}"
            )
            release = ("0:" if profile == "fedora" else "") + "0.9.0-" + number
            state["manager" if manager else "compositor"] = package(
                profile, name, release if manager else target, payload, dest
            )
            if manager:
                state["manager"]["version"] = release
            if not manager and binary_hash(dest) != digest(prefix / "bin/cosmic-comp"):
                raise ValueError("Native archive changed the compositor binary")
            if not manager:
                state["binary_sha256"] = digest(prefix / "bin/cosmic-comp")
    (output / "build.json").write_text(json.dumps(state, sort_keys=True))


if __name__ == "__main__":
    source, out, sha, number = sys.argv[1:]
    state = json.loads((Path(out) / "profile.json").read_text())
    build(state, Path(source).resolve(), Path(out).resolve(), sha, number)
