#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Validate native artifacts without executing them. One publication per source/profile set."""

import hashlib
import json
import os
import re
import shutil
import subprocess as sp
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "installer"))
from common.platforms import PROFILES, digest, series


def collect(inputs, output):
    builds = []
    for path in sorted(inputs.glob("native-*/build.json")):
        item = json.loads(path.read_text())
        profile = item["profile"]
        suffix = PROFILES[profile]["suffix"]
        system = item["system"]
        if (
            not re.fullmatch(r"rolling|\d+(?:\.\d+)?", system)
            or path.parent.name != f"native-{profile}-{system}"
        ):
            raise ValueError("Bad profile")
        if not re.fullmatch("[a-f0-9]{40}", item["commit"]) or item["arch"] != "x86_64":
            raise ValueError("Bad commit or architecture")
        if series(item["versions"]["cosmic-comp"]) != item["cosmic"]:
            raise ValueError("Wrong COSMIC series")
        for kind, name in [
            ("manager", "cosmic-gestures"),
            ("compositor", "cosmic-comp"),
        ]:
            asset = item[kind]
            if asset["name"] != f"{name}-{profile}-{system}.{suffix}":
                raise ValueError("Bad artifact name")
            file = path.parent / asset["name"]
            if file.is_symlink() or digest(file) != asset["sha256"]:
                raise ValueError("Invalid artifact")
            shutil.copyfile(file, output / file.name)
        builds.append(item)
    if not builds:
        raise ValueError("No verified builds")
    return builds


def publish():
    out = Path("publish")
    out.mkdir()
    builds = collect(Path("incoming"), out)
    sha = os.environ["GITHUB_SHA"]
    identity = [(b["profile"], b["system"], b["versions"], b["commit"]) for b in builds]
    key = hashlib.sha256(
        json.dumps([sha, identity], sort_keys=True).encode()
    ).hexdigest()
    marker = "Build ID " + key
    secret = os.environ.pop("SIGNING_KEY").encode()
    previous = sp.check_output(
        [
            "gh",
            "api",
            "--paginate",
            "repos/{owner}/{repo}/releases?per_page=100",
            "--jq",
            ".[] | select(.draft==false) | .body",
        ],
        text=True,
    )
    if marker in previous:
        print("Already published", key)
        return
    tag = "cg-" + os.environ["GITHUB_RUN_ID"] + "-" + os.environ["GITHUB_RUN_ATTEMPT"]
    sp.run(
        [sys.executable, "tools/bundle.py", out / "cosmic-gestures.tar.gz"], check=True
    )
    archive_hash = digest(out / "cosmic-gestures.tar.gz")
    installer = (
        (ROOT / "install.sh")
        .read_text()
        .replace("tag=''", f"tag='{tag}'")
        .replace("sha=''", f"sha='{archive_hash}'")
    )
    (out / "install.sh").write_text(installer)
    doc = out / "catalog.json"
    doc.write_text(
        json.dumps(
            {
                "tag": tag,
                "source": sha,
                "builds": builds,
                "archive": archive_hash,
                "installer": digest(out / "install.sh"),
            },
            sort_keys=True,
        )
    )
    sp.run(
        [
            "openssl",
            "dgst",
            "-sha256",
            "-sign",
            "/dev/stdin",
            "-out",
            out / "catalog.sig",
            doc,
        ],
        input=secret,
        check=True,
    )
    sp.run(
        [
            "openssl",
            "dgst",
            "-sha256",
            "-verify",
            "compatibility/release.pem",
            "-signature",
            out / "catalog.sig",
            doc,
        ],
        check=True,
    )
    day = time.strftime("%Y-%m-%d", time.gmtime())
    notes = [
        "Nightly build. Patch, motion, manager and native build checks passed for the profiles below.",
        "To try it, download install.sh and run bash install.sh as your regular user. Open COSMIC Gestures and select the compatible Nightly. Do not install cosmic-comp directly, as that skips the recovery backup.",
        "Desktop gestures and offline recovery require separate session tests. Stable promotion requires maintainer approval.",
        "Debian and Ubuntu compatibility is theoretical and untested. Please report bugs in Issues.",
        "",
    ]
    notes += [
        f"* {b['profile']} {b['system']} · cosmic-comp {b['versions']['cosmic-comp']} · {b['commit']}"
        for b in builds
    ]
    notes.extend(["", marker])
    sp.run(
        [
            "gh",
            "release",
            "create",
            tag,
            "--target",
            sha,
            "--prerelease",
            "--title",
            f"COSMIC Gestures 0.9 · Nightly {day} · {tag}",
            "--notes",
            "\n".join(notes),
            *sorted(out.iterdir()),
        ],
        check=True,
    )


if __name__ == "__main__":
    publish()
