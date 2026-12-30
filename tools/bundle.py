#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Reproducible, relocatable source archive. Never include local build or backup data."""

import gzip
import io
import sys
import tarfile
from pathlib import Path

import compose

root = compose.ROOT
output = (
    Path(sys.argv[1]) if len(sys.argv) > 1 else root / "dist/cosmic-gestures.tar.gz"
)
if output.suffix != ".gz":
    raise SystemExit("Expected a .tar.gz output")
files = [
    root / name
    for name in (
        "cosmic-gestures.sh",
        "install.sh",
        "README.md",
        "LICENSE",
        "NOTICE.md",
        "manager/README.md",
        "docs/releases.md",
        "docs/development.md",
        "compositor/README.md",
        "manager/Cargo.toml",
        "manager/Cargo.lock",
        "manager/menu.py",
        "manager/transaction.sh",
    )
]
for folder in (
    "manager/src",
    "compositor",
    "compatibility",
    "installer",
    "packaging",
    "tools",
    "LICENSES",
    "tests",
):
    files.extend(
        f
        for f in (root / folder).rglob("*")
        if f.is_file()
        and (
            f.suffix in {".rs", ".patch", ".py", ".sh", ".txt", ".json"}
            or f.name in {"PKGBUILD", "release.pem"}
        )
    )
output.parent.mkdir(parents=True, exist_ok=True)
with (
    output.open("wb") as stream,
    gzip.GzipFile(filename="", mode="wb", fileobj=stream, mtime=0) as gz,
    tarfile.open(fileobj=gz, mode="w") as archive,
):
    for f in sorted(files):
        if f.is_symlink():
            raise ValueError(f)
        entry = tarfile.TarInfo("cosmic-gestures/" + f.relative_to(root).as_posix())
        entry.size = f.stat().st_size
        entry.mode = 0o755 if f.stat().st_mode & 0o111 else 0o644
        with f.open("rb") as source:
            archive.addfile(entry, source)
    patch = compose.render().encode()
    entry = tarfile.TarInfo("cosmic-gestures/overview-gestures-v9.patch")
    entry.size = len(patch)
    archive.addfile(entry, io.BytesIO(patch))
