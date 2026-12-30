# SPDX-License-Identifier: MIT
from pathlib import Path

from common.platforms import query


def version(name):
    return query("pacman", "-Q", name).split()[1]


def metadata(path):
    return query("pacman", "-Qp", path).split()


def candidates(version, temp):
    for directory in query("pacman-conf", "CacheDir").splitlines():
        yield from Path(directory).glob("cosmic-comp-*.pkg.tar.zst")


def command(path, offline=False):
    return ["pacman", "-U", path]
