# SPDX-License-Identifier: MIT
import subprocess
from pathlib import Path

from common.platforms import query

FMT = "%{EPOCHNUM}:%{VERSION}-%{RELEASE}"


def version(name):
    return query("rpm", "-q", "--qf", FMT, name)


def metadata(path):
    return query("rpm", "-qp", "--qf", "%{NAME} " + FMT, path).split()


def candidates(version, temp):
    for cache in ("/var/cache/dnf", "/var/cache/libdnf5"):
        yield from Path(cache).glob("*/packages/cosmic-comp-*.rpm")
    subprocess.run(
        ["dnf", "download", "cosmic-comp-" + version + ".x86_64"], cwd=temp, check=True
    )
    yield from temp.glob("*.rpm")


def command(path, offline=False):
    return ["rpm", "-U", "--oldpackage", "--replacepkgs", path]
